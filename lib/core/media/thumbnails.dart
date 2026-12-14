import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Извлечённые параметры видеофайла для предпросмотра и разметки пузыря.
class ExtractedVideoMeta {
  const ExtractedVideoMeta({required this.width, required this.height, required this.durationMs, this.thumbFile});

  final int width;
  final int height;
  final int durationMs;
  final File? thumbFile;
}

/// Размеры изображения до начала загрузки.
class ImageDims {
  const ImageDims(this.width, this.height);

  final int width;
  final int height;
}

const _mediaMetaChannel = MethodChannel('burrow/media_meta');

/// Извлекает размеры, длительность и JPEG-обложку видео (до 640 px по длинной стороне).
Future<ExtractedVideoMeta?> extractVideoMeta(File file, {Directory? tmpDir}) async {
  try {
    if (Platform.isAndroid) {
      final raw = await _mediaMetaChannel.invokeMapMethod<String, dynamic>('videoMeta', {'path': file.path});
      if (raw == null) return null;
      final tpath = raw['thumbPath'] as String?;
      return ExtractedVideoMeta(
        width: (raw['width'] as num?)?.toInt() ?? 0,
        height: (raw['height'] as num?)?.toInt() ?? 0,
        durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
        thumbFile: tpath != null && tpath.isNotEmpty ? File(tpath) : null,
      );
    }
    if (!Platform.isLinux && !Platform.isWindows) return null;

    var width = 0;
    var height = 0;
    var durationMs = 0;

    try {
      final probe = await Process.run('ffprobe', [
        '-v',
        'quiet',
        '-print_format',
        'json',
        '-show_format',
        '-show_streams',
        file.path,
      ]).timeout(const Duration(seconds: 10));
      if (probe.exitCode == 0 && probe.stdout is String) {
        final j = jsonDecode(probe.stdout as String);
        if (j is Map<String, dynamic>) {
          final fmt = j['format'];
          if (fmt is Map<String, dynamic>) {
            final sec = double.tryParse(fmt['duration']?.toString() ?? '');
            if (sec != null && sec > 0) durationMs = (sec * 1000).round();
          }
          final streams = j['streams'];
          if (streams is List) {
            for (final s in streams) {
              if (s is Map<String, dynamic> && s['codec_type'] == 'video') {
                final w = (s['width'] as num?)?.toInt() ?? 0;
                final h = (s['height'] as num?)?.toInt() ?? 0;
                var rot = 0;
                final tags = s['tags'];
                if (tags is Map && tags['rotate'] != null) {
                  rot = int.tryParse(tags['rotate'].toString()) ?? 0;
                }
                final sideData = s['side_data_list'];
                if (rot == 0 && sideData is List) {
                  for (final sd in sideData) {
                    if (sd is Map && sd['rotation'] != null) {
                      rot = (sd['rotation'] as num?)?.toInt() ?? 0;
                      break;
                    }
                  }
                }
                final normRot = rot.abs() % 360;
                if (normRot == 90 || normRot == 270) {
                  width = h;
                  height = w;
                } else {
                  width = w;
                  height = h;
                }
                if (durationMs <= 0) {
                  final sdur = double.tryParse(s['duration']?.toString() ?? '');
                  if (sdur != null && sdur > 0) durationMs = (sdur * 1000).round();
                }
                break;
              }
            }
          }
        }
      }
    } catch (_) {}

    final dir = tmpDir ?? await _safeTmpDir();
    final out = File('${dir.path}/burrow-vthumb-${DateTime.now().microsecondsSinceEpoch}.jpg');
    var thumbReady = await _runFfmpegThumb(file.path, out.path, ss: '0.5');
    if (!thumbReady) {
      thumbReady = await _runFfmpegThumb(file.path, out.path, ss: '0');
    }
    if (!thumbReady && await out.exists()) {
      await out.delete().catchError((_) => out);
    }

    if (width <= 0 && height <= 0 && durationMs <= 0 && !thumbReady) return null;
    return ExtractedVideoMeta(width: width, height: height, durationMs: durationMs, thumbFile: thumbReady ? out : null);
  } catch (_) {
    return null;
  }
}

Future<bool> _runFfmpegThumb(String inputPath, String outPath, {required String ss}) async {
  try {
    final res = await Process.run('ffmpeg', [
      '-ss',
      ss,
      '-i',
      inputPath,
      '-frames:v',
      '1',
      '-vf',
      "scale='trunc(iw*sar/2)*2':'trunc(ih/2)*2',setsar=1,scale='min(640,iw)':-2",
      '-q:v',
      '4',
      '-y',
      outPath,
    ]).timeout(const Duration(seconds: 10));
    if (res.exitCode != 0) return false;
    final f = File(outPath);
    return await f.exists() && await f.length() > 0;
  } catch (_) {
    return false;
  }
}

Future<Directory> _safeTmpDir() async {
  try {
    return await getTemporaryDirectory();
  } catch (_) {
    return Directory.systemTemp;
  }
}

/// Читает ширину и высоту изображения по заголовку без полной декодировки пикселей.
Future<ImageDims?> extractImageDims(File file, {String? mime}) async {
  try {
    final lowerMime = (mime ?? '').toLowerCase();
    final lowerPath = file.path.toLowerCase();
    if (lowerMime.startsWith('image/svg') || lowerPath.endsWith('.svg')) {
      final len = await file.length();
      final take = len < 8192 ? len : 8192;
      final bytes = await file.openRead(0, take).expand((c) => c).toList();
      final text = utf8.decode(bytes, allowMalformed: true);
      final vb = RegExp(
        r'''viewBox\s*=\s*["']\s*[-\d.]+\s+[-\d.]+\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s*["']''',
        caseSensitive: false,
      ).firstMatch(text);
      if (vb != null) {
        final w = double.tryParse(vb.group(1)!)?.round() ?? 0;
        final h = double.tryParse(vb.group(2)!)?.round() ?? 0;
        if (w > 0 && h > 0) return ImageDims(w, h);
      }
      final wM = RegExp(r'''width\s*=\s*["'](\d+(?:\.\d+)?)''', caseSensitive: false).firstMatch(text);
      final hM = RegExp(r'''height\s*=\s*["'](\d+(?:\.\d+)?)''', caseSensitive: false).firstMatch(text);
      if (wM != null && hM != null) {
        final w = double.tryParse(wM.group(1)!)?.round() ?? 0;
        final h = double.tryParse(hM.group(1)!)?.round() ?? 0;
        if (w > 0 && h > 0) return ImageDims(w, h);
      }
      return null;
    }

    final bytes = await file.openRead(0, 65536).expand((c) => c).toList();
    final data = Uint8List.fromList(bytes);
    final dec = img.findDecoderForData(data);
    final info = dec?.startDecode(data);
    if (info != null && info.width > 0 && info.height > 0) {
      return ImageDims(info.width, info.height);
    }
    return null;
  } catch (_) {
    return null;
  }
}
