import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Что сейчас играет: голосовое сообщение конкретного аккаунта и чата.
class VoiceTrack {
  const VoiceTrack({
    required this.accountId,
    required this.chatId,
    required this.messageKey,
    required this.mediaId,
    required this.createdAt,
    required this.durationMs,
    this.messageId,
    this.mine = false,
    this.autoAdvance = true,
    this.title = '',
    this.subtitle = '',
  });

  final String accountId;
  final String chatId;

  /// client_msg_id: есть у сообщения и до отправки, и после.
  final String messageKey;
  final String? messageId;
  final bool mine;
  final bool autoAdvance;
  final String mediaId;
  final int createdAt;
  final int durationMs;

  /// Кто записал и в каком чате — для плашки и уведомления.
  final String title;
  final String subtitle;

  bool same(VoiceTrack? o) => o != null && o.accountId == accountId && o.messageKey == messageKey;
}

/// Движок воспроизведения голосовых под конкретную платформу.
abstract class VoiceBackend {
  void Function(Duration)? onPosition;
  void Function(Duration)? onDuration;
  void Function(bool playing)? onPlaying;
  void Function()? onComplete;
  void Function(String message)? onError;

  bool get ready;

  Future<bool> play(File file, {required Duration from, required double speed});
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> stop();
}

/// Android / Linux / Windows: воспроизведение через нативный канал `burrow/voice` с сохранением высоты тона.
class _NativeVoiceBackend implements VoiceBackend {
  _NativeVoiceBackend() {
    _ch.setMethodCallHandler(_onCall);
  }

  static const _ch = MethodChannel('burrow/voice');

  @override
  void Function(Duration)? onPosition;

  @override
  void Function(Duration)? onDuration;

  @override
  void Function(bool playing)? onPlaying;

  @override
  void Function()? onComplete;

  @override
  void Function(String message)? onError;

  bool _ready = false;

  @override
  bool get ready => _ready;

  Future<void> _onCall(MethodCall call) async {
    final arg = call.arguments;
    switch (call.method) {
      case 'position' when arg is num:
        onPosition?.call(Duration(milliseconds: arg.round()));
      case 'duration' when arg is num:
        onDuration?.call(Duration(milliseconds: arg.round()));
      case 'state' when arg is bool:
        onPlaying?.call(arg);
      case 'complete':
        _ready = false;
        onComplete?.call();
      case 'error':
        _ready = false;
        onError?.call(arg?.toString() ?? 'playback error');
    }
  }

  @override
  Future<bool> play(File file, {required Duration from, required double speed}) async {
    final ok =
        await _ch.invokeMethod<bool>('play', <String, Object>{
          'path': file.path,
          'positionMs': from.inMilliseconds,
          'speed': speed,
        }) ??
        true;
    _ready = true;
    return ok;
  }

  @override
  Future<void> pause() => _ch.invokeMethod<void>('pause');

  @override
  Future<void> resume() => _ch.invokeMethod<void>('resume');

  @override
  Future<void> seek(Duration position) =>
      _ch.invokeMethod<void>('seek', <String, Object>{'positionMs': position.inMilliseconds});

  @override
  Future<void> setSpeed(double speed) => _ch.invokeMethod<void>('setSpeed', <String, Object>{'speed': speed});

  @override
  Future<void> stop() async {
    _ready = false;
    await _ch.invokeMethod<void>('stop');
  }
}

/// Откатывается на _AudioplayersBackend, если нативный декодер вернул unsupported/MissingPluginException.
class _FallbackVoiceBackend implements VoiceBackend {
  _FallbackVoiceBackend(this._primary, this._fallback) {
    _wire(_primary);
  }

  final VoiceBackend _primary;
  final VoiceBackend _fallback;
  late VoiceBackend _active = _primary;

  void _wire(VoiceBackend b) {
    b.onPosition = (d) {
      if (identical(_active, b)) onPosition?.call(d);
    };
    b.onDuration = (d) {
      if (identical(_active, b)) onDuration?.call(d);
    };
    b.onPlaying = (v) {
      if (identical(_active, b)) onPlaying?.call(v);
    };
    b.onComplete = () {
      if (identical(_active, b)) onComplete?.call();
    };
    b.onError = (m) {
      if (identical(_active, b)) onError?.call(m);
    };
  }

