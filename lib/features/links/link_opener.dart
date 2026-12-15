import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/router.dart';
import '../../core/api/models.dart';
import '../../core/auth/session_store.dart';
import '../../core/links/burrow_links.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo;
import '../../core/api/server_features.dart';
import '../settings/about.dart' show originOf;
import '../settings/accounts.dart';
import 'join_chat_sheet.dart';

/// Аккаунт, которым открыть ссылку: на сервере из ссылки (сначала открытый).
/// Домен ссылки сравнивается и с доменом адресов, и с хостом API (example.com и burrow.example.com).
AccountInfo? accountForLink(BurrowLink l, Sessions s) {
  bool match(AccountInfo a) {
    if (sameServer(l.domain, a.domain)) return true;
    final api = Uri.tryParse(a.apiBase);
    if (api == null || api.host.isEmpty) return false;
    return sameServer(l.domain, api.hasPort ? '${api.host}:${api.port}' : api.host);
  }

  final active = s.active;
  if (active != null && match(active)) return active;
  for (final a in s.all) {
    if (match(a)) return a;
  }
  return null;
}

/// Открывает ссылки Burrow (из сообщений, системы, QR-сканера, вставленные в поиск):
/// выбирает аккаунт на сервере из ссылки, показывает профиль или карточку чата.
/// Ничего не делает за человека: вступление — только кнопкой в карточке.
/// Ссылку на сервер без аккаунта объясняет и предлагает войти; после входа открывает её.
class LinkOpener {
  LinkOpener(this.ref);

  final WidgetRef ref;
  Uri? _pending;

  GoRouter get _router => ref.read(routerProvider);

  /// Контекст над всеми экранами: из него показываем шторки и сообщения.
  BuildContext? get _overlay => _router.routerDelegate.navigatorKey.currentState?.overlay?.context;

