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
    // Нажали на уведомление — открыть этот чат.
    Notifications.onOpenChat = (id) => ref.read(routerProvider).go('/chat/$id');
    Fcm.onOpenChat = Notifications.openChat;
    final launch = Notifications.takeLaunchChat();
    if (launch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(routerProvider).go('/chat/$launch'));
    } else {
      // Запустили нажатием на уведомление FCM (его показывает Android-часть).
      Fcm.launchChat().then((id) {
        if (id != null && Notifications.isChatId(id) && mounted) ref.read(routerProvider).go('/chat/$id');
      });
    }
    // Android: в фоне дольше 30 секунд — закрываем сокет, дальше работают пуши.
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (!Platform.isAndroid) return;
        _background = Timer(const Duration(seconds: 30), () => ref.read(engineProvider)?.stop());
      },
      onShow: () {
        _background?.cancel();
        ref.read(engineProvider)
          ?..start()
          ..reconnectNow();
      },
    );
  }

  @override
  void dispose() {
    _background?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(engineProvider); // движок живёт, пока есть сессия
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