  @override
  void Function(Duration)? onPosition;

  @override
  void Function(Duration)? onDuration;

  @override
  void Function(bool playing)? onPlaying;

  @override
  void Function()? onComplete;

  @override
  void Function(String message)? onError;

  @override
  bool get ready => _active.ready;

  @override
  Future<bool> play(File file, {required Duration from, required double speed}) async {
    try {
      await _fallback.stop().catchError((_) {});
      _active = _primary;
      _wire(_primary);
      return await _primary.play(file, from: from, speed: speed);
    } on MissingPluginException {
      _active = _fallback;
      _wire(_fallback);
      return _fallback.play(file, from: from, speed: speed);
    } on PlatformException catch (e) {
      if (e.code != 'unsupported') rethrow;
      _active = _fallback;
      _wire(_fallback);
      return _fallback.play(file, from: from, speed: speed);
    }
  }

  @override
  Future<void> pause() => _active.pause();

  @override
  Future<void> resume() => _active.resume();

  @override
  Future<void> seek(Duration position) => _active.seek(position);

  @override
  Future<void> setSpeed(double speed) => _active.setSpeed(speed);

  @override
  Future<void> stop() => _active.stop();
}

/// Десктоп и iOS: audioplayers без принудительного time-stretch на 1×.
class _AudioplayersBackend implements VoiceBackend {
  @override
  void Function(Duration)? onPosition;

  @override
  void Function(Duration)? onDuration;

  @override
  void Function(bool playing)? onPlaying;

  @override
  void Function()? onComplete;

  @override
  void Function(String message)? onError;

  ap.AudioPlayer? _p;
  Future<ap.AudioPlayer>? _creating;
  final _subs = <StreamSubscription<Object?>>[];
  bool _ready = false;
  bool _rateModified = false;
  bool _preparing = false;
  int _op = 0;

  @override
  bool get ready => _ready;

  Future<ap.AudioPlayer> _player() {
    final existing = _p;
    if (existing != null) return Future.value(existing);
    return _creating ??= () async {
      final p = ap.AudioPlayer();
      await p.setAudioContext(
        ap.AudioContext(
          android: const ap.AudioContextAndroid(
            contentType: ap.AndroidContentType.music,
            usageType: ap.AndroidUsageType.media,
            audioFocus: ap.AndroidAudioFocus.gain,
          ),
          iOS: ap.AudioContextIOS(category: ap.AVAudioSessionCategory.playback),
        ),
      );
      _subs.addAll([
        p.onPositionChanged.listen((d) {
          if (!_preparing) onPosition?.call(d);
        }),
        p.onDurationChanged.listen((d) {
          onDuration?.call(d);
        }),
        p.onPlayerStateChanged.listen((s) {
          if (_preparing || s == ap.PlayerState.completed) return;
          onPlaying?.call(s == ap.PlayerState.playing);
        }),
        p.onPlayerComplete.listen((_) {
          if (_preparing) return;
          _ready = false;
          onComplete?.call();
        }),
      ]);
      _p = p;
      return p;
    }();
  }

  @override
  Future<bool> play(File file, {required Duration from, required double speed}) async {
    final op = ++_op;
    final p = await _player();
    if (op != _op) return false;
    _preparing = true;
    try {
      await p.stop();
      if (op != _op) return false;
      await p.setSource(ap.DeviceFileSource(file.path));
      if (op != _op) return false;
      if (speed != 1.0 || _rateModified) {
        if (from > Duration.zero && Platform.isLinux) {
          await p.setPlaybackRate(speed);
          _rateModified = speed != 1.0;
          await p.onSeekComplete.first.timeout(const Duration(milliseconds: 500), onTimeout: () {});
        } else {
          await p.setPlaybackRate(speed);
          _rateModified = speed != 1.0;
        }
      }
      if (op != _op) return false;
      if (from > Duration.zero) await p.seek(from);
    } finally {
      _preparing = false;
    }
    if (op != _op) {
      await p.stop();
      return false;
    }
    await p.resume();
    if (op != _op) {
      await p.stop();
      return false;
    }
    _ready = true;
    return true;
  }

