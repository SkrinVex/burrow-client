import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Параметры записи без Bluetooth SCO и системных голосовых DSP-фильтров Android.
RecordConfig voiceRecordConfig(AudioEncoder encoder, {required bool androidLegacy}) => RecordConfig(
  encoder: encoder,
  bitRate: 128000,
  sampleRate: 48000,
  numChannels: 1,
  autoGain: false,
  echoCancel: false,
  noiseSuppress: false,
  androidConfig: AndroidRecordConfig(
    useLegacy: androidLegacy,
    manageBluetooth: false,
    audioSource: AndroidAudioSource.mic,
  ),
);

/// Запускает нативный MediaRecorder на Android с откатом на AudioRecord при сбое.
Future<void> startVoiceRecorderWithFallback({
  required Future<void> Function(RecordConfig config, String path) start,
  required AudioEncoder encoder,
  required String Function() nextPath,
  required bool isAndroid,
  Future<void> Function(String path)? deleteFile,
  bool Function()? isAborted,
}) async {
  var path = nextPath();
  if (!isAndroid) {
    await start(voiceRecordConfig(encoder, androidLegacy: false), path);
    return;
  }
  try {
    await start(voiceRecordConfig(encoder, androidLegacy: true), path);
  } catch (_) {
    if (deleteFile != null) {
      try {
        await deleteFile(path);
      } catch (_) {}
    }
    if (isAborted?.call() ?? false) rethrow;
    path = nextPath();
    await start(voiceRecordConfig(encoder, androidLegacy: false), path);
  }
}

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
  VoiceRecorder({this.onLimit, AudioRecorder Function()? createRecorder, Future<Directory> Function()? tempDir})
    : _createRecorder = createRecorder ?? AudioRecorder.new,
      _tempDir = tempDir ?? getTemporaryDirectory;

  /// Запись упёрлась в лимит длины — её пора отправлять.
  final VoidCallback? onLimit;
  final AudioRecorder Function() _createRecorder;
  final Future<Directory> Function() _tempDir;

  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _amp;
  Timer? _tick;
  DateTime? _startedAt;
  String? _path;
  String _mime = 'audio/mp4';

  bool recording = false;

  /// Сколько уже пишем — считается от часов, а не от событий: таймер не дёргается.
  Duration get elapsed => recording && _startedAt != null ? DateTime.now().difference(_startedAt!) : Duration.zero;

  /// Текущая громкость 0..1 (последнее измерение) — для плавной живой волны.
  double level = 0;

  /// Самая длинная запись, секунд (из /media/limits сервера).
  int maxSeconds = 900;

  /// Громкость по ходу записи, 0..1 — для живых полосок и формы волны.
  final levels = <double>[];

  Future<void>? _pendingDispose;

  Future<void> _disposeRec(AudioRecorder? rec) async {
    if (rec == null) return;
    final prev = _pendingDispose;
    final future = () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      try {
        await rec.dispose();
      } catch (_) {}
    }();
    _pendingDispose = future;
    try {
      await future;
    } finally {
      if (identical(_pendingDispose, future)) _pendingDispose = null;
    }
  }

  /// Начать. Возвращает текст ошибки (нет доступа к микрофону и т.п.) или null.
  Future<String?> start() async {
    // Двойной тап по микрофону: второй запуск ждать не нужно — первый уже идёт.
    if (recording || _starting || _disposed) return null;
    _starting = true;
    _path = null;
    try {
      if (_pendingDispose != null) await _pendingDispose;
      if (_disposed) return null;
      return await _start();
    } finally {
      _starting = false;
      // Пока включали микрофон, ушли из чата — выключаем и стираем.
      if (_disposed) {
        final rec = _rec, p = _path;
        _rec = null;
        _path = null;
        unawaited(
          (rec?.cancel() ?? Future<void>.value()).then((_) {}, onError: (_) {}).whenComplete(() {
            if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
            unawaited(_disposeRec(rec));
          }),
        );
      }
    }
  }

  Future<String?> _start() async {
    final rec = _rec ??= _createRecorder();
    try {
      if (!await rec.hasPermission()) {
        _rec = null;
        await _disposeRec(rec);
        return 'Нет доступа к микрофону — разрешите его в настройках системы';
      }
      if (_disposed) {
        _rec = null;
        await _disposeRec(rec);
        return null;
      }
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
      final dir = await _tempDir();
      if (_disposed) {
        _rec = null;
        await _disposeRec(rec);
        return null;
      }
      var attempt = 0;
      await startVoiceRecorderWithFallback(
        start: (config, path) => rec.start(config, path: path),
        encoder: encoder,
        nextPath: () => _path = attempt++ == 0
            ? '${dir.path}/voice-${DateTime.now().microsecondsSinceEpoch}.$ext'
            : '${dir.path}/voice-${DateTime.now().microsecondsSinceEpoch}-$attempt.$ext',
        isAndroid: Platform.isAndroid,
        deleteFile: (path) => File(path).delete(),
        isAborted: () => _disposed || !identical(_rec, rec),
      );
    } catch (e) {
      debugPrint('record: $e');
      _rec = null;
      final p = _path;
      _path = null;
      if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
      await _disposeRec(rec);
      return Platform.isLinux
          ? 'Не удалось начать запись. Нужны ffmpeg и pulseaudio-utils — они ставятся вместе с пакетом .deb'
          : 'Не удалось начать запись';
    }
    if (_disposed) return null; // уберёт start()
    recording = true;
    levels.clear();
    level = 0;
    _startedAt = DateTime.now();
    // Экран не перерисовываем на каждое измерение: волну рисует свой тикер
    // каждый кадр, сглаживая значения, — так она идёт ровно.
    _amp = rec.onAmplitudeChanged(const Duration(milliseconds: 50)).listen((a) {
      // dBFS: −50 и тише — тишина, 0 — максимум.
      level = ((a.current + 50) / 50).clamp(0.0, 1.0);
      levels.add(level);
    });
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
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
    final rec = _rec;
    _rec = null;
    String? path;
    try {
      path = await rec?.stop();
    } catch (e) {
      debugPrint('record stop: $e');
    } finally {
      // Полный сброс освобождает Bluetooth SCO / коммуникационный канал на Android сразу после записи.
      await _disposeRec(rec);
    }
    path ??= _path;
    _path = null;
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
    final rec = _rec;
    _rec = null;
    final p = _path;
    _path = null;
    try {
      await rec?.cancel();
    } catch (_) {
    } finally {
      await _disposeRec(rec);
    }
    if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
  }

  void _reset({bool notify = true}) {
    recording = false;
    _amp?.cancel();
    _amp = null;
    _tick?.cancel();
    _tick = null;
    if (notify) notifyListeners();
  }

  bool _starting = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    final rec = _rec;
    if (recording) {
      _reset(notify: false);
      _rec = null;
      final p = _path;
      _path = null;
      unawaited(
        (rec?.cancel() ?? Future<void>.value()).then((_) {}, onError: (_) {}).whenComplete(() {
          if (p != null) unawaited(File(p).delete().then((_) {}, onError: (_) {}));
          unawaited(_disposeRec(rec));
        }),
      );
    } else if (!_starting) {
      _rec = null;
      unawaited(_disposeRec(rec));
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
