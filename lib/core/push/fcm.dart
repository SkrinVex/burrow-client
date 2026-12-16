import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show debugPrint;

/// Мост к нативной части FCM (android/…/PushBridge.kt). Плагины Firebase не нужны:
/// пуш принимает и показывает Android-сервис, сюда приходят только токен и нажатия.
class Fcm {
  Fcm._();

  static const _ch = MethodChannel('burrow/fcm');

  /// Новый токен FCM (Google иногда меняет его сам).
  static void Function(String token)? onToken;

  /// Нажали на уведомление, пока приложение было открыто в фоне.
  static void Function(PushTarget target)? onOpenChat;

  static void init() {
    if (!Platform.isAndroid) return;
    _ch.setMethodCallHandler((call) async {
      final arg = call.arguments;
      switch (call.method) {
        case 'token' when arg is String:
          onToken?.call(arg);
        case 'openChat':
          final t = PushTarget.from(arg);
          if (t != null) onOpenChat?.call(t);
      }
    });
  }

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('fcm $method: $e');
      return null;
    }
  }

  /// В сборке есть Firebase (google-services.json).
  static Future<bool> available() async => await _call<bool>('available') ?? false;

  /// Токен устройства; null — нет сервисов Google или сети.
  static Future<String?> token() => _call<String>('token');

  /// Ключ, которым сервер шифрует пуши для этого устройства (свой у каждого сервера).
  static Future<String?> key(String server, String user) => _call<String>('key', {'server': server, 'user': user});

  /// Забыть ключ и токен (выход из последнего аккаунта, переход на UnifiedPush).
  static Future<void> forget() => _call<void>('forget');

  /// Пуши этого аккаунта больше не показывать (вышли из него).
  static Future<void> dropAccount(String server, String user) =>
      _call<void>('dropAccount', {'server': server, 'user': user});

  /// Чат, по уведомлению которого запустили приложение.
  static Future<PushTarget?> launchChat() async => PushTarget.from(await _call<Object>('launchChat'));

  static Future<String> manufacturer() async => (await _call<String>('manufacturer') ?? '').toLowerCase();

  static Future<String?> conversation(String key, String title, String path) =>
      _call<String>('conversation', {'key': key, 'title': title, 'path': path});

  /// Показывать ли текст в уведомлениях, нарисованных без Flutter.
  static Future<void> setPreview(bool on) => _call<void>('setPreview', {'on': on});

  /// Чат открыт — стопка строк его уведомления начинается заново. [key] — см. Notifications.keyFor.
  static Future<void> clearChat(String key) => _call<void>('clearChat', {'chat': key});

  /// Сохранить токен и адрес API аккаунта в шифрованном хранилище для фонового «Ответить»/«Прочитано».
  static Future<void> syncAccount({
    required String accountId,
    required String server,
    required String userId,
    required String apiBase,
    required String token,
  }) => _call<void>('syncAccount', {
    'accountId': accountId,
    'server': server,
    'user': userId,
    'apiBase': apiBase,
    'token': token,
  });
}

/// Куда ведёт нажатое уведомление: чат и (если известно) чей аккаунт.
class PushTarget {
  const PushTarget(this.chatId, {this.server = '', this.to = '', this.open = '', this.reportId = ''});

  final String chatId;
  final String server;
  final String to;

  /// Что открыть в приложении: '' — сам чат, 'requests' — заявки, 'reports' — жалобы.
  final String open;
  final String reportId;

  static PushTarget? from(Object? v) {
    if (v is String) return PushTarget(v);
    if (v is Map) {
      String str(String k) => v[k] is String ? v[k] as String : '';
      final open = str('open');
      final chat = v['chat'];
      if (chat is! String && open != 'reports') return null;
      return PushTarget(
        chat is String ? chat : '',
        server: str('server'),
        to: str('to'),
        open: open,
        reportId: str('report_id'),
      );
    }
    return null;
  }
}