  @override
  Future<void> pause() async {
    _op++;
    await _p?.pause();
  }

  @override
  Future<void> resume() async {
    await _p?.resume();
  }

  @override
  Future<void> seek(Duration position) async {
    await _p?.seek(position);
  }

  @override
  Future<void> setSpeed(double speed) async {
    final p = _p;
    if (p == null) return;
    await p.setPlaybackRate(speed);
    _rateModified = speed != 1.0;
  }

  @override
  Future<void> stop() async {
    _op++;
    _ready = false;
    await _p?.stop();
  }
}

/// Плеер голосовых: один на приложение, как в Telegram. Пока играет — плашка
/// сверху и (на Android) уведомление с паузой; после конца сам включает следующее
/// голосовое этого чата.
class VoicePlayer extends ChangeNotifier {
  VoicePlayer._();

  static final instance = VoicePlayer._();

  /// Где взять файл голосового (скачать в кеш аккаунта). Задаёт приложение.
  Future<File?> Function(VoiceTrack t)? resolveFile;

  /// Следующее голосовое после [t] (null — очередь кончилась). Задаёт приложение.
  Future<VoiceTrack?> Function(VoiceTrack t)? nextTrack;

  /// Чужое голосовое начали слушать: отметить на сервере и обновить точку.
  void Function(VoiceTrack t)? onHeard;

  /// Вызывается перед началом воспроизведения (чтобы поставить кружок на паузу).
  void Function()? onBeforePlay;

  VoiceBackend? _backend;
  _Handler? _handler;

  VoiceTrack? current;
  bool playing = false;
  bool loading = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  double speed = 1;
  String? error;

  /// Голосовые, которые уже слушали: у остальных — точка «не прослушано».
  /// Хранится в файле, последние 3000.
  final heard = <String>{};

  @visibleForTesting
  void setBackendForTest(VoiceBackend? backend) {
    _detachBackend();
    _backend = backend;
    if (backend != null) _attachBackend(backend);
  }

  @visibleForTesting
  void resetForTest() {
    _gen++;
    _detachBackend();
    _backend = null;
    resolveFile = null;
    nextTrack = null;
    onHeard = null;
    current = null;
    playing = false;
    loading = false;
    position = Duration.zero;
    duration = Duration.zero;
    speed = 1;
    error = null;
    heard.clear();
  }

  void _attachBackend(VoiceBackend b) {
    b.onPosition = (d) {
      if (loading) return;
      position = d;
      notifyListeners();
    };
    b.onDuration = (d) {
      if (d <= Duration.zero) return;
      duration = d;
      _publish();
      notifyListeners();
    };
    b.onPlaying = (v) {
      if (loading) return;
      playing = v;
      _publish();
      notifyListeners();
    };
    b.onComplete = () {
      if (!loading) unawaited(_complete());
    };
    b.onError = (msg) {
      debugPrint('voice backend: $msg');
      if (current == null) return;
      loading = false;
      playing = false;
      error = 'Не удалось воспроизвести';
      _publish();
      notifyListeners();
    };
  }

  void _detachBackend() {
    final b = _backend;
    if (b == null) return;
    b.onPosition = null;
    b.onDuration = null;
    b.onPlaying = null;
    b.onComplete = null;
    b.onError = null;
  }

  VoiceBackend _ensureBackend() {
    final existing = _backend;
    if (existing != null) return existing;
    final b = Platform.isAndroid
        ? _NativeVoiceBackend()
        : (Platform.isLinux || Platform.isWindows)
        ? _FallbackVoiceBackend(_NativeVoiceBackend(), _AudioplayersBackend())
        : _AudioplayersBackend();
    _attachBackend(b);
    _backend = b;
    return b;
  }

  Future<File> _heardFile() async => File('${(await getApplicationSupportDirectory()).path}/voice-heard.json');

  Future<void>? _heardLoaded;

