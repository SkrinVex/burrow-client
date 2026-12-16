import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart' show Color, debugPrint;

import '../desktop/tray.dart';
import '../media/media_cache.dart';
import 'fcm.dart';

/// У группы значок относится к беседе, имя автора — к отдельному сообщению.
MessagingStyleInformation conversationStyle({required String title, required String body, String? sender}) {
  final author = sender == null ? '' : sanitizeNotifText(sender);
  final group = author.isNotEmpty;
  final prefix = '$author: ';
  return MessagingStyleInformation(
    const Person(name: 'Вы'),
    conversationTitle: group ? title : null,
    groupConversation: group,
    messages: [
      Message(
        group && body.startsWith(prefix) ? body.substring(prefix.length) : body,
        DateTime.now(),
        Person(name: group ? author : title),
      ),
    ],
  );
}

Future<File?> notificationAvatar(MediaCache? cache, String? mediaId, {String? fallback}) async {
  if (cache == null) return null;
  for (final id in [mediaId, fallback]) {
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(id)) continue;
    try {
      final cached = await cache.cached(id, avatar: true);
      final file =
          cached ??
          (id == mediaId ? await cache.get(id, avatar: true).timeout(const Duration(milliseconds: 600)) : null);
      if (file != null && await file.length() > 0) return file;
    } catch (_) {
      // Ошибка чтения кеша не должна мешать показу уведомления.
    }
  }
  return null;
}

String missedMessagesText(int count) {
  final noun = count % 100 >= 11 && count % 100 <= 14
      ? 'новых сообщений'
      : switch (count % 10) {
          1 => 'новое сообщение',
          2 || 3 || 4 => 'новых сообщения',
          _ => 'новых сообщений',
        };
  return '$count $noun';
}

String missedChatsText(List<String> titles) {
  final names = titles
      .take(3)
      .map((name) => name.runes.length > 32 ? '${String.fromCharCodes(name.runes.take(32))}…' : name)
      .join(', ');
  return titles.length > 3 ? '$names и ещё ${titles.length - 3}' : names;
}

/// Убирает управляющие символы, ломающие Windows Toast XML и системные уведомления.
String sanitizeNotifText(String s) => s.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), ' ').trim();

/// Разобранное действие пользователя над уведомлением.
sealed class NotifAction {
  const NotifAction();
}

class OpenChatAction extends NotifAction {
  const OpenChatAction(this.target);
  final OpenChat target;
}

class MarkReadAction extends NotifAction {
  const MarkReadAction({required this.chatId, this.account, required this.chatSeq});
  final String chatId;
  final String? account;
  final int chatSeq;
}

class QuickReplyAction extends NotifAction {
  const QuickReplyAction({required this.chatId, this.account, required this.text, required this.chatSeq});
  final String chatId;
  final String? account;
  final String text;
  final int chatSeq;
}

Map<String, dynamic>? _decodeMap(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final v = jsonDecode(raw);
    return v is Map<String, dynamic> ? v : null;
  } catch (_) {
    return null;
  }
}

/// Разбирает отклик уведомления с Android, Linux и Windows (включая quick reply в data['reply']).
NotifAction? parseNotificationResponse({
  String? actionId,
  String? payload,
  String? input,
  Map<String, dynamic> data = const {},
}) {
  final actJson = _decodeMap(actionId);
  final payJson = _decodeMap(payload);
  final base = actJson ?? payJson;
  if (base == null) return null;

  final account = base['account'] is String ? base['account'] as String : null;
  if (base['open'] == 'summary' && account != null) {
    return OpenChatAction(OpenChat('', account: account, summary: true));
  }
  if (base['open'] == 'reports') {
    final rawReportId = base['report_id'];
    final reportId = rawReportId is String && Notifications.isChatId(rawReportId) ? rawReportId : '';
    return OpenChatAction(OpenChat('', account: account, reports: true, reportId: reportId));
  }

  final chatId = base['chat_id'];
  if (chatId is! String || !Notifications.isChatId(chatId)) return null;
  final chatSeq = (base['chat_seq'] as num?)?.toInt() ?? (payJson?['chat_seq'] as num?)?.toInt() ?? 0;

  final act = actJson?['act'] as String? ?? (actionId == 'mark_read' || actionId == 'reply' ? actionId : null);
  if (act == 'mark_read') {
    return MarkReadAction(chatId: chatId, account: account, chatSeq: chatSeq);
  }
  if (act == 'reply') {
    final text = (input != null && input.isNotEmpty) ? input : (data['reply']?.toString() ?? '');
    return QuickReplyAction(chatId: chatId, account: account, text: text, chatSeq: chatSeq);
  }

  return OpenChatAction(OpenChat(chatId, account: account, requests: base['open'] == 'requests'));
}

