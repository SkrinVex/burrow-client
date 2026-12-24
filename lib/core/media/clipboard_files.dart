import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Допустимые MIME-типы при вставке изображений и анимаций с клавиатуры (Android IME).
const kClipboardInsertMimeTypes = <String>[
  'image/png',
  'image/jpeg',
  'image/jpg',
  'image/webp',
  'image/gif',
  'image/bmp',
  'image/tiff',
  'image/heic',
  'image/heif',
  'image/avif',
  'image/*',
];

/// Файл или изображение, полученные из буфера обмена или клавиатуры.
class PastedFile {
  const PastedFile({this.path, this.bytes, required this.name, this.mime, this.temporary = false});

  final String? path;
  final Uint8List? bytes;
  final String name;
  final String? mime;
  final bool temporary;
}

/// Результат чтения медиа и файлов из системного буфера обмена.
class ClipboardReadResult {
  const ClipboardReadResult({this.files = const [], this.skippedDirs = 0});

  final List<PastedFile> files;
  final int skippedDirs;

  bool get isEmpty => files.isEmpty;
}

const _mimeExt = <String, String>{
  'image/png': '.png',
  'image/jpeg': '.jpg',
  'image/jpg': '.jpg',
  'image/webp': '.webp',
  'image/gif': '.gif',
  'image/bmp': '.bmp',
  'image/x-ms-bmp': '.bmp',
  'image/tiff': '.tiff',
  'image/heic': '.heic',
  'image/heif': '.heif',
  'image/avif': '.avif',
};

const _knownExts = <String>{'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'tiff', 'tif', 'heic', 'heif', 'avif'};

/// Имя для вставленной картинки: из URI при наличии расширения, иначе `image_ГГГГММДД_ЧЧММСС.<ext>`.
String clipboardImageName(String? mime, {String? uri, DateTime? now}) {
  if (uri != null && uri.isNotEmpty) {
    final parsed = Uri.tryParse(uri);
    final raw = parsed != null && parsed.pathSegments.isNotEmpty ? parsed.pathSegments.last : uri.split('/').last;
    final clean = raw.replaceAll(RegExp(r'[\x00-\x1F\\/:*?"<>|]'), '_').trim();
    final dot = clean.lastIndexOf('.');
    if (dot > 0 && dot < clean.length - 1) {
      final ext = clean.substring(dot + 1).toLowerCase();
      if (_knownExts.contains(ext) && clean.length <= 120) return clean;
    }
  }
  final t = now ?? DateTime.now();
  final norm = mime?.split(';').first.trim().toLowerCase();
  final ext = _mimeExt[norm] ?? '.png';
  String two(int v) => v.toString().padLeft(2, '0');
  return 'image_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}$ext';
}

String _baseName(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  final name = i >= 0 ? path.substring(i + 1) : path;
  return name.isEmpty ? 'file' : name;
}

/// Чтение изображений и файлов из системного буфера обмена (Linux, Windows, Android).
abstract final class ClipboardFiles {
  static const _ch = MethodChannel('burrow/clipboard');

  /// На Android отдаём оригинал через content URI. На ПК передаём пиксели
  /// для вставки в редакторы и другие приложения без доступа к файлу.
  static Future<bool> writeImage(File file, String mime) async {
    if (Platform.isAndroid) {
      return await _ch.invokeMethod<bool>('writeImage', {'path': file.path, 'mime': mime}) ?? false;
    }
    if (await file.length() > 100 * 1024 * 1024) return false;
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width * descriptor.height > 25 * 1024 * 1024 ||
          descriptor.width > 16384 ||
          descriptor.height > 16384) {
        return false;
      }
      codec = await descriptor.instantiateCodec();
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (data == null) return false;
      return await _ch.invokeMethod<bool>('writeImage', [
            image.width,
            image.height,
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ]) ??
          false;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  @visibleForTesting
  static Future<bool> Function()? testHasMedia;

  @visibleForTesting
  static Future<ClipboardReadResult?> Function()? testRead;

  @visibleForTesting
  static Future<PastedFile?> Function(String uri, {String? mime})? testReadUri;

  /// Быстрая проверка, есть ли в буфере файлы или картинки (без чтения содержимого).
  static Future<bool> hasMedia() async {
    final hook = testHasMedia;
    if (hook != null) return hook();
    try {
      return await _ch.invokeMethod<bool>('hasMedia') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Прочитать файлы или изображение из буфера. null — в буфере нет поддерживаемых медиа/файлов.
  static Future<ClipboardReadResult?> read() async {
    final hook = testRead;
    if (hook != null) return hook();
    try {
      final res = await _ch.invokeMethod<Object?>('read');
      if (res is! Map) return null;
      final kind = res['kind'] as String?;
      if (kind == 'files') {
        final rawItems = res['items'];
        final skipped = (res['skippedDirs'] as num?)?.toInt() ?? 0;
        final files = <PastedFile>[];
        if (rawItems is List) {
          for (final e in rawItems) {
            if (e is! Map) continue;
            final path = e['path'] as String?;
            if (path == null || path.isEmpty) continue;
            final rawName = e['name'] as String?;
            final name = rawName != null && rawName.isNotEmpty ? rawName : _baseName(path);
            files.add(
              PastedFile(
                path: path,
                name: name,
                mime: e['mime'] as String?,
                temporary: e['temporary'] as bool? ?? false,
              ),
            );
          }
        }
        if (files.isEmpty && skipped == 0) return null;
        return ClipboardReadResult(files: files, skippedDirs: skipped);
      }
      if (kind == 'image') {
        final bytes = res['bytes'];
        if (bytes is! Uint8List || bytes.isEmpty) return null;
        final mime = (res['mime'] as String?) ?? 'image/png';
        final rawName = res['name'] as String?;
        final name = rawName != null && rawName.isNotEmpty ? rawName : clipboardImageName(mime);
        return ClipboardReadResult(
          files: [PastedFile(bytes: bytes, name: name, mime: mime, temporary: true)],
        );
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Скопировать content:// URI во временный файл (запасной путь для клавиатуры Android).
  static Future<PastedFile?> readUri(String uri, {String? mime}) async {
    final hook = testReadUri;
    if (hook != null) return hook(uri, mime: mime);
    if (uri.isEmpty) return null;
    if (uri.startsWith('file://')) {
      final parsed = Uri.tryParse(uri);
      if (parsed != null) {
        final p = parsed.toFilePath();
        if (File(p).existsSync()) {
          return PastedFile(path: p, name: _baseName(p), mime: mime, temporary: false);
        }
      }
    }
    try {
      final res = await _ch.invokeMethod<Object?>('readUri', {'uri': uri, 'mime': mime});
      if (res is! Map) return null;
      final path = res['path'] as String?;
      if (path == null || path.isEmpty) return null;
      final rawName = res['name'] as String?;
      return PastedFile(
        path: path,
        name: rawName != null && rawName.isNotEmpty ? rawName : clipboardImageName(mime, uri: uri),
        mime: res['mime'] as String? ?? mime,
        temporary: res['temporary'] as bool? ?? true,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
