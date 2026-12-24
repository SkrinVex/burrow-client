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
import 'core/desktop/tray.dart';
import 'core/links/burrow_links.dart';
import 'core/media/prepare.dart';
import 'features/forward/chat_picker_sheet.dart';
import 'features/links/link_opener.dart';
import 'app/router.dart';
import 'app/appearance.dart';
import 'core/push/fcm.dart';
import 'core/push/notifications.dart';
import 'core/push/push_prefs.dart';
import 'core/push/push_service.dart';
import 'core/share/incoming_share.dart';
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
    // Нажали на уведомление или кнопку быстрого действия.
    Notifications.onOpenChat = _openChat;
    Notifications.onMarkRead = _markReadFromNotif;
    Notifications.onQuickReply = _quickReplyFromNotif;
    Fcm.onOpenChat = _openPush;
    if (DesktopTray.isSupported) {
      unawaited(
        PushPrefs.minimizeToTray().then((v) => DesktopTray.init(minimizeToTray: v, onHiddenChanged: _onTrayHidden)),
      );
    }
    final launch = Notifications.takeLaunchChat();
    if (launch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openChat(launch));
      unawaited(Fcm.launchChat());
    } else {
      // Запустили нажатием на уведомление FCM (его показывает Android-часть).
      Fcm.launchChat().then((t) {
        if (t != null && mounted) _openPush(t);
      });
    }
    _wireLinks();
    IncomingShareService.listen((payload) {
      _shares.add(payload);
      _scheduleShare();
    });
    // Android: в фоне дольше 30 секунд — закрываем сокет, дальше работают пуши.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (Platform.isAndroid) {
          _resumeConnections();
          unawaited(IncomingShareService.checkPending());
        }
        _scheduleShare();
      },
      onInactive: _clearActiveChats,
      onHide: () {
        _clearActiveChats();
        if (!Platform.isAndroid) return;
        _background?.cancel();
        _background = Timer(const Duration(seconds: 30), () {
          for (final e in allEngines) {
            e.stop();
          }
        });
      },
      onShow: () {
        if (!Platform.isAndroid) _resumeConnections();
      },
    );
  }

  void _resumeConnections() {
    _background?.cancel();
    for (final e in allEngines) {
      e
        ..start()
        ..reconnectNow();
    }
  }

  void _onTrayHidden(bool hidden) {
    if (hidden) {
      _clearActiveChats();
      for (final e in allEngines) {
        e.setAway(true);
      }
    } else {
      final activeId = ref.read(sessionsProvider).value?.activeId;
      for (final e in allEngines) {
        e
          ..setAway(e.account.id != activeId)
          ..start()
          ..reconnectNow();
      }
    }
  }

  void _clearActiveChats() {
    for (final e in allEngines) {
      e.setActiveChat(null);
    }
  }

  Future<void> _markReadFromNotif(String chatId, String? account, int chatSeq) async {
    final targetId = account ?? ref.read(sessionProvider).value?.id;
    if (targetId == null) return;
    final engine = engineById(targetId);
    if (engine == null) return;
    var seq = chatSeq;
    if (seq <= 0) {
      final chat = await ref.read(databaseProvider).chatById(targetId, chatId);
      seq = chat?.lastChatSeq ?? 0;
    }
    if (seq > 0) await engine.markRead(chatId, seq);
    await Notifications.cancelChat(chatId, server: engine.account.domain, userId: engine.account.userId);
  }

  Future<void> _quickReplyFromNotif(String chatId, String? account, String text, int chatSeq) async {
    final targetId = account ?? ref.read(sessionProvider).value?.id;
    if (targetId == null) return;
    final engine = engineById(targetId);
    if (engine == null) return;
    await engine.sendText(chatId, text);
    if (chatSeq > 0) await engine.markRead(chatId, chatSeq);
    await Notifications.cancelChat(chatId, server: engine.account.domain, userId: engine.account.userId);
  }

  /// Ссылки burrow://… от системы (запуск по ссылке и пока приложение открыто)
  /// и ссылки на свои серверы из сообщений открываются в приложении.
  void _wireLinks() {
    burrowLinkHandler = _links.open;
    ref.listenManual(sessionsProvider, (_, next) {
      final s = next.value;
      if (s != null) {
        _links.onSessions(s);
        if (Platform.isAndroid) {
          for (final a in s.all) {
            unawaited(
              Fcm.syncAccount(accountId: a.id, server: a.domain, userId: a.userId, apiBase: a.apiBase, token: a.token),
            );
          }
        }
      }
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
    await _openChat(
      OpenChat(
        t.chatId,
        account: acc?.id,
        requests: t.open == 'requests',
        reports: t.open == 'reports',
        summary: t.open == 'summary',
        reportId: t.reportId,
      ),
    );
  }

  Future<void> _openChat(OpenChat c) async {
    if (!mounted) return;
    if (!c.summary && !c.reports && !Notifications.isChatId(c.chatId)) return;
    final reportId = c.reports && Notifications.isChatId(c.reportId) ? c.reportId : '';
    final sessions = await ref.read(sessionsProvider.future);
    if (c.account != null) {
      // Аккаунта уже нет на устройстве — не открываем чужой чат в другом аккаунте.
      if (sessions.byId(c.account!) == null) return;
      await ref.read(sessionsProvider.notifier).switchTo(c.account!);
    }
    if (!mounted) return;
    final router = ref.read(routerProvider);
    if (c.summary) {
      router.go('/');
      return;
    }
    if (c.reports) {
      router.go(reportId.isEmpty ? '/settings/reports' : '/settings/reports/$reportId');
      return;
    }
    router.go(c.requests ? '/chat/${c.chatId}/info/requests' : '/chat/${c.chatId}');
  }

  final _shares = <IncomingSharePayload>[];
  bool _pickingShare = false;

  // Ждём готовности навигатора и активного аккаунта, не привязываясь
  // к скорости подключения. Несколько запросов открываем по очереди.
  void _scheduleShare() {
    if (!mounted || _shares.isEmpty || _pickingShare) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _shares.isEmpty || _pickingShare) return;
      if (Platform.isAndroid && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      final acc = ref.read(sessionProvider).value;
      if (acc == null) return;
      final ctx = ref.read(routerProvider).routerDelegate.navigatorKey.currentState?.overlay?.context;
      if (ctx == null || !ctx.mounted) {
        _scheduleShare();
        return;
      }
      _pickingShare = true;
      try {
        await _handleIncomingShare(_shares.removeAt(0), acc, ctx);
      } catch (e) {
        debugPrint('incoming share failed: ${e.runtimeType}');
        if (ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Не удалось открыть отправку')));
        }
      } finally {
        _pickingShare = false;
        _scheduleShare();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _handleIncomingShare(IncomingSharePayload payload, AccountInfo acc, BuildContext ctx) async {
    final api = ref.read(apiForProvider(acc.id));
    final engine = ref.read(engineForProvider(acc.id));
    if (api == null || engine == null) return;
    final resolved = await payload.resolve();
    if (resolved.files.isEmpty && resolved.text.isEmpty) {
      await _cleanupAndroidSharedCache(resolved.files);
      return;
    }

    final temps = <File>[];
    String? firstTargetId;
    try {
      if (!mounted || !ctx.mounted || ref.read(sessionProvider).value?.id != acc.id) return;
      final db = ref.read(databaseProvider);
      final summary = describeIncomingShare(files: resolved.files, text: resolved.text);
      final choice = await showShareTargetPickerSheet(ctx, accountId: acc.id, db: db, summary: summary);
      if (choice == null || choice.targets.isEmpty || !mounted || ref.read(sessionProvider).value?.id != acc.id) return;

      final bodyParts = <String>[
        if (payload.subject.isNotEmpty) payload.subject,
        if (resolved.text.isNotEmpty) resolved.text,
        if (choice.caption.trim().isNotEmpty) choice.caption.trim(),
      ];
      final combinedText = bodyParts.join('\n').trim();

      final uploaded = <Attachment>[];
      if (resolved.files.isNotEmpty) {
        if (ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
            SnackBar(
              content: Text('Отправка файлов (${resolved.files.length})…'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
        for (final f in resolved.files) {
          try {
            final prep = await prepareForUpload(f);
            if (prep.temporary) temps.add(prep.file);
            final att = await api.upload(prep.file, name: prep.name, mime: prep.mime);
            uploaded.add(att);
          } catch (e) {
            debugPrint('share upload: $e');
            if (ctx.mounted) {
              ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Не удалось загрузить файл')));
            }
          }
        }
      }

      if (uploaded.isEmpty && combinedText.isEmpty) return;

      try {
        for (final t in choice.targets) {
          final targetId = await resolveTargetChatId(t, api, engine: engine, myUsername: acc.username);
          firstTargetId ??= targetId;
          if (uploaded.isNotEmpty) {
            await engine.sendMedia(targetId, uploaded, caption: combinedText);
          } else {
            await engine.sendText(targetId, combinedText);
          }
        }
      } catch (e) {
        debugPrint('share send: $e');
        if (ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Не удалось отправить')));
        }
      }
    } finally {
      for (final t in temps) {
        try {
          if (await t.exists()) await t.delete();
        } catch (_) {}
      }
      await _cleanupAndroidSharedCache(resolved.files);
    }

    if (mounted && firstTargetId != null) {
      ref.read(routerProvider).go('/chat/$firstTargetId');
    }
  }

  Future<void> _cleanupAndroidSharedCache(List<File> files) async {
    if (!Platform.isAndroid) return;
    for (final f in files) {
      try {
        if (f.parent.path.endsWith('/shared') && f.parent.parent.path.endsWith('/cache')) {
          if (await f.exists()) await f.delete();
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _background?.cancel();
    unawaited(_linkSub?.cancel());
    if (burrowLinkHandler == _links.open) burrowLinkHandler = null;
    IncomingShareService.stop();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _scheduleShare();
    // Движки всех аккаунтов живут, пока аккаунты есть.
    for (final a in ref.watch(sessionsProvider).value?.all ?? const <AccountInfo>[]) {
      ref.watch(engineForProvider(a.id));
    }
    if (DesktopTray.isSupported) {
      ref.listen<int>(totalUnreadProvider, (prev, next) {
        if (prev != next) unawaited(DesktopTray.setUnreadCount(next));
      });
    }
    return MaterialApp.router(
      title: 'Burrow',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(themesProvider).light,
      darkTheme: ref.watch(themesProvider).dark,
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
