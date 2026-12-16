import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Как получать пуши на Android.
enum PushMode {
  /// Через Google, если есть; иначе через UnifiedPush.
  auto,
  fcm,
  unifiedPush,
  off,
}

/// Выбор хранится в файле рядом с темой: его читает и фоновый код, где нет Riverpod.
class PushPrefs {
  PushPrefs._();

  static Future<File> _file(String name) async => File('${(await getApplicationSupportDirectory()).path}/$name');

  static Future<PushMode> mode() async {
    try {
      final f = await _file('push_mode');
      if (!await f.exists()) return PushMode.auto;
      final name = (await f.readAsString()).trim();
      return PushMode.values.firstWhere((m) => m.name == name, orElse: () => PushMode.auto);
    } catch (_) {
      return PushMode.auto;
    }
  }

  static Future<void> setMode(PushMode m) async {
    try {
      await (await _file('push_mode')).writeAsString(m.name);
    } catch (_) {}
  }

  /// Спрашивали ли уже, через что получать пуши.
  static Future<bool> asked() async {
    try {
      return await (await _file('push_asked')).exists();
    } catch (_) {
      return true;
    }
  }

  static Future<void> setAsked() async {
    try {
      await (await _file('push_asked')).writeAsString('1');
    } catch (_) {}
  }

  /// Показывать текст сообщения в уведомлениях (иначе — «Новое сообщение»).
  static Future<bool> preview() => _enabled('notify_no_preview');

  static Future<void> setPreview(bool on) => _setEnabled('notify_no_preview', on);

  static Future<bool> chatSound() => _enabled('no_chat_sound');

  static Future<void> setChatSound(bool on) => _setEnabled('no_chat_sound', on);

  static Future<bool> _enabled(String flag) async {
    try {
      return !await (await _file(flag)).exists();
    } catch (_) {
      return true;
    }
  }

  static Future<void> _setEnabled(String flag, bool on) async {
    try {
      final f = await _file(flag);
      if (!on) {
        await f.writeAsString('1');
      } else if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// Сворачивать окно в системный трей при закрытии (по умолчанию включено на ПК).
  static Future<bool> minimizeToTray() => _enabled('no_minimize_to_tray');

  static Future<void> setMinimizeToTray(bool on) => _setEnabled('no_minimize_to_tray', on);
}
