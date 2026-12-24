import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Данные, переданные в Burrow через «Поделиться» в Android или «Отправить» на ПК.
class IncomingSharePayload {
  const IncomingSharePayload({this.paths = const [], this.text = '', this.subject = ''});

  factory IncomingSharePayload.fromArgs(Object? raw) {
    if (raw is! Map) return const IncomingSharePayload();
    final rawPaths = raw['paths'];
    final paths = <String>[
      if (rawPaths is List)
        for (final p in rawPaths)
          if (p is String && p.trim().isNotEmpty) p.trim(),
    ];
    final text = raw['text'] is String ? (raw['text'] as String).trim() : '';
    final subject = raw['subject'] is String ? (raw['subject'] as String).trim() : '';
    return IncomingSharePayload(paths: paths, text: text, subject: subject);
  }

  final List<String> paths;
  final String text;
  final String subject;

  bool get isEmpty => paths.isEmpty && text.isEmpty;

  /// Проверяет, что переданные пути реально существуют как обычные файлы.
  Future<List<File>> existingFiles() async {
    final out = <File>[];
    for (final p in paths) {
      try {
        if (await FileSystemEntity.type(p) == FileSystemEntityType.file) {
          out.add(File(p));
        }
      } catch (_) {}
    }
    return out;
  }

  /// Превращает несуществующие аргументы CLI в текст, если они не файлы.
  Future<({List<File> files, String text})> resolve() async {
    final files = await existingFiles();
    if (text.isNotEmpty) return (files: files, text: text);
    final filePaths = {for (final f in files) f.path};
    final extraText = [
      for (final p in paths)
        if (!filePaths.contains(p) && !p.startsWith('-')) p,
    ].join('\n').trim();
    return (files: files, text: extraText);
  }
}

/// Приём входящих файлов и текста от системы (`burrow/share`).
class IncomingShareService {
  IncomingShareService._();

  static const _ch = MethodChannel('burrow/share');
  static bool _listening = false;
  static void Function(IncomingSharePayload payload)? _handler;

  static void listen(void Function(IncomingSharePayload payload) onShare) {
    _handler = onShare;
    if (!_listening) {
      _listening = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'shareAvailable') {
          unawaited(checkPending());
        } else if (call.method == 'onShare') {
          final p = IncomingSharePayload.fromArgs(call.arguments);
          if (!p.isEmpty) _handler?.call(p);
        }
      });
    }
    unawaited(checkPending());
  }

  static bool _checking = false;
  static bool _again = false;

  static Future<void> checkPending() async {
    if (_handler == null) return;
    if (_checking) {
      _again = true;
      return;
    }
    _checking = true;
    try {
      do {
        _again = false;
        final raw = await _ch.invokeMethod<Object?>('takeInitial');
        final p = IncomingSharePayload.fromArgs(raw);
        if (!p.isEmpty) {
          _handler?.call(p);
          _again = Platform.isAndroid || _again;
        }
      } while (_again && _handler != null);
    } on MissingPluginException {
      // При пересоздании Activity канал ещё может быть отключён.
    } catch (e) {
      debugPrint('incoming share: $e');
    } finally {
      _checking = false;
    }
  }

  static void stop() {
    _handler = null;
  }
}