  Future<void> _loadHeard() async {
    try {
      final f = await _heardFile();
      if (await f.exists()) heard.addAll((jsonDecode(await f.readAsString()) as List).cast<String>());
      notifyListeners();
    } catch (e) {
      debugPrint('voice heard: $e');
    }
  }

  void _markHeard(String key) {
    if (!heard.add(key)) return;
    unawaited(() async {
      try {
        // Сначала дочитать сохранённое — иначе ранняя запись затрёт список.
        await _heardLoaded;
        final list = heard.toList();
        await (await _heardFile()).writeAsString(
          jsonEncode(list.length > 3000 ? list.sublist(list.length - 3000) : list),
        );
      } catch (_) {}
    }());
  }

  double get progress {
    final d = duration.inMilliseconds > 0 ? duration.inMilliseconds : (current?.durationMs ?? 0);
    if (d <= 0) return 0;
    return (position.inMilliseconds / d).clamp(0.0, 1.0);
  }

  bool isCurrent(String accountId, String messageKey) =>
      current != null && current!.accountId == accountId && current!.messageKey == messageKey;

  /// Фоновое воспроизведение с уведомлением — только Android: на ПК окно и так живёт.
  static Future<void> init() async {
    unawaited(instance._heardLoaded = instance._loadHeard());
    if (!Platform.isAndroid) return;
    try {
      instance._handler = await AudioService.init(
        builder: () => _Handler(instance),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.skrinvex.burrow.voice',
          androidNotificationChannelName: 'Голосовые сообщения',
          androidNotificationIcon: 'drawable/ic_stat_burrow',
          // На паузе и между голосовыми служба остаётся «на переднем плане»: Android 12+
          // не даёт снова запустить её из фона, и очередь в свёрнутом приложении встала бы.
          androidStopForegroundOnPause: false,
          androidResumeOnClick: false,
        ),
      );
    } catch (e) {
      debugPrint('audio service: $e');
    }
  }

  /// Нажали «play» на сообщении: то же — пауза/продолжить, другое — с начала.
  Future<void> toggle(VoiceTrack t) async {
    if (t.same(current)) {
      playing ? await pause() : await resume();
      return;
    }
    await play(t);
  }

  /// Номер запуска: всё, что досталось от прошлого play()/stop(), после await отбрасывается.
  int _gen = 0;

  Future<void> play(VoiceTrack t, {Duration from = Duration.zero}) async {
    final g = ++_gen;
    onBeforePlay?.call();
    // Прошлый трек полностью сбрасывается до запуска следующего, чтобы stop() не оборвал новый трек.
    final stopping = (playing || loading || (_backend?.ready ?? false)) ? _backend?.stop().catchError((_) {}) : null;
    current = t;
    playing = false;
    position = from;
    duration = Duration(milliseconds: t.durationMs);
    loading = true;
    error = null;
    notifyListeners();
    _publish();
    File? file;
    try {
      file = await resolveFile?.call(t);
    } catch (e) {
      debugPrint('voice file: $e');
    }
    if (stopping != null) await stopping;
    // Пока качали или останавливали, могли включить другое или закрыть плашку.
    if (g != _gen) return;
    if (file == null) {
      loading = false;
      error = 'Не удалось загрузить голосовое';
      playing = false;
      _publish();
      notifyListeners();
      return;
    }
    try {
      final b = _ensureBackend();
      final started = await b.play(file, from: from, speed: speed);
      if (g != _gen || error != null) return;
      loading = false;
      playing = started;
      if (started && !t.mine) {
        _markHeard(t.messageKey);
        onHeard?.call(t);
      }
    } catch (e) {
      if (g != _gen) return;
      debugPrint('voice play: $e');
      error = 'Не удалось воспроизвести';
      playing = false;
    }
    loading = false;
    _publish();
    notifyListeners();
  }

  Future<void> pause() async {
    if (loading) {
      _gen++;
      loading = false;
      playing = false;
      _publish();
      notifyListeners();
    }
    await _backend?.pause();
  }

  Future<void> resume() async {
    if (current == null || loading) return;
    onBeforePlay?.call();
    final b = _backend;
    if (b == null || !b.ready || error != null) return play(current!, from: position);
    await b.resume();
  }

  Future<void> seek(double fraction) async {
    final t = current;
    if (t == null || loading) return;
    final total = duration.inMilliseconds > 0 ? duration.inMilliseconds : t.durationMs;
    final to = Duration(milliseconds: (total * fraction.clamp(0.0, 1.0)).round());
    position = to;
    notifyListeners();
    await _backend?.seek(to);
    _publish();
  }

  /// Перемотка по сообщению, которое ещё не играет: включить его с этого места.
  Future<void> seekTrack(VoiceTrack t, double fraction) async {
    if (t.same(current)) return seek(fraction);
    await play(t, from: Duration(milliseconds: (t.durationMs * fraction.clamp(0.0, 1.0)).round()));
  }

  /// Задать скорость воспроизведения (0.5×, 1×, 1.5×, 2×).
  Future<void> setSpeed(double value) async {
    speed = value.clamp(0.5, 2.0);
    notifyListeners();
    await _backend?.setSpeed(speed);
    _publish();
  }

  /// 1× → 1.5× → 2× → 1×.
  Future<void> cycleSpeed() async {
    speed = speed == 1 ? 1.5 : (speed == 1.5 ? 2 : 1);
    notifyListeners();
    await _backend?.setSpeed(speed);
    _publish();
  }

  /// Крестик на плашке: всё остановить и убрать уведомление.
  Future<void> stop() async {
    _gen++;
    current = null;
    playing = false;
    loading = false;
    position = Duration.zero;
    error = null;
    notifyListeners();
    await _backend?.stop();
    _handler?.idle();
  }

  Future<void> _complete() async {
    final g = _gen;
    final done = current;
    if (done == null) return;
    if (!done.mine) {
      _markHeard(done.messageKey);
      onHeard?.call(done);
    }
    VoiceTrack? next;
    if (done.autoAdvance) {
      try {
        next = await nextTrack?.call(done);
      } catch (e) {
        debugPrint('voice next: $e');
      }
      if (g != _gen || !done.same(current) || loading) return;
    }
    if (next != null) {
      await play(next);
    } else {
      await stop();
    }
  }

  /// Состояние — в системное уведомление.
  void _publish() {
    final h = _handler;
    final t = current;
    if (h == null) return;
    if (t == null) return h.idle();
    h.show(t, playing: playing || loading, position: position, duration: duration, speed: speed);
  }
}

