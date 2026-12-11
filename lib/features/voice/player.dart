import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audioplayers/audioplayers.dart';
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
    this.title = '',
    this.subtitle = '',
  });

  final String accountId;
  final String chatId;

  /// client_msg_id: есть у сообщения и до отправки, и после.
  final String messageKey;
  final String mediaId;
  final int createdAt;
  final int durationMs;

  /// Кто записал и в каком чате — для плашки и уведомления.
  final String title;
  final String subtitle;

  bool same(VoiceTrack? o) => o != null && o.accountId == accountId && o.messageKey == messageKey;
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

  AudioPlayer? _p;
  final _subs = <StreamSubscription<Object?>>[];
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
          androidNotificationIcon: 'mipmap/ic_launcher',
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

  AudioPlayer _player() {
    final existing = _p;
    if (existing != null) return existing;
    final p = AudioPlayer();
    _subs.addAll([
      p.onPositionChanged.listen((d) {
        if (loading) return; // это ещё прошлое голосовое
        position = d;
        notifyListeners();
      }),
      p.onDurationChanged.listen((d) {
        duration = d;
        _publish();
        notifyListeners();
      }),
      p.onPlayerStateChanged.listen((s) {
        if (loading) return;
        playing = s == PlayerState.playing;
        // Конец записи: уведомление не трогаем — сейчас включится следующее или всё закроется.
        if (s != PlayerState.completed) _publish();
        notifyListeners();
      }),
      p.onPlayerComplete.listen((_) {
        if (!loading) unawaited(_complete());
      }),
    ]);
    _p = p;
    return p;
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
    // Прошлое голосовое молчит, пока качается новое.
    if (playing) unawaited(_p?.pause().catchError((_) {}));
    current = t;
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
    // Пока качали, могли включить другое или закрыть плашку.
    if (g != _gen) return;
    if (file == null) {
      loading = false;
      error = 'Не удалось загрузить голосовое';
      playing = false;
      notifyListeners();
      return;
    }
    try {
      final p = _player();
      await p.stop();
      if (g != _gen) return;
      await p.setPlaybackRate(speed);
      if (g != _gen) return;
      await p.setSource(DeviceFileSource(file.path));
      if (g != _gen) return;
      if (from > Duration.zero) await p.seek(from);
      if (g != _gen) return;
      loading = false;
      await p.resume();
      if (g != _gen) return;
      playing = true;
      _markHeard(t.messageKey);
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

  Future<void> pause() async => _p?.pause();

  Future<void> resume() async {
    if (current == null || loading) return;
    if (_p == null || error != null) return play(current!, from: position);
    await _p!.resume();
  }

  Future<void> seek(double fraction) async {
    final t = current;
    if (t == null) return;
    final total = duration.inMilliseconds > 0 ? duration.inMilliseconds : t.durationMs;
    final to = Duration(milliseconds: (total * fraction.clamp(0.0, 1.0)).round());
    position = to;
    notifyListeners();
    await _p?.seek(to);
    _publish();
  }

  /// Перемотка по сообщению, которое ещё не играет: включить его с этого места.
  Future<void> seekTrack(VoiceTrack t, double fraction) async {
    if (t.same(current)) return seek(fraction);
    await play(t, from: Duration(milliseconds: (t.durationMs * fraction.clamp(0.0, 1.0)).round()));
  }

  /// 1× → 1.5× → 2× → 1×.
  Future<void> cycleSpeed() async {
    speed = speed == 1 ? 1.5 : (speed == 1.5 ? 2 : 1);
    notifyListeners();
    await _p?.setPlaybackRate(speed);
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
    await _p?.stop();
    _handler?.idle();
  }

  Future<void> _complete() async {
    final done = current;
    if (done == null) return;
    _markHeard(done.messageKey);
    VoiceTrack? next;
    try {
      next = await nextTrack?.call(done);
    } catch (e) {
      debugPrint('voice next: $e');
    }
    if (!done.same(current) || loading) return; // за это время выбрали другое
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
