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
  static Future<bool> preview() async {
    try {
      return !await (await _file('notify_no_preview')).exists();
    } catch (_) {
      return true;
    }
  }

  static Future<void> setPreview(bool on) async {
    try {
      final f = await _file('notify_no_preview');
      on ? (await f.exists() ? await f.delete() : null) : await f.writeAsString('1');
    } catch (_) {}
  }

  /// Сворачивать окно в системный трей при закрытии (по умолчанию включено на ПК).
  static Future<bool> minimizeToTray() async {
    try {
      return !await (await _file('no_minimize_to_tray')).exists();
    } catch (_) {
      return true;
    }
  }

  static Future<void> setMinimizeToTray(bool on) async {
    try {
      final f = await _file('no_minimize_to_tray');
      on ? (await f.exists() ? await f.delete() : null) : await f.writeAsString('1');
    } catch (_) {}
  }
}
