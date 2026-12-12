import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'app/providers.dart';
import 'core/api/models.dart';
import 'core/db/database.dart' show MessageRow;
import 'core/links/burrow_links.dart';
import 'features/links/link_opener.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/push/fcm.dart';
import 'core/push/notifications.dart';
import 'core/push/push_service.dart';
import 'features/update/update_required.dart';
import 'features/voice/player.dart';
import 'features/voice/voice_widgets.dart';
import 'core/sync/sync_engine.dart' show AccountInfo;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Intl.defaultLocale = 'ru';
  await initializeDateFormatting('ru');
  await Notifications.init();
  await PushService.init();
  await VoicePlayer.init();
  runApp(ProviderScope(retry: _retry, child: const BurrowApp()));
}

/// Повторять только сетевые сбои и недолго: отказ сервера (не найдено, нет прав)
/// повтором не исправить, а бесконечные попытки превращают ошибку в вечную загрузку.
Duration? _retry(int count, Object error) {
  if (error is ApiException && error.status != 0) return null;
  if (count >= 2) return null;
  return Duration(seconds: 1 << count);
}

class BurrowApp extends ConsumerStatefulWidget {
  const BurrowApp({super.key});

  @override
  ConsumerState<BurrowApp> createState() => _BurrowAppState();
}

