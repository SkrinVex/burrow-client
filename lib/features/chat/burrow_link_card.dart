import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/auth/session_store.dart';
import '../../core/links/burrow_links.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo;
import '../../core/text/last_seen.dart';
import '../../core/text/links.dart';
import '../../widgets/avatar.dart';
import 'message_text.dart' show openLink;

/// Ссылка на профиль, группу, канал или приглашение одного из своих серверов в тексте.
/// null — такой ссылки нет (тогда под сообщением обычное превью, если оно есть).
({Uri uri, BurrowLink link, AccountInfo account})? findBurrowLink(String text, Sessions? sessions, String? activeId) {
  if (sessions == null || sessions.all.isEmpty) return null;
  // Сначала открытый аккаунт: ссылка на его сервер открывается им.
  final accounts = [...sessions.all]..sort((a, b) => (a.id == activeId ? 0 : 1).compareTo(b.id == activeId ? 0 : 1));
  for (final l in findLinks(text)) {
    final uri = Uri.tryParse(l.url);
    final link = uri == null ? null : parseBurrowLink(uri);
    if (uri == null || link == null) continue;
    for (final a in accounts) {
      if (sameServer(link.domain, a.domain) || sameServer(link.domain, apiHostOf(a.apiBase) ?? '')) {
        return (uri: uri, link: link, account: a);
      }
    }
  }
  return null;
}

/// Что известно о ссылке: аватарка, название, подпись и кнопка.
class _Info {
  const _Info({
    required this.title,
    required this.subtitle,
    required this.action,
    this.avatar,
    this.seed,
    this.icon,
    this.dead = false,
  });

  final String title;
  final String subtitle;
  final String action;
  final String? avatar;
  final String? seed;
  final IconData? icon;

  /// Ссылка не работает (чат закрыли, приглашение отозвали): кнопки нет.
  final bool dead;
}

/// Ответы сервера по ссылкам — на 5 минут, чтобы прокрутка чата не упиралась в лимит запросов
/// (карточки ходят в тот же лимит, что и поиск людей по имени).
final _cache = <String, (DateTime, Future<_Info?>)>{};
const _ttl = Duration(minutes: 5);

/// Сервер ответил «слишком часто» — до этого времени карточки его аккаунта не спрашивают,
/// а показывают имя из ссылки. Иначе чат с десятками ссылок держал бы лимит занятым.
final _pausedUntil = <String, DateTime>{};
const _pause = Duration(minutes: 1);

/// Нет связи — та же ссылка не спрашивается снова раньше этого времени.
const _retryAfter = Duration(seconds: 30);

Future<_Info?> _resolve(ApiClient api, String account, BurrowLink link) {
  final paused = _pausedUntil[account];
  if (paused != null && DateTime.now().isBefore(paused)) return Future.value(null);
  final key = '$account|${link.kind.name}|${link.value}';
  final hit = _cache[key];
  if (hit != null && DateTime.now().difference(hit.$1) < _ttl) return hit.$2;
  final f = _load(api, link).then((r) {
    if (r.limited) _pausedUntil[account] = DateTime.now().add(_pause);
    if (r.info == null) {
      // Неудача помнится недолго: через полминуты карточка спросит снова.
      _cache[key] = (DateTime.now().subtract(_ttl - _retryAfter), Future.value(null));
    }
    return r.info;
  });
  _cache[key] = (DateTime.now(), f);
  if (_cache.length > 300) _cache.remove(_cache.keys.first);
  return f;
}

Future<({_Info? info, bool limited})> _load(ApiClient api, BurrowLink link) async {
  try {
    final info = switch (link.kind) {
      BurrowLinkKind.user =>
        await api
            .user(link.value)
            .then(
              (u) => _Info(
                title: u.title,
                subtitle: u.isBot ? 'бот' : '@${link.value}',
                action: 'Открыть профиль',
                avatar: u.avatarMedia,
                seed: u.id,
              ),
            ),
      BurrowLinkKind.chat => _chat(await api.publicChat(link.value), invite: false),
      BurrowLinkKind.join => _chat(await api.linkInfo(link.value), invite: true),
    };
    return (info: info, limited: false);
  } on ApiException catch (e) {
    // «Не найдено» — только когда сервер так и сказал; вход истёк, лимит, сбой — не повод
    // объявлять рабочую ссылку мёртвой.
    final missing = e.status == 404 || e.code == 'not_found' || e.code == 'link_invalid';
    if (!missing) return (info: null, limited: e.status == 429 || e.code == 'rate_limited');
    return (info: _dead(link.kind), limited: false);
  } catch (_) {
    return (info: null, limited: false);
  }
}

