import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';

/// Файл, готовый к загрузке.
class PreparedFile {
  PreparedFile(this.file, this.name, this.mime, {this.temporary = false});

  final File file;
  final String name;
  final String mime;

  /// Создан нами (пережатое фото) — удалить после загрузки.
  final bool temporary;
}

/// Тип по содержимому и расширению.
Future<String> detectMime(File f) async {
  final head = <int>[];
  await for (final chunk in f.openRead(0, 64)) {
    head.addAll(chunk);
  }
  return lookupMimeType(f.path, headerBytes: head) ?? 'application/octet-stream';
}

const _maxSide = 2560;

/// Фото пережимается в JPEG: в исходнике бывают геометка, модель телефона и
/// время съёмки (EXIF) — на сервер они уходить не должны. Заодно уменьшается до
/// 2560 px по длинной стороне. GIF и всё, что не удалось разобрать, уходит как есть.
/// [asFile] — «отправить файлом»: без изменений, как в Telegram.
Future<PreparedFile> prepareForUpload(File f, {bool asFile = false, Directory? tmpDir}) async {
  final name = f.uri.pathSegments.isEmpty ? 'file' : f.uri.pathSegments.last;
  final mime = await detectMime(f);
  const recode = {'image/jpeg', 'image/png', 'image/webp', 'image/bmp', 'image/tiff'};
  if (asFile || !recode.contains(mime) || await f.length() > 50 << 20) return PreparedFile(f, name, mime);

  final out = await Isolate.run(() => _recode(f.path));
  if (out == null) return PreparedFile(f, name, mime);
  final dir = tmpDir ?? Directory.systemTemp;
  final tmp = File('${dir.path}/burrow-${DateTime.now().microsecondsSinceEpoch}.jpg');
  await tmp.writeAsBytes(out, flush: true);
  final base = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  return PreparedFile(tmp, '$base.jpg', 'image/jpeg', temporary: true);
}

List<int>? _recode(String path) {
  final src = img.decodeImage(File(path).readAsBytesSync());
  if (src == null) return null;
  // Повернуть по EXIF до того, как он будет выброшен, — иначе фото ляжет набок.
  var im = img.bakeOrientation(src);
  im.exif = img.ExifData();
  final long = im.width > im.height ? im.width : im.height;
  if (long > _maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: _maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(im, height: _maxSide, interpolation: img.Interpolation.average);
  }
  if (im.hasAlpha) {
    // JPEG без прозрачности: подкладываем белый фон.
    final bg = img.Image(width: im.width, height: im.height)..clear(img.ColorRgb8(255, 255, 255));
    im = img.compositeImage(bg, im);
  }
  return img.encodeJpg(im, quality: 88);
}

/// Картинка для превью ссылки: до [maxSide] px по длинной стороне, JPEG, без EXIF.
/// Разбор идёт в отдельном изоляте — большая картинка не подвесит интерфейс.
/// null — не картинка или не разобралась.
Future<Uint8List?> shrinkImage(Uint8List bytes, {int maxSide = 800}) =>
    Isolate.run(() => _shrink(bytes, maxSide)).catchError((Object _) => null);

Uint8List? _shrink(Uint8List bytes, int maxSide) {
  final src = img.decodeImage(bytes);
  if (src == null || src.width < 2 || src.height < 2) return null;
  var im = img.bakeOrientation(src);
  im.exif = img.ExifData();
  if (im.width > maxSide || im.height > maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(im, height: maxSide, interpolation: img.Interpolation.average);
  }
  if (im.hasAlpha) {
    final bg = img.Image(width: im.width, height: im.height)..clear(img.ColorRgb8(255, 255, 255));
    im = img.compositeImage(bg, im);
  }
  return img.encodeJpg(im, quality: 85);
}