const _bgActionPortName = 'burrow.notifications.bg_action';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {
  final port = IsolateNameServer.lookupPortByName(_bgActionPortName);
  port?.send(<String, dynamic>{
    'actionId': response.actionId,
    'payload': response.payload,
    'input': response.input,
    'data': response.data,
  });
}

/// Системные уведомления: от кого, текст, кнопки «Прочитано» и «Ответить».
class Notifications {
  Notifications._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static final _summaryChats = <String, Set<String>>{};
  static ReceivePort? _bgPort;

  /// Нажали на уведомление — открыть чат (задаётся приложением).
  static void Function(OpenChat target)? onOpenChat;

  /// Нажали «Прочитано» прямо в уведомлении.
  static Future<void> Function(String chatId, String? account, int chatSeq)? onMarkRead;

  /// Отправили быстрый ответ из уведомления.
  static Future<void> Function(String chatId, String? account, String text, int chatSeq)? onQuickReply;

  static OpenChat? _pendingChat;

  /// Чат, по уведомлению которого приложение было запущено.
  static OpenChat? takeLaunchChat() {
    final c = _pendingChat;
    _pendingChat = null;
    return c;
  }

  static String? _windowsIconPath() {
    try {
      final dir = File(Platform.resolvedExecutable).parent.path;
      final icon = File('$dir/data/flutter_assets/assets/brand/icon-256.png');
      if (icon.existsSync()) return icon.path;
    } catch (_) {}
    return null;
  }

  static void _registerBgPort() {
    _bgPort?.close();
    final port = ReceivePort();
    _bgPort = port;
    IsolateNameServer.removePortNameMapping(_bgActionPortName);
    IsolateNameServer.registerPortWithName(port.sendPort, _bgActionPortName);
    port.listen((msg) {
      if (msg is! Map) return;
      final rawData = msg['data'];
      final data = rawData is Map ? Map<String, dynamic>.from(rawData) : const <String, dynamic>{};
      final act = parseNotificationResponse(
        actionId: msg['actionId'] as String?,
        payload: msg['payload'] as String?,
        input: msg['input'] as String?,
        data: data,
      );
      _handleAction(act);
    });
  }

