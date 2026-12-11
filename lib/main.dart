import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'app/providers.dart';
import 'core/api/models.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/push/fcm.dart';
import 'core/push/notifications.dart';
import 'core/push/push_service.dart';
import 'core/sync/sync_engine.dart' show AccountInfo;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Intl.defaultLocale = 'ru';
  await initializeDateFormatting('ru');
  await Notifications.init();
  await PushService.init();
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

  @override
  void initState() {
    super.initState();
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
    // Android: в фоне дольше 30 секунд — закрываем сокет, дальше работают пуши.
    _lifecycle = AppLifecycleListener(
      onHide: () {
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

  /// Уведомление FCM знает сервер и получателя — по ним находим аккаунт.
  Future<void> _openPush(PushTarget t) async {
    final sessions = await ref.read(sessionsProvider.future);
    final acc = t.server.isEmpty ? null : sessions.forPush(t.server, t.to);
    if (t.server.isNotEmpty && acc == null) return; // аккаунт уже вышел
    await _openChat(OpenChat(t.chatId, account: acc?.id));
  }

  Future<void> _openChat(OpenChat c) async {
    if (!Notifications.isChatId(c.chatId) || !mounted) return;
    final sessions = await ref.read(sessionsProvider.future);
    if (c.account != null) {
      // Аккаунта уже нет на устройстве — не открываем чужой чат в другом аккаунте.
      if (sessions.byId(c.account!) == null) return;
      await ref.read(sessionsProvider.notifier).switchTo(c.account!);
    }
    if (mounted) ref.read(routerProvider).go('/chat/${c.chatId}');
  }

  @override
  void dispose() {
    _background?.cancel();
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
      // Системные подписи (Копировать, Вставить, Назад, выбор даты) — по-русски.
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}
