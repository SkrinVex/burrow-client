import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/links/burrow_links.dart';
import '../../core/text/last_seen.dart';
import '../../widgets/avatar.dart';
import '../../widgets/member_tag.dart';
import '../group/delete_chat.dart';
import '../reports/report_sheet.dart';
import 'share_links.dart';

/// Понятный текст ошибки по ссылке на чат.
String joinErrorText(ApiException e) => switch (e.code) {
  'link_invalid' => 'Ссылка недействительна: её отозвали, у неё истёк срок или кончились места',
  'not_found' => 'Чат не найден: в ссылке ошибка или чат больше не публичный',
  'join_closed' => 'В этот чат вступают только по приглашению',
  'banned' => 'Вы заблокированы в этом чате',
  'join_request_cooldown' => _cooldown(e.retryAfter),
  'too_many_join_requests' => 'Слишком много заявок ждут ответа — дождитесь решения по ним',
  'rate_limited' => 'Слишком много попыток — подождите немного',
  'forbidden' => 'Вступить в этот чат нельзя',
  'network' => 'Нет связи с сервером',
  _ => e.message.isNotEmpty ? e.message : 'Не получилось',
};

String _cooldown(Duration? d) {
  if (d == null) return 'Заявку недавно отклонили — новую можно подать позже';
  final min = (d.inSeconds / 60).ceil();
  return 'Заявку недавно отклонили — новую можно подать через ${min <= 1 ? 'минуту' : '$min мин'}';
}

/// Карточка чата по ссылке /c/{имя} или /join/{код}: аватарка, название, описание, участники
/// и кнопка. Вступает только по нажатию. Закрывается с id чата, когда его пора открыть.
class JoinChatSheet extends StatefulWidget {
  const JoinChatSheet({
    super.key,
    required this.api,
    required this.link,
    required this.account,
    this.origin,
    this.moderator = false,
    this.canReport = false,
  });

  final ApiClient api;
  final BurrowLink link;

  /// Аккаунт, которым открыта ссылка (аватарка грузится с его сервера).
  final String account;

  /// Сайт сервера для «Поделиться» публичным чатом; null — кнопки нет.
  final String? origin;

  /// Открыл администратор сервера: можно удалить чат, не вступая (модерация).
  final bool moderator;

  /// Сервер поддерживает жалобы (`reports`): показать кнопку «Пожаловаться».
  final bool canReport;

  @override
  State<JoinChatSheet> createState() => _JoinChatSheetState();
}

class _JoinChatSheetState extends State<JoinChatSheet> {
  LinkChatPreview? _chat;
  String? _loadError;

  /// Ошибку загрузки можно исправить повтором (нет связи, лимит), а не только закрыть.
  bool _retryable = false;
  String? _actionError;
  bool _busy = false;