  static Future<void> init() async {
    if (_ready) return;
    _registerBgPort();
    try {
      final ok = await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@drawable/ic_stat_burrow'),
          linux: const LinuxInitializationSettings(defaultActionName: 'Открыть'),
          windows: WindowsInitializationSettings(
            appName: 'Burrow',
            appUserModelId: 'Burrow.Messenger',
            guid: '6b0f7c62-3f9e-4d0b-9f6b-2a4c1b7e5d10',
            iconPath: _windowsIconPath(),
          ),
        ),
        onDidReceiveNotificationResponse: _handleResponse,
        onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
      );
      if (ok == false) return;
      _ready = true;
    } catch (e) {
      // Нет службы уведомлений (Linux без D-Bus, тесты) — живём без них.
      debugPrint('notifications: $e');
      return;
    }
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final act = parseNotificationResponse(
          actionId: launch!.notificationResponse?.actionId,
          payload: launch.notificationResponse?.payload,
          input: launch.notificationResponse?.input,
          data: launch.notificationResponse?.data ?? const {},
        );
        if (act is OpenChatAction) _pendingChat = act.target;
      }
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

  static void Function(String)? roomAction;
  static const _roomId = 0x425652;
  static Future<void> hideRoom() async {
    if (_ready) await _plugin.cancel(id: _roomId);
  }

  static Future<void> showRoom(String key, String title, String status, bool mic, bool enabled) async {
    if (!_ready) return;
    final action = mic ? 'mute' : 'unmute';
    final label = mic ? 'Выключить микрофон' : 'Включить микрофон';
    await _plugin.show(
      id: _roomId,
      title: 'Голосовая комната · ${sanitizeNotifText(title)}',
      body: status,
      payload: 'room/$key/open',
      notificationDetails: NotificationDetails(
        linux: LinuxNotificationDetails(
          resident: true,
          suppressSound: true,
          timeout: const LinuxNotificationTimeout.expiresNever(),
          actions: [
            if (enabled) LinuxNotificationAction(key: 'room/$key/$action', label: label),
            LinuxNotificationAction(key: 'room/$key/leave', label: 'Выйти'),
          ],
        ),
        windows: WindowsNotificationDetails(
          audio: WindowsNotificationAudio.silent(),
          actions: [
            if (enabled) WindowsAction(content: label, arguments: 'room/$key/$action'),
            WindowsAction(content: 'Выйти', arguments: 'room/$key/leave'),
          ],
        ),
      ),
    );
  }

  static void _handleResponse(NotificationResponse r) {
    for (final value in [r.actionId, r.payload]) {
      if (value != null && value.startsWith('room/')) {
        roomAction?.call(value);
        return;
      }
    }

    final act = parseNotificationResponse(actionId: r.actionId, payload: r.payload, input: r.input, data: r.data);
    _handleAction(act);
  }

  static void _handleAction(NotifAction? act) {
    switch (act) {
      case OpenChatAction(:final target):
        unawaited(DesktopTray.showWindow());
        if (onOpenChat != null) {
          onOpenChat!(target);
        } else {
          _pendingChat = target;
        }
      case MarkReadAction(:final chatId, :final account, :final chatSeq):
        unawaited(onMarkRead?.call(chatId, account, chatSeq));
      case QuickReplyAction(:final chatId, :final account, :final text, :final chatSeq):
        final trimmed = text.trim();
        if (trimmed.isNotEmpty) {
          unawaited(onQuickReply?.call(chatId, account, trimmed, chatSeq));
        }
      case null:
        break;
    }
  }

  /// Уведомление чата в аккаунте: один чат может быть у двух аккаунтов одного сервера.
  /// Так же считает Android-часть (PushBridge.Payload.key).
  static String keyFor(String chatId, String server, String userId) => '$server/$userId/$chatId';

  /// Один чат — одно уведомление: новое заменяет предыдущее.
  /// FNV-1a — тот же номер считает Android-часть (PushBridge.notificationId).
  static int idFor(String chatId) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(chatId)) {
      h = ((h ^ b) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  /// Похоже на id чата (UUID). Отбрасываем произвольные пути при запуске извне.
  static bool isChatId(String id) => RegExp(r'^[0-9a-fA-F-]{8,64}$').hasMatch(id);

  /// Открыть чат по нажатию на уведомление (в том числе нативное, FCM).
  static void openChat(String chatId, {String? account}) {
    if (!isChatId(chatId)) return;
    final target = OpenChat(chatId, account: account);
    if (onOpenChat != null) {
      onOpenChat!(target);
    } else {
      _pendingChat = target;
    }
  }

  static String _actionArgs(String act, String chatId, String? account, int chatSeq) =>
      jsonEncode({'act': act, 'chat_id': chatId, 'account': ?account, 'chat_seq': chatSeq});

  /// Уведомление о заявке на вступление.
  static Future<void> showJoin({
    required String chatId,
    String? account,
    required String key,
    required String title,
    required String body,
    bool requests = false,
  }) async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        id: idFor(key),
        title: sanitizeNotifText(title),
        body: sanitizeNotifText(body),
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

  static String requestsKey(String chatId, String server, String userId) =>
      '${keyFor(chatId, server, userId)}/requests';

  static String summaryKey(String server, String userId) => 'summary/$server/$userId';

  static String securityKey(String server, String userId) => 'security/$server/$userId';

  static String reportKey(String reportId, String server, String userId) =>
      'report/$server/$userId/${reportId.isEmpty ? 'all' : reportId}';

  /// Уведомление администратору о новой жалобе.
  static Future<void> showReport({
    required String reportId,
    String? account,
    required String key,
    required String title,
    required String body,
  }) async {
    if (!_ready) await init();
    if (!_ready) return;
    final cleanTitle = sanitizeNotifText(title);
    final cleanBody = sanitizeNotifText(body);
    try {
      await _plugin.show(
        id: idFor(key),
        title: cleanTitle.isEmpty ? 'Новая жалоба' : cleanTitle,
        body: cleanBody.isEmpty ? 'Откройте раздел жалоб для проверки' : cleanBody,
        payload: jsonEncode({'open': 'reports', if (reportId.isNotEmpty) 'report_id': reportId, 'account': ?account}),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'reports',
            'Жалобы и модерация',
            importance: Importance.high,
            priority: Priority.high,
            visibility: NotificationVisibility.private,
            color: Color(0xFFFF8A3D),
          ),
          linux: LinuxNotificationDetails(category: LinuxNotificationCategory.imReceived),
        ),
      );
    } catch (e) {
      debugPrint('notify report: $e');
    }
  }

  /// Тревога о безопасности аккаунта.
  static Future<void> showSecurity({required String key, required String body}) async {
    if (!_ready) await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        id: idFor(key),
        title: 'Безопасность аккаунта',
        body: sanitizeNotifText(body),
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
    int chatSeq = 0,
    bool canReply = true,
    File? avatar,
    String? groupSender,
    Set<String> summaryChats = const {},
    bool onlyAlertOnce = false,
  }) async {
    final summary = summaryChats.isNotEmpty;
    if (!_ready) await init();
    if (!_ready) return;
    final cleanTitle = sanitizeNotifText(title);
    final cleanBody = sanitizeNotifText(body);
    final shortcut = Platform.isAndroid && !summary && key != null && avatar != null && cleanTitle.isNotEmpty
        ? await Fcm.conversation(key, cleanTitle, avatar.path)
        : null;
    try {
      await _plugin.show(
        id: idFor(key ?? chatId),
        title: cleanTitle.isEmpty ? 'Burrow' : cleanTitle,
        body: cleanBody.isEmpty ? 'Новое сообщение' : cleanBody,
        payload: summary
            ? jsonEncode({'open': 'summary', 'account': account})
            : jsonEncode({'chat_id': chatId, 'account': ?account, 'chat_seq': chatSeq}),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            mention ? 'mentions' : 'messages',
            mention ? 'Упоминания' : 'Сообщения',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            onlyAlertOnce: onlyAlertOnce,
            shortcutId: shortcut,
            styleInformation: shortcut == null
                ? null
                : conversationStyle(
                    title: cleanTitle,
                    body: cleanBody.isEmpty ? 'Новое сообщение' : cleanBody,
                    sender: groupSender,
                  ),
            largeIcon: avatar == null || shortcut != null ? null : FilePathAndroidBitmap(avatar.path),
            visibility: NotificationVisibility.private,
            color: const Color(0xFFFF8A3D),
            actions: summary
                ? const []
                : [
                    const AndroidNotificationAction(
                      'mark_read',
                      'Прочитано',
                      showsUserInterface: false,
                      cancelNotification: true,
                    ),
                    if (canReply)
                      const AndroidNotificationAction(
                        'reply',
                        'Ответить',
                        showsUserInterface: false,
                        cancelNotification: true,
                        inputs: [AndroidNotificationActionInput(label: 'Ответить…')],
                      ),
                  ],
          ),
          linux: LinuxNotificationDetails(
            icon: avatar == null ? null : FilePathLinuxIcon(avatar.path),
            category: LinuxNotificationCategory.imReceived,
            actions: summary ? const [] : const [LinuxNotificationAction(key: 'mark_read', label: 'Прочитано')],
          ),
          windows: WindowsNotificationDetails(
            images: [
              if (avatar != null)
                WindowsImage(
                  avatar.absolute.uri,
                  altText: 'Аватар',
                  placement: WindowsImagePlacement.appLogoOverride,
                  crop: WindowsImageCrop.circle,
                ),
            ],
            inputs: !summary && canReply
                ? const [WindowsTextInput(id: 'reply', placeHolderContent: 'Ответить…')]
                : const [],
            actions: summary
                ? const []
                : [
                    if (canReply)
                      WindowsAction(
                        content: 'Ответить',
                        arguments: _actionArgs('reply', chatId, account, chatSeq),
                        inputId: 'reply',
                      ),
                    WindowsAction(content: 'Прочитано', arguments: _actionArgs('mark_read', chatId, account, chatSeq)),
                  ],
          ),
        ),
      );
      if (summary && key != null) _summaryChats[key] = summaryChats.toSet();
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

  static Future<void> cancelSummary(String server, String userId) async {
    final key = summaryKey(server, userId);
    _summaryChats.remove(key);
    if (!_ready) return;
    try {
      await _plugin.cancel(id: idFor(key));
    } catch (_) {}
  }

  /// Убрать уведомление чата: и по ключу аккаунта, и старое (от сервера без получателя).
  static Future<void> cancelChat(String chatId, {String? server, String? userId}) async {
    if (server != null && userId != null) {
      final remaining = _summaryChats[summaryKey(server, userId)];
      if (remaining != null && remaining.remove(chatId) && remaining.isEmpty) {
        await cancelSummary(server, userId);
      }
    }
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

/// Цель перехода по нажатию на уведомление: чат, заявки или жалобы.
class OpenChat {
  const OpenChat(
    this.chatId, {
    this.account,
    this.requests = false,
    this.reports = false,
    this.summary = false,
    this.reportId = '',
  });

  final String chatId;
  final String? account;

  /// Открыть не сам чат, а заявки на вступление в него.
  final bool requests;

  /// Открыть раздел жалоб (и при наличии [reportId] — конкретную карточку).
  final bool reports;
  final bool summary;
  final String reportId;
}