/// Мост к уведомлению Android (audio_service): кнопки уведомления и гарнитуры
/// управляют тем же плеером.
class _Handler extends BaseAudioHandler with SeekHandler {
  _Handler(this.player);

  final VoicePlayer player;

  void show(
    VoiceTrack t, {
    required bool playing,
    required Duration position,
    required Duration duration,
    required double speed,
  }) {
    final item = MediaItem(
      id: '${t.accountId}/${t.messageKey}',
      title: t.title.isEmpty ? 'Голосовое сообщение' : t.title,
      album: t.subtitle,
      artist: 'Голосовое сообщение',
      duration: duration > Duration.zero ? duration : Duration(milliseconds: t.durationMs),
    );
    if (mediaItem.value?.id != item.id || mediaItem.value?.duration != item.duration) mediaItem.add(item);
    playbackState.add(
      PlaybackState(
        controls: [playing ? MediaControl.pause : MediaControl.play, MediaControl.stop],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1],
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
        speed: speed,
      ),
    );
  }

  /// Ничего не играет: служба останавливается, уведомление исчезает.
  void idle() {
    playbackState.add(PlaybackState(processingState: AudioProcessingState.idle, playing: false));
  }

  @override
  Future<void> play() => player.resume();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() => player.stop();

  @override
  Future<void> seek(Duration position) async {
    final total = player.duration.inMilliseconds;
    if (total > 0) await player.seek(position.inMilliseconds / total);
  }

  // Смахнули приложение из недавних — останавливаемся вместе с ним.
  @override
  Future<void> onTaskRemoved() => player.stop();
}
