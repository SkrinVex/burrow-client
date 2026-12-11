import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Готовая запись: файл, длительность и форма волны (до 64 уровней 0–255).
class VoiceRecording {
  const VoiceRecording({required this.file, required this.mime, required this.durationMs, required this.waveform});

  final File file;
  final String mime;
  final int durationMs;
  final List<int> waveform;

  String get name =>
      'voice-${DateTime.now().millisecondsSinceEpoch}.${mime == 'audio/mp4'
          ? 'm4a'
          : mime == 'audio/ogg'
          ? 'ogg'
          : 'wav'}';
}

/// Запись голосового: микрофон, таймер, живая громкость, автостоп на лимите сервера.
class VoiceRecorder extends ChangeNotifier {
  VoiceRecorder({this.onLimit});

  /// Запись упёрлась в лимит длины — её пора отправлять.
  final VoidCallback? onLimit;

  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _amp;
  Timer? _tick;
  DateTime? _startedAt;
  String? _path;
  String _mime = 'audio/mp4';

  bool recording = false;
  Duration elapsed = Duration.zero;

  /// Самая длинная запись, секунд (из /media/limits сервера).
  int maxSeconds = 900;

  /// Громкость по ходу записи, 0..1 — для живых полосок и формы волны.
  final levels = <double>[];

  /// Начать. Возвращает текст ошибки (нет доступа к микрофону и т.п.) или null.
  Future<String?> start() async {
    // Двойной тап по микрофону: второй запуск ждать не нужно — первый уже идёт.
    if (recording || _starting || _disposed) return null;
    _starting = true;
    _path = null;
    try {
      return await _start();
    } finally {
      _starting = false;
      // Пока включали микрофон, ушли из чата — выключаем и стираем.
      if (_disposed) {
        final rec = _rec, p = _path;
        unawaited(
          (rec?.cancel() ?? Future<void>.value()).then((_) {}, onError: (_) {}).whenComplete(() {
            if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
            unawaited(rec?.dispose().then((_) {}, onError: (_) {}));
          }),
        );
      }
    }
  }

  Future<String?> _start() async {
    final rec = _rec ??= AudioRecorder();
    try {
      if (!await rec.hasPermission()) return 'Нет доступа к микрофону — разрешите его в настройках системы';
      // AAC (m4a) играют все платформы; Opus и WAV — запасные.
      var encoder = AudioEncoder.aacLc;
      _mime = 'audio/mp4';
      var ext = 'm4a';
      if (!await rec.isEncoderSupported(encoder)) {
        if (await rec.isEncoderSupported(AudioEncoder.opus)) {
          encoder = AudioEncoder.opus;
          _mime = 'audio/ogg';
          ext = 'ogg';
        } else {
          encoder = AudioEncoder.wav;
          _mime = 'audio/wav';
          ext = 'wav';
        }
      }
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}/voice-${DateTime.now().microsecondsSinceEpoch}.$ext';
      await rec.start(
        RecordConfig(
          encoder: encoder,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
          autoGain: true,
          noiseSuppress: true,
        ),
        path: _path!,
      );
    } catch (e) {
      debugPrint('record: $e');
      return Platform.isLinux
          ? 'Не удалось начать запись. Нужны ffmpeg и pulseaudio-utils — они ставятся вместе с пакетом .deb'
          : 'Не удалось начать запись';
    }
    if (_disposed) return null; // уберёт start()
    recording = true;
    levels.clear();
    elapsed = Duration.zero;
    _startedAt = DateTime.now();
    _amp = rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
      // dBFS: −50 и тише — тишина, 0 — максимум.
      levels.add(((a.current + 50) / 50).clamp(0.0, 1.0));
      notifyListeners();
    });
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      elapsed = DateTime.now().difference(_startedAt!);
      notifyListeners();
      if (elapsed.inSeconds >= maxSeconds) onLimit?.call();
    });
    notifyListeners();
    return null;
  }

  /// Остановить и отдать запись. null — слишком короткая или сбой.
  Future<VoiceRecording?> finish() async {
    if (!recording) return null;
    final duration = DateTime.now().difference(_startedAt!);
    _reset();
    String? path;
    try {
      path = await _rec?.stop();
    } catch (e) {
      debugPrint('record stop: $e');
    }
    path ??= _path;
    if (path == null) return null;
    final f = File(path);
    // Случайное касание: меньше полсекунды не отправляем.
    if (duration.inMilliseconds < 500 || !await f.exists() || await f.length() == 0) {
      unawaited(f.delete().then((_) {}, onError: (_) {}));
      return null;
    }
    return VoiceRecording(
      file: f,
      mime: _mime,
      durationMs: math.min(duration.inMilliseconds, maxSeconds * 1000),
      waveform: compressWave(levels),
    );
  }

  /// Отменить: запись удаляется.
  Future<void> cancel() async {
    if (!recording) return;
    _reset();
    try {
      await _rec?.cancel();
    } catch (_) {}
    final p = _path;
    if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
  }

  void _reset() {
    recording = false;
    _amp?.cancel();
    _amp = null;
    _tick?.cancel();
    _tick = null;
    notifyListeners();
  }

  bool _starting = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    final rec = _rec;
    if (recording) {
      _reset();
      final p = _path;
      unawaited(
        (rec?.cancel() ?? Future<void>.value()).then((_) {}, onError: (_) {}).whenComplete(() {
          if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
          unawaited(rec?.dispose().then((_) {}, onError: (_) {}));
        }),
      );
    } else if (!_starting) {
      unawaited(rec?.dispose().then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }
}

/// Сжать уровни громкости до [buckets] столбиков 0–255 (по максимуму в каждом).
List<int> compressWave(List<double> levels, {int buckets = 64}) {
  if (levels.isEmpty) return const [];
  final n = math.min(buckets, levels.length);
  return [
    for (var i = 0; i < n; i++)
      (levels
                  .sublist(i * levels.length ~/ n, math.max(i * levels.length ~/ n + 1, (i + 1) * levels.length ~/ n))
                  .reduce(math.max) *
              255)
          .round(),
  ];
}
