import 'dart:convert';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart' show Color, debugPrint;

import 'fcm.dart';

/// Системные уведомления: от кого и начало текста (можно скрыть в настройках).
class Notifications {
  Notifications._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  /// Нажали на уведомление — открыть чат (задаётся приложением). [account] — id
  /// аккаунта, в который пришло сообщение (null — старое уведомление, открытый аккаунт).
  static void Function(OpenChat target)? onOpenChat;
  static OpenChat? _pendingChat;

  /// Чат, по уведомлению которого приложение было запущено.
  static OpenChat? takeLaunchChat() {
    final c = _pendingChat;
    _pendingChat = null;
    return c;
  }

  static Future<void> init() async {
    if (_ready) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_burrow'),
          linux: LinuxInitializationSettings(defaultActionName: 'Открыть'),
          windows: WindowsInitializationSettings(
            appName: 'Burrow',
            appUserModelId: 'Burrow.Messenger',
            guid: '6b0f7c62-3f9e-4d0b-9f6b-2a4c1b7e5d10',
          ),
        ),
        onDidReceiveNotificationResponse: (r) => _open(r.payload),
      );
      _ready = true;
    } catch (e) {
      // Нет службы уведомлений (Linux без D-Bus, тесты) — живём без них.
      debugPrint('notifications: $e');
      return;
    }
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) _pendingChat = _chatOf(launch!.notificationResponse?.payload);
    } catch (_) {
      // На Linux запуск по уведомлению не поддерживается — не страшно.
    }
  }

  /// Android 13+: спросить разрешение показывать уведомления.
  static Future<void> requestPermission() async {
    if (!Platform.isAndroid) return;
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  static OpenChat? _chatOf(String? payload) {
    if (payload == null) return null;
    try {
      final j = jsonDecode(payload) as Map<String, dynamic>;
      final id = j['chat_id'], acc = j['account'];
      return id is String && isChatId(id)
          ? OpenChat(id, account: acc is String ? acc : null, requests: j['open'] == 'requests')
          : null;
    } catch (_) {
      return null;
    }
  }

  static void _open(String? payload) {
    final chat = _chatOf(payload);
    if (chat == null) return;
    if (onOpenChat != null) {
      onOpenChat!(chat);
    } else {
      _pendingChat = chat;
    }
  }

  /// Уведомление чата в аккаунте: один чат может быть у двух аккаунтов одного сервера.
  /// Так же считает Android-часть (PushBridge.Payload.key).
  static String keyFor(String chatId, String server, String userId) => '$server/$userId/$chatId';

  /// Один чат — одно уведомление: новое заменяет предыдущее.
  /// FNV-1a — тот же номер считает Android-часть (PushBridge.notificationId),
  /// поэтому открытый чат убирает и уведомление, показанное без Flutter.
  static int idFor(String chatId) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(chatId)) {
      h = ((h ^ b) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  /// Похоже на id чата (UUID). Чат открывается по адресу `/chat/id`, а запустить
  /// приложение с произвольным id может любое другое приложение на телефоне, — поэтому
  /// всё остальное отбрасываем, чтобы нельзя было подсунуть другой путь.
  static bool isChatId(String id) => RegExp(r'^[0-9a-fA-F-]{8,64}$').hasMatch(id);

  /// Открыть чат по нажатию на уведомление (в том числе нативное, FCM).
  static void openChat(String chatId, {String? account}) => _open(jsonEncode({'chat_id': chatId, 'account': ?account}));

  /// Уведомление о заявке на вступление: админу — новая заявка (нажатие открывает
  /// список заявок), заявителю — отказ. Отдельный канал: их не путать с сообщениями.
  static Future<void> showJoin({
    required String chatId,
    String? account,
    required String key,
    required String title,
    required String body,
    bool requests = false,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: idFor(key),
        title: title,
        body: body,
        // Отказ открывать некуда: в чат заявителя не пустили.
        payload: requests ? jsonEncode({'chat_id': chatId, 'account': ?account, 'open': 'requests'}) : null,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'requests',
            'Заявки на вступление',
            importance: Importance.high,
            priority: Priority.high,
            visibility: NotificationVisibility.private,
            color: Color(0xFFFF8A3D),
          ),
          linux: LinuxNotificationDetails(category: LinuxNotificationCategory.imReceived),
        ),
      );
    } catch (e) {
      debugPrint('notify join: $e');
    }
  }

  /// Ключ уведомления о заявках чата: своё, не заменяет уведомление о сообщениях.
  /// Так же считает Android-часть (PushBridge, пуш join_request).
  static String requestsKey(String chatId, String server, String userId) =>
      '${keyFor(chatId, server, userId)}/requests';

  /// Ключ уведомления о безопасности аккаунта: одно на аккаунт, новое заменяет старое.
  /// Так же считает Android-часть (PushBridge, пуш security).
  static String securityKey(String server, String userId) => 'security/$server/$userId';

  /// Тревога о безопасности аккаунта (чужой вход без кода, 2FA выключил администратор).
  /// Нажатие просто открывает приложение: там висит плашка с подробностями.
  static Future<void> showSecurity({required String key, required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: idFor(key),
        title: 'Безопасность аккаунта',
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'security',
            'Безопасность аккаунта',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.status,
            visibility: NotificationVisibility.private,
            color: Color(0xFFFF8A3D),
          ),
          linux: LinuxNotificationDetails(urgency: LinuxNotificationUrgency.critical),
        ),
      );
    } catch (e) {
      debugPrint('notify security: $e');
    }
  }

  static Future<void> show({
    required String chatId,
    String? account,
    String? key,
    required String title,
    required String body,
    bool mention = false,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: idFor(key ?? chatId),
        title: title,
        body: body,
        payload: jsonEncode({'chat_id': chatId, 'account': ?account}),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            mention ? 'mentions' : 'messages',
            mention ? 'Упоминания' : 'Сообщения',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            // На заблокированном экране — без текста.
            visibility: NotificationVisibility.private,
            color: const Color(0xFFFF8A3D),
          ),
          linux: const LinuxNotificationDetails(category: LinuxNotificationCategory.imReceived),
        ),
      );
    } catch (e) {
      debugPrint('notify: $e');
    }
  }

  /// Проверка из настроек. Ошибку отдаёт наружу, чтобы показать, что не так.
  static Future<bool> test() async {
    if (!_ready) await init();
    if (!_ready) return false;
    await _plugin.show(
      id: 1,
      title: 'Burrow',
      body: 'Уведомления работают',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'messages',
          'Сообщения',
          importance: Importance.high,
          color: Color(0xFFFF8A3D),
        ),
        linux: LinuxNotificationDetails(category: LinuxNotificationCategory.imReceived),
      ),
    );
    return true;
  }

  /// Убрать уведомление чата: и по ключу аккаунта, и старое (от сервера без получателя).
  static Future<void> cancelChat(String chatId, {String? server, String? userId}) async {
    final keys = [chatId, if (server != null && userId != null) keyFor(chatId, server, userId)];
    for (final k in keys) {
      if (Platform.isAndroid) await Fcm.clearChat(k);
      if (!_ready) continue;
      try {
        await _plugin.cancel(id: idFor(k));
      } catch (_) {}
    }
  }
}

/// Чат из нажатого уведомления и аккаунт, которому оно пришло.
class OpenChat {
  const OpenChat(this.chatId, {this.account, this.requests = false});

  final String chatId;
  final String? account;

  /// Открыть не сам чат, а заявки на вступление в него.
  final bool requests;
}