  /// Контекст навигатора; при запуске по ссылке он появляется не сразу — ждём пару секунд.
  Future<BuildContext?> _context() async {
    for (var i = 0; i < 40; i++) {
      final c = _overlay;
      if (c != null && c.mounted) return c;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return null;
  }

  Future<void> _snack(String text) async {
    final c = await _context();
    if (c != null && c.mounted) ScaffoldMessenger.maybeOf(c)?.showSnackBar(SnackBar(content: Text(text)));
  }

  /// true — ссылку открыли в приложении (или объяснили, почему нельзя): браузер не нужен.
  Future<bool> open(Uri uri) async {
    final link = parseBurrowLink(uri);
    if (link == null) return false;
    final sessions = await ref.read(sessionsProvider.future);
    final acc = accountForLink(link, sessions);
    // https-ссылка на сервер, где нет аккаунта, — обычный сайт: её откроет браузер.
    final web = uri.scheme != 'burrow';
    if (sessions.all.isEmpty) {
      if (web) return false;
      // Ещё ни одного аккаунта: сразу ко входу на этот сервер, ссылка откроется после.
      _pending = uri;
      _router.go('/server?domain=${Uri.encodeQueryComponent(link.domain)}');
      return true;
    }
    if (acc == null) {
      if (web) return false;
      if (link.kind == BurrowLinkKind.user && await _openRemoteUser(link)) return true;
      await _askLogin(uri, link);
      return true;
    }
    final switched = sessions.active?.id != acc.id;
    if (switched) {
      await ref.read(sessionsProvider.notifier).switchTo(acc.id);
      unawaited(_snack('Открыто в аккаунте @${acc.username}:${acc.domain}'));
    }
    switch (link.kind) {
      case BurrowLinkKind.user:
        _show('/user/${Uri.encodeComponent('@${link.value}')}', reset: switched);
      case BurrowLinkKind.chat:
      case BurrowLinkKind.join:
        if (switched) _router.go('/');
        await _openChat(acc, link);
    }
    return true;
  }

  /// Аккаунт добавили — открыть ссылку, ради которой входили.
  void onSessions(Sessions s) {
    final uri = _pending;
    final link = uri == null ? null : parseBurrowLink(uri);
    if (uri == null || link == null || accountForLink(link, s) == null) return;
    _pending = null;
    // После входа роутер сам уходит на список чатов — открываем поверх.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(open(uri)));
  }

  void _show(String location, {required bool reset}) {
    if (reset) {
      _router.go(location);
    } else {
      unawaited(_router.push(location));
    }
  }

  /// Профиль с другого сервера: открытый аккаунт видит его через федерацию.
  Future<bool> _openRemoteUser(BurrowLink link) async {
    final api = ref.read(apiProvider);
    if (api == null) return false;
    final address = '@${link.value}:${link.domain}';
    try {
      await api.user(address);
    } on ApiException catch (e) {
      if (e.code == 'not_found') {
        unawaited(_snack('Пользователь @${link.value} на ${link.domain} не найден'));
        return true;
      }
      return false;
    }
    _show('/user/${Uri.encodeComponent(address)}', reset: false);
    return true;
  }

  Future<void> _askLogin(Uri uri, BurrowLink link) async {
    final c = await _context();
    if (c == null || !c.mounted) return;
    final add = await showModalBottomSheet<bool>(
      context: c,
      showDragHandle: true,
      builder: (sheet) => NoAccountSheet(link: link),
    );
    if (add != true) return;
    _pending = uri;
    final ctx = _overlay;
    if (ctx != null && ctx.mounted) addAccount(ctx, server: link.domain);
  }

  Future<void> _openChat(AccountInfo acc, BurrowLink link) async {
    final api = ref.read(apiForProvider(acc.id));
    if (api == null) return;
    if (!await api.supports(ServerFeatures.chatLinks)) {
      unawaited(_snack('Сервер ${acc.domain} пока не умеет ссылки на группы и каналы — обновите его'));
      return;
    }
    final moderator =
        acc.id == ref.read(sessionProvider).value?.id &&
        (ref.read(meProvider).value?.isAdmin ?? false) &&
        await api.supports(ServerFeatures.chatDelete);
    final canReport = await api.supports(ServerFeatures.reports);
    final c = await _context();
    if (c == null || !c.mounted) return;
    final chatId = await showModalBottomSheet<String>(
      context: c,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => JoinChatSheet(
        api: api,
        link: link,
        account: acc.id,
        origin: originOf(acc.apiBase),
        moderator: moderator,
        canReport: canReport,
      ),
    );
    // Новый чат приходит событием chat.new; экран чата подхватит его из базы.
    if (chatId != null && chatId.isNotEmpty) unawaited(_router.push('/chat/${Uri.encodeComponent(chatId)}'));
  }
}

/// Ссылка на сервер, где на устройстве нет аккаунта: объясняем и предлагаем войти.
/// Закрывается с true, если человек хочет добавить аккаунт.
class NoAccountSheet extends StatelessWidget {
  const NoAccountSheet({super.key, required this.link});

  final BurrowLink link;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final what = switch (link.kind) {
      BurrowLinkKind.user => 'Профиль @${link.value} — на сервере ${link.domain}, а ваш сервер его не видит.',
      BurrowLinkKind.chat => 'Группа или канал @${link.value} — на сервере ${link.domain}.',
      BurrowLinkKind.join => 'Это приглашение в чат на сервере ${link.domain}.',
    };
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: CircleAvatar(
                    radius: 32,
                    backgroundColor: t.colorScheme.primary.withValues(alpha: 0.14),
                    child: Icon(Icons.dns_outlined, size: 30, color: t.colorScheme.primary),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Нет аккаунта на ${link.domain}',
                  textAlign: TextAlign.center,
                  style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  '$what Войдите в аккаунт на этом сервере — и ссылка откроется.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Добавить аккаунт'),
                ),
                const SizedBox(height: 4),
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
