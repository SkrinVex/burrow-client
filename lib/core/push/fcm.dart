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
  static void Function(String chatId)? onOpenChat;

  static void init() {
    if (!Platform.isAndroid) return;
    _ch.setMethodCallHandler((call) async {
      final arg = call.arguments;
      if (arg is! String) return;
      switch (call.method) {
        case 'token':
          onToken?.call(arg);
        case 'openChat':
          onOpenChat?.call(arg);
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

  /// Ключ, которым сервер шифрует пуши для этого устройства.
  static Future<String?> key(String server) => _call<String>('key', {'server': server});

  /// Забыть ключ и токен (выход из аккаунта, переход на UnifiedPush).
  static Future<void> forget() => _call<void>('forget');

  /// Чат, по уведомлению которого запустили приложение.
  static Future<String?> launchChat() => _call<String>('launchChat');

  static Future<String> manufacturer() async => (await _call<String>('manufacturer') ?? '').toLowerCase();

  /// Показывать ли текст в уведомлениях, нарисованных без Flutter.
  static Future<void> setPreview(bool on) => _call<void>('setPreview', {'on': on});

  /// Чат открыт — стопка строк его уведомления начинается заново.
  static Future<void> clearChat(String chatId) => _call<void>('clearChat', {'chat': chatId});
}
