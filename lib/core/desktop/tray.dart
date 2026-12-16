import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Системный трей и фоновая работа на Windows и Linux.
class DesktopTray {
  DesktopTray._();

  static const MethodChannel _channel = MethodChannel('burrow/tray');

  static bool _initialized = false;
  static bool _available = false;
  static int _unreadCount = 0;
  static bool _hidden = false;
  static final ValueNotifier<bool> hiddenNotifier = ValueNotifier<bool>(false);
  static void Function(bool hidden)? _onHiddenChanged;

  static bool get isSupported => !kIsWeb && (Platform.isWindows || Platform.isLinux);
  static bool get isAvailable => _available;
  static bool get isHidden => _hidden;

  /// Инициализирует иконку трея и слушает события скрытия/восстановления окна.
  static Future<bool> init({required bool minimizeToTray, void Function(bool hidden)? onHiddenChanged}) async {
    _onHiddenChanged = onHiddenChanged;
    if (!isSupported) return false;
    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler(_handleCall);
    }
    try {
      final ok = await _channel.invokeMethod<bool>('init', {'minimizeToTray': minimizeToTray});
      _available = ok ?? false;
      await setUnreadCount(_unreadCount);
    } on MissingPluginException {
      _available = false;
    } on PlatformException {
      _available = false;
    }
    return _available;
  }

  static Future<void> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'onHiddenToTray':
        _setHidden(true);
        break;
      case 'onRestoredFromTray':
        _setHidden(false);
        break;
    }
  }

  static void _setHidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    hiddenNotifier.value = value;
    _onHiddenChanged?.call(value);
  }

  /// Включает или отключает сворачивание в трей по кнопке закрытия окна.
  static Future<void> setMinimizeToTray(bool value) async {
    if (!isSupported || !_initialized) return;
    try {
      await _channel.invokeMethod<void>('setMinimizeToTray', {'value': value});
    } catch (_) {}
  }

  /// Обновляет точку и счётчик. Список чатов может загрузиться раньше инициализации трея.
  static Future<void> setUnreadCount(int count) async {
    _unreadCount = count < 0 ? 0 : count;
    if (!isSupported || !_initialized) return;
    try {
      await _channel.invokeMethod<void>('setUnreadCount', {'count': _unreadCount});
    } catch (_) {}
  }

  /// Показывает и выводит на передний план главное окно приложения.
  static Future<void> showWindow() async {
    if (!isSupported || !_initialized) return;
    try {
      await _channel.invokeMethod<void>('showWindow');
      _setHidden(false);
    } catch (_) {}
  }

  /// Завершает приложение полностью (из трея или программно).
  static Future<void> quit() async {
    if (!isSupported || !_initialized) return;
    try {
      await _channel.invokeMethod<void>('quit');
    } catch (_) {}
  }
}