class _BurrowAppState extends ConsumerState<BurrowApp> {
  late final AppLifecycleListener _lifecycle;
  Timer? _background;
  late final LinkOpener _links = LinkOpener(ref);
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    _wireVoice();
    // Нажали на уведомление — открыть этот чат (переключившись на его аккаунт).
    Notifications.onOpenChat = _openChat;
    Fcm.onOpenChat = _openPush;
    final launch = Notifications.takeLaunchChat();
    if (launch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openChat(launch));
    } else {
      // Запустили нажатием на уведомление FCM (его показывает Android-часть).
      Fcm.launchChat().then((t) {
        if (t != null && mounted) _openPush(t);
      });
    }
    _wireLinks();
    // Android: в фоне дольше 30 секунд — закрываем сокет, дальше работают пуши.
    _lifecycle = AppLifecycleListener(
      onInactive: _clearActiveChats,
      onHide: () {
        _clearActiveChats();
        if (!Platform.isAndroid) return;
        _background = Timer(const Duration(seconds: 30), () {
          for (final e in allEngines) {
            e.stop();
          }
        });
      },
      onShow: () {
        _background?.cancel();
        for (final e in allEngines) {
          e
            ..start()
            ..reconnectNow();
        }
      },
    );
  }

  void _clearActiveChats() {
    for (final e in allEngines) {
      e.setActiveChat(null);
    }
  }

  /// Ссылки burrow://… от системы (запуск по ссылке и пока приложение открыто)
  /// и ссылки на свои серверы из сообщений открываются в приложении.
  void _wireLinks() {
    burrowLinkHandler = _links.open;
    ref.listenManual(sessionsProvider, (_, next) {
      final s = next.value;
      if (s != null) _links.onSessions(s);
    });
    try {
      _linkSub = AppLinks().uriLinkStream.listen(
        // Не ждём кадра: окно, которое ничего не рисует (свёрнуто, в фоне), может
        // не дождаться его вовсе, и ссылка из уже открытого приложения терялась.
        // LinkOpener сам дожидается навигатора.
        (uri) {
          if (mounted) unawaited(_links.open(uri));
        },
        onError: (Object e) => debugPrint('links: $e'),
      );
    } catch (e) {
      debugPrint('links: $e'); // платформа без app_links
    }
  }

  /// Плеер голосовых: файл — из кеша аккаунта, следующее — из базы.
  void _wireVoice() {
    final player = VoicePlayer.instance;
    player.resolveFile = (t) async => ref.read(mediaCacheForProvider(t.accountId))?.get(t.mediaId);
    player.onHeard = (t) {
      if (t.mine || t.messageId == null) return;
      unawaited(engineById(t.accountId)?.markVoiceListened(t.messageId!));
    };
    player.nextTrack = (t) async {
      final db = ref.read(databaseProvider);
      var at = t.createdAt;
      var key = t.messageKey;
      MessageRow? row;
      List<Attachment> atts = const [];
      // Голосовое без файла (битое) пропускаем, очередь идёт дальше.
      for (var i = 0; i < 50; i++) {
        row = await db.nextVoice(t.accountId, t.chatId, at, key);
        if (row == null) return null;
        atts = Attachment.listFromJson(jsonDecode(row.attachments));
        if (atts.isNotEmpty) break;
        at = row.createdAt;
        key = row.clientMsgId;
      }
      if (row == null || atts.isEmpty) return null;
      final c = Content.fromJson(jsonDecode(row.content) as Map<String, dynamic>);
      final acc = ref.read(sessionsProvider).value?.byId(t.accountId);
      final mine = acc != null && row.senderId == acc.userId;
      var title = row.sender.split(':').first.replaceFirst('@', '');
      if (mine) {
        title = 'Вы';
      } else {
        final u = await ref.read(databaseProvider).knownUser(t.accountId, row.senderId);
        if (u != null) title = u.title;
      }
      return VoiceTrack(
        accountId: t.accountId,
        chatId: t.chatId,
        messageKey: row.clientMsgId,
        messageId: row.id,
        mine: mine,
        mediaId: atts.first.id,
        createdAt: row.createdAt,
        durationMs: c.duration,
        title: title,
        subtitle: t.subtitle,
      );
    };
  }

  /// Уведомление FCM знает сервер и получателя — по ним находим аккаунт.
  Future<void> _openPush(PushTarget t) async {
    final sessions = await ref.read(sessionsProvider.future);
    final acc = t.server.isEmpty ? null : sessions.forPush(t.server, t.to);
    if (t.server.isNotEmpty && acc == null) return; // аккаунт уже вышел
    await _openChat(OpenChat(t.chatId, account: acc?.id, requests: t.open == 'requests'));
  }

  Future<void> _openChat(OpenChat c) async {
    if (!Notifications.isChatId(c.chatId) || !mounted) return;
    final sessions = await ref.read(sessionsProvider.future);
    if (c.account != null) {
      // Аккаунта уже нет на устройстве — не открываем чужой чат в другом аккаунте.
      if (sessions.byId(c.account!) == null) return;
      await ref.read(sessionsProvider.notifier).switchTo(c.account!);
    }
    if (mounted) ref.read(routerProvider).go(c.requests ? '/chat/${c.chatId}/info/requests' : '/chat/${c.chatId}');
  }

  @override
  void dispose() {
    _background?.cancel();
    unawaited(_linkSub?.cancel());
    if (burrowLinkHandler == _links.open) burrowLinkHandler = null;
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Движки всех аккаунтов живут, пока аккаунты есть.
    for (final a in ref.watch(sessionsProvider).value?.all ?? const <AccountInfo>[]) {
      ref.watch(engineForProvider(a.id));
    }
    return MaterialApp.router(
      title: 'Burrow',
      debugShowCheckedModeBanner: false,
      theme: burrowLightTheme,
      darkTheme: burrowDarkTheme,
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(routerProvider),
      // Плашка голосового сверху, над любым экраном, как в Telegram.
      builder: (context, child) => UpdateGate(
        child: _WithPlayerBar(
          onOpen: (t) => _openChat(OpenChat(t.chatId, account: t.accountId)),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      // Системные подписи (Копировать, Вставить, Назад, выбор даты) — по-русски.
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}

class _WithPlayerBar extends StatelessWidget {
  const _WithPlayerBar({required this.child, required this.onOpen});

  final Widget child;
  final void Function(VoiceTrack t) onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: VoicePlayer.instance,
    builder: (context, _) {
      final on = VoicePlayer.instance.current != null;
      return Column(
        children: [
          NowPlayingBar(onOpen: onOpen),
          // Плашка уже заняла строку состояния — экрану под ней верхний отступ не нужен.
          Expanded(
            // Одна и та же обёртка всегда: иначе навигатор пересоздаётся при показе плашки.
            child: MediaQuery.removePadding(context: context, removeTop: on, child: child),
          ),
        ],
      );
    },
  );
}