_Info _dead(BurrowLinkKind kind) => switch (kind) {
  BurrowLinkKind.user => const _Info(
    title: 'Пользователь не найден',
    subtitle: 'Профиль удалён или в ссылке ошибка',
    action: '',
    icon: Icons.person_off_outlined,
    dead: true,
  ),
  BurrowLinkKind.chat => const _Info(
    title: 'Чат не найден',
    subtitle: 'Его удалили или сделали закрытым',
    action: '',
    icon: Icons.group_off_outlined,
    dead: true,
  ),
  BurrowLinkKind.join => const _Info(
    title: 'Приглашение недействительно',
    subtitle: 'Его отозвали, у него истёк срок или кончились места',
    action: '',
    icon: Icons.link_off_rounded,
    dead: true,
  ),
};

_Info _chat(LinkChatPreview c, {required bool invite}) {
  final channel = c.type == 'channel';
  final action = c.isMember
      ? (channel ? 'Открыть канал' : 'Открыть группу')
      : c.requestPending
      ? 'Заявка отправлена'
      : (channel ? 'Подписаться' : 'Вступить');
  return _Info(
    title: c.title.isEmpty ? 'Без названия' : c.title,
    subtitle: [
      if (invite) channel ? 'Приглашение в канал' : 'Приглашение в группу',
      membersLabel(c.membersCount, channel: channel),
    ].join(' · '),
    action: action,
    avatar: c.avatarMedia,
    seed: c.id,
  );
}

/// Ссылка Burrow в сообщении — карточкой: аватарка, имя, подпись и кнопка
/// («Открыть профиль», «Вступить», «Подписаться», «Открыть канал»), как в Telegram.
/// Нажатие открывает ссылку в приложении: профиль, карточку вступления или сам чат.
class BurrowLinkCard extends ConsumerStatefulWidget {
  const BurrowLinkCard({
    super.key,
    required this.uri,
    required this.link,
    required this.account,
    required this.accent,
    required this.fg,
    required this.maxWidth,
  });

  final Uri uri;
  final BurrowLink link;
  final AccountInfo account;
  final Color accent;
  final Color fg;
  final double maxWidth;

  @override
  ConsumerState<BurrowLinkCard> createState() => _BurrowLinkCardState();
}

class _BurrowLinkCardState extends ConsumerState<BurrowLinkCard> {
  Future<_Info?>? _info;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(BurrowLinkCard old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link || old.account.id != widget.account.id) _start();
  }

  void _start() {
    final api = ref.read(apiForProvider(widget.account.id));
    _info = api == null ? Future.value(null) : _resolve(api, widget.account.id, widget.link);
  }

  void _open() => unawaited(openLink(context, widget.uri.toString(), trusted: true));

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    return FutureBuilder<_Info?>(
      future: _info,
      builder: (context, snap) {
        final info = snap.data;
        // Пока грузится или нет связи — имя из самой ссылки.
        final shown =
            info ??
            _Info(
              title: switch (widget.link.kind) {
                BurrowLinkKind.user => '@${widget.link.value}',
                BurrowLinkKind.chat => '@${widget.link.value}',
                BurrowLinkKind.join => 'Приглашение',
              },
              subtitle: widget.link.host,
              action: 'Открыть',
              icon: switch (widget.link.kind) {
                BurrowLinkKind.user => Icons.person_outline_rounded,
                BurrowLinkKind.chat => Icons.forum_outlined,
                BurrowLinkKind.join => Icons.link_rounded,
              },
            );
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: Material(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: shown.dead ? null : _open,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: accent, width: 3)),
                  ),
                  padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Avatar(
                            title: shown.title.replaceFirst('@', ''),
                            seed: shown.seed ?? widget.link.value,
                            mediaId: shown.avatar,
                            icon: shown.avatar == null ? shown.icon : null,
                            account: widget.account.id,
                            size: 44,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  shown.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: widget.fg, fontWeight: FontWeight.w700, fontSize: 14.5),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  shown.subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: widget.fg.withValues(alpha: 0.75), fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (!shown.dead) ...[
                        const SizedBox(height: 8),
                        Container(
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            shown.action,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