  bool get _public => widget.link.kind == BurrowLinkKind.chat;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _chat = null;
    });
    try {
      final c = _public ? await widget.api.publicChat(widget.link.value) : await widget.api.linkInfo(widget.link.value);
      if (mounted) setState(() => _chat = c);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loadError = joinErrorText(e);
          _retryable = e.status == 0 || e.status == 429 || e.status >= 500;
        });
      }
    }
  }

  Future<void> _act(Future<void> Function(LinkChatPreview c) f) async {
    final c = _chat;
    if (c == null || _busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await f(c);
    } on ApiException catch (e) {
      if (mounted) setState(() => _actionError = joinErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() => _act((c) async {
    final r = _public ? await widget.api.joinPublic(widget.link.value) : await widget.api.joinLink(widget.link.value);
    if (!mounted) return;
    if (r.joined) {
      Navigator.pop(context, r.chatId.isEmpty ? c.id : r.chatId);
    } else {
      setState(() => _chat = c.copyWith(requestPending: true));
    }
  });

  Future<void> _cancel() => _act((c) async {
    await widget.api.cancelMyJoinRequest(c.id);
    if (mounted) setState(() => _chat = c.copyWith(requestPending: false));
  });

  Future<void> _delete() async {
    final c = _chat;
    if (c == null || _busy) return;
    final ok = await confirmDeleteChat(context, channel: c.isChannel, moderator: true, public: c.publicName != null);
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await _act((c) async {
      await widget.api.deleteChat(c.id, moderator: true);
      if (!mounted) return;
      Navigator.pop(context);
      messenger?.showSnackBar(SnackBar(content: Text(c.isChannel ? 'Канал удалён' : 'Группа удалена')));
    });
  }

  Future<void> _report() async {
    final c = _chat;
    if (c == null || _busy) return;
    await showReportSheet(
      context,
      api: widget.api,
      targetType: 'chat',
      targetId: c.id,
      targetTitle: c.title.isEmpty ? 'Без названия' : c.title,
      targetSubtitle: _kindLabel(c),
      avatarMedia: c.avatarMedia,
      avatarAccount: widget.account,
      linkCode: _public ? null : widget.link.value,
    );
  }

  void _share(LinkChatPreview c) {
    final origin = widget.origin;
    if (origin == null) return;
    unawaited(
      sharePublicChat(
        context,
        origin: origin,
        publicName: c.publicName ?? widget.link.value,
        title: c.title.isEmpty ? 'Без названия' : c.title,
        avatar: Avatar(title: c.title, seed: c.id, mediaId: c.avatarMedia, account: widget.account, size: 72),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = _chat;
    final Widget body;
    if (_loadError != null) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: CircleAvatar(
              radius: 36,
              backgroundColor: t.colorScheme.errorContainer,
              child: Icon(Icons.link_off_rounded, size: 34, color: t.colorScheme.onErrorContainer),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _loadError!,
            textAlign: TextAlign.center,
            style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            'Сервер ${widget.link.domain}',
            textAlign: TextAlign.center,
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          if (_retryable)
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Повторить'),
            )
          else
            OutlinedButton(onPressed: () => Navigator.maybePop(context), child: const Text('Закрыть')),
        ],
      );
    } else if (c == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Avatar(
              title: c.title,
              seed: c.id,
              mediaId: c.avatarMedia,
              account: widget.account,
              icon: c.avatarMedia == null ? (c.isChannel ? Icons.campaign_rounded : Icons.group_rounded) : null,
              size: 88,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            c.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            [_kindLabel(c), membersLabel(c.membersCount, channel: c.isChannel)].join(' · '),
            textAlign: TextAlign.center,
            style: TextStyle(color: t.colorScheme.onSurfaceVariant),
          ),
          if (c.publicName != null) ...[
            const SizedBox(height: 2),
            Text(
              '@${c.publicName}',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.colorScheme.primary, fontWeight: FontWeight.w600),
            ),
          ],
          if (c.tag.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(
                  c.isChannel ? 'Тег при подписке:' : 'Тег при вступлении:',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                MemberTagBadge(tag: c.tag, colorHex: c.tagColor),
              ],
            ),
          ],
          if (c.about.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: t.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(c.about, maxLines: 6, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
            ),
          ],
          const SizedBox(height: 20),
          ..._actions(c, t),
          if (widget.canReport) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: t.colorScheme.error),
              onPressed: _busy ? null : _report,
              icon: const Icon(Icons.flag_outlined),
              label: Text(c.isChannel ? 'Пожаловаться на канал' : 'Пожаловаться на группу'),
            ),
          ],
          if (widget.moderator) ...[
            const SizedBox(height: 4),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: t.colorScheme.error),
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_forever_outlined),
              label: Text(c.isChannel ? 'Удалить канал (админ сервера)' : 'Удалить группу (админ сервера)'),
            ),
          ],
          if (_actionError != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline_rounded, size: 20, color: t.colorScheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_actionError!, style: TextStyle(color: t.colorScheme.error)),
                ),
              ],
            ),
          ],
        ],
      );
    }
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 20), child: body),
        ),
      ),
    );
  }

  String _kindLabel(LinkChatPreview c) {
    if (c.isChannel) return c.publicName != null ? 'Публичный канал' : 'Канал';
    return c.publicName != null ? 'Публичная группа' : 'Группа';
  }

  List<Widget> _actions(LinkChatPreview c, ThemeData t) {
    final share = widget.origin != null && _public && c.publicName != null
        ? IconButton.filledTonal(
            tooltip: 'Поделиться',
            onPressed: () => _share(c),
            icon: const Icon(Icons.share_outlined),
          )
        : null;
    Widget withShare(Widget main) => share == null
        ? main
        : Row(
            children: [
              Expanded(child: main),
              const SizedBox(width: 8),
              share,
            ],
          );

    if (c.isMember) {
      return [
        withShare(
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, c.id),
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            label: Text(c.isChannel ? 'Открыть канал' : 'Открыть группу'),
          ),
        ),
        const SizedBox(height: 8),
        _hint(t, c.isChannel ? 'Вы уже подписаны' : 'Вы уже в этой группе'),
      ];
    }
    if (c.requestPending) {
      return [
        withShare(
          FilledButton.tonalIcon(
            onPressed: null,
            icon: const Icon(Icons.hourglass_top_rounded),
            label: const Text('Заявка отправлена'),
          ),
        ),
        const SizedBox(height: 8),
        _hint(
          t,
          c.isChannel
              ? 'Админы рассмотрят заявку. Когда одобрят, канал появится в списке.'
              : 'Админы рассмотрят заявку. Когда одобрят, чат появится в списке.',
        ),
        const SizedBox(height: 4),
        TextButton(onPressed: _busy ? null : _cancel, child: const Text('Отозвать заявку')),
      ];
    }
    if (c.closed) {
      return [
        withShare(
          FilledButton.tonalIcon(
            onPressed: null,
            icon: const Icon(Icons.lock_outline_rounded),
            label: const Text('Только по приглашению'),
          ),
        ),
        const SizedBox(height: 8),
        _hint(
          t,
          c.isChannel
              ? 'Попросите у админов канала пригласительную ссылку'
              : 'Попросите у админов чата пригласительную ссылку',
        ),
      ];
    }
    final label = c.byRequest ? 'Подать заявку' : (c.isChannel ? 'Подписаться' : 'Вступить');
    return [
      withShare(
        FilledButton.icon(
          onPressed: _busy ? null : _join,
          icon: _busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(c.byRequest ? Icons.how_to_reg_rounded : Icons.login_rounded),
          label: Text(label),
        ),
      ),
      if (c.byRequest) ...[
        const SizedBox(height: 8),
        _hint(t, c.isChannel ? 'Подписку одобряют админы канала' : 'Вступление одобряют админы чата'),
      ],
    ];
  }

  Widget _hint(ThemeData t, String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
  );
}
