import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/voice/player.dart';
import 'package:burrow/features/voice/recorder.dart';
import 'package:burrow/features/voice/voice_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

class _FakeBackend implements VoiceBackend {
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
  bool ready = false;

  final playCalls = <(String path, Duration from, double speed)>[];
  final speedCalls = <double>[];
  int pauseCalls = 0;
  int resumeCalls = 0;
  int stopCalls = 0;

  @override
  Future<bool> play(File file, {required Duration from, required double speed}) async {
    playCalls.add((file.path, from, speed));
    ready = true;
    return true;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    onPlaying?.call(false);
  }

  @override
  Future<void> resume() async {
    resumeCalls++;
    onPlaying?.call(true);
  }

  @override
  Future<void> seek(Duration position) async {
    onPosition?.call(position);
  }

  @override
  Future<void> setSpeed(double speed) async {
    speedCalls.add(speed);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    ready = false;
  }
}

class _FakeRecorder extends Fake implements AudioRecorder {
  _FakeRecorder({this.allowPermission = true});

  final bool allowPermission;
  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int disposeCalls = 0;
  String? lastPath;
  final configs = <RecordConfig>[];

  @override
  Future<bool> hasPermission({bool request = true}) async => allowPermission;

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) async => encoder == AudioEncoder.aacLc;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    startCalls++;
    lastPath = path;
    configs.add(config);
    await File(path).writeAsBytes(const [1, 2, 3, 4]);
  }

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) => const Stream.empty();

  @override
  Future<String?> stop() async {
    stopCalls++;
    return lastPath;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

void main() {
  test('волна сжимается до 64 столбиков по максимуму', () {
    final levels = [for (var i = 0; i < 640; i++) i % 10 == 0 ? 1.0 : 0.1];
    final w = compressWave(levels);
    expect(w, hasLength(64));
    expect(w.every((v) => v == 255), isTrue, reason: 'в каждом отрезке есть пик');
    expect(compressWave([0.5, 0.0]), [128, 0], reason: 'коротко — сколько есть');
    expect(compressWave(const []), isEmpty);
  });

  test('голосовое: длительность и волна переживают JSON, превью с длительностью', () {
    final c = Content(type: 'voice', media: ['m1'], duration: 83500, waveform: base64Encode([0, 255]));
    final back = Content.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
    expect(back.duration, 83500);
    expect(back.levels, [0.0, 1.0]);
    expect(SyncEngine.previewOf(back, const []), 'Голосовое сообщение · 1:24');
    expect(Content.text('x').toJson().containsKey('duration'), isFalse);
  });

  test('длительность по-человечески', () {
    expect(formatDuration(7000), '0:07');
    expect(formatDuration(85000), '1:25');
    expect(formatDuration(3723000), '1:02:03');
  });

  test('живая волна: громкость подтягивается плавно, без скачков', () {
    final rec = VoiceRecorder()..level = 1;
    final m = VoiceMeter(rec);
    var t = Duration.zero;
    m.tick(t);
    final first = m.level;
    expect(first, greaterThan(0));
    expect(first, lessThan(0.5), reason: 'за один кадр не прыгает до конца');
    for (var i = 0; i < 30; i++) {
      t += const Duration(microseconds: 16667);
      m.tick(t);
    }
    expect(m.level, greaterThan(0.99), reason: 'за полсекунды догоняет');
    rec.level = 0;
    t += const Duration(microseconds: 16667);
    m.tick(t);
    expect(m.level, greaterThan(0.8), reason: 'вниз — мягче, чем вверх');
  });

  group('VoicePlayer', () {
    late _FakeBackend backend;
    late Directory tmp;

    setUp(() async {
      backend = _FakeBackend();
      tmp = await Directory.systemTemp.createTemp('burrow_voice_test_');
      VoicePlayer.instance.resetForTest();
      VoicePlayer.instance.setBackendForTest(backend);
      VoicePlayer.instance.resolveFile = (t) async => File('${tmp.path}/${t.mediaId}');
    });

    tearDown(() async {
      VoicePlayer.instance.resetForTest();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    VoiceTrack track(String key, {int durationMs = 5000}) => VoiceTrack(
      accountId: 'a',
      chatId: 'c1',
      messageKey: key,
      mediaId: 'm_$key',
      createdAt: 1000,
      durationMs: durationMs,
    );

    test('воспроизведение 1×, переключение скорости, очередь и ошибка', () async {
      final p = VoicePlayer.instance;
      final t1 = track('k1');
      final t2 = track('k2', durationMs: 8000);
      p.nextTrack = (t) async => t.messageKey == 'k1' ? t2 : null;

      await p.play(t1);
      expect(p.current?.messageKey, 'k1');
      expect(p.playing, isTrue);
      expect(p.loading, isFalse);
      expect(p.heard, contains('k1'));
      expect(backend.playCalls, [('${tmp.path}/m_k1', Duration.zero, 1.0)]);

      backend.onDuration?.call(const Duration(seconds: 6));
      backend.onPosition?.call(const Duration(seconds: 3));
      expect(p.duration, const Duration(seconds: 6));
      expect(p.progress, closeTo(0.5, 0.01));

      await p.cycleSpeed();
      expect(p.speed, 1.5);
      await p.cycleSpeed();
      expect(p.speed, 2.0);
      await p.cycleSpeed();
      expect(p.speed, 1.0);
      expect(backend.speedCalls, [1.5, 2.0, 1.0]);

      // Завершение первого запускает второе, завершение второго останавливает плеер.
      backend.onComplete?.call();
      await pumpEventQueue();
      expect(p.current?.messageKey, 'k2');
      expect(p.playing, isTrue);

      backend.onComplete?.call();
      await pumpEventQueue();
      expect(p.current, isNull);
      expect(p.playing, isFalse);
      // 1-й stop при переключении с k1 на k2, 2-й — после завершения k2.
      expect(backend.stopCalls, 2);

      // Ошибка при воспроизведении: статус сбрасывается, повторный resume переигрывает с текущей позиции.
      await p.play(t1);
      backend.onPosition?.call(const Duration(seconds: 2));
      backend.ready = false;
      backend.onError?.call('codec');
      expect(p.playing, isFalse);
      expect(p.error, isNotNull);

      await p.resume();
      expect(p.error, isNull);
      expect(p.playing, isTrue);
      expect(backend.playCalls.last, ('${tmp.path}/m_k1', const Duration(seconds: 2), 1.0));
    });

    test('быстрое переключение и пауза во время загрузки отбрасывают запоздавший трек', () async {
      final p = VoicePlayer.instance;
      final slow = Completer<File?>();
      final t1 = track('slow');
      final t2 = track('fast');
      p.resolveFile = (t) async => t.messageKey == 'slow' ? slow.future : File('${tmp.path}/${t.mediaId}');

      final first = p.play(t1);
      await p.play(t2);
      slow.complete(File('${tmp.path}/m_slow'));
      await first;

      expect(p.current?.messageKey, 'fast');
      expect(backend.playCalls, hasLength(1));
      expect(backend.playCalls.single.$1, endsWith('m_fast'));

      final delayed = Completer<File?>();
      p.resolveFile = (_) => delayed.future;
      final pausedLoad = p.play(track('pending'));
      expect(p.loading, isTrue);
      await p.pause();
      expect(p.loading, isFalse);
      expect(p.playing, isFalse);
      delayed.complete(File('${tmp.path}/m_pending'));
      await pausedLoad;
      expect(p.playing, isFalse);
      expect(backend.playCalls, hasLength(1));
    });

    test('onHeard и heard срабатывают только для чужих голосовых', () async {
      final p = VoicePlayer.instance;
      final heardTracks = <String>[];
      p.onHeard = (t) => heardTracks.add(t.messageKey);

      const outgoing = VoiceTrack(
        accountId: 'a',
        chatId: 'c1',
        messageKey: 'own-key',
        messageId: 'srv-own',
        mine: true,
        mediaId: 'm_k1',
        createdAt: 1000,
        durationMs: 3000,
      );
      const incoming = VoiceTrack(
        accountId: 'a',
        chatId: 'c1',
        messageKey: 'peer-key',
        messageId: 'srv-peer',
        mine: false,
        mediaId: 'm_k2',
        createdAt: 2000,
        durationMs: 4000,
      );

      await p.play(outgoing);
      backend.onComplete?.call();
      await pumpEventQueue();
      expect(heardTracks, isEmpty);
      expect(p.heard, isNot(contains('own-key')));

      await p.play(incoming);
      expect(heardTracks, ['peer-key']);
      expect(p.heard, contains('peer-key'));
    });

    test('сбрасывает прошлый трек до загрузки, игнорирует seek при loading и не автопереключает audio-файл', () async {
      final p = VoicePlayer.instance;
      final t1 = track('k1');
      final slow = Completer<File?>();
      await p.play(t1);
      final initialStops = backend.stopCalls;

      p.resolveFile = (_) => slow.future;
      final nextCall = p.play(track('k2'));
      expect(p.loading, isTrue);
      expect(backend.stopCalls, greaterThan(initialStops));

      // seek во время loading не меняет позицию.
      final posBeforeSeek = p.position;
      await p.seek(0.75);
      expect(p.position, posBeforeSeek);

      await p.pause();
      slow.complete(File('${tmp.path}/m_k2'));
      await nextCall;

      // autoAdvance: false останавливается без вызова nextTrack.
      var nextAsked = false;
      p.nextTrack = (_) async {
        nextAsked = true;
        return t1;
      };
      p.resolveFile = (t) async => File('${tmp.path}/${t.mediaId}');
      const audioFileTrack = VoiceTrack(
        accountId: 'a',
        chatId: 'c1',
        messageKey: 'file-1',
        mine: true,
        autoAdvance: false,
        mediaId: 'm_k1',
        createdAt: 5000,
        durationMs: 3000,
      );
      await p.play(audioFileTrack);
      backend.onComplete?.call();
      await pumpEventQueue();
      expect(nextAsked, isFalse);
      expect(p.current, isNull);
    });
  });

  group('VoiceRecorder', () {
    test('освобождает рекордер при завершении, отмене и отказе доступа', () async {
      final tmp = await Directory.systemTemp.createTemp('burrow_rec_test_');
      addTearDown(() async {
        await pumpEventQueue();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final created = <_FakeRecorder>[];
      final vr = VoiceRecorder(
        createRecorder: () {
          final r = _FakeRecorder();
          created.add(r);
          return r;
        },
        tempDir: () async => tmp,
      );
      addTearDown(vr.dispose);

      expect(await vr.start(), isNull);
      expect(vr.recording, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      final res = await vr.finish();
      expect(res, isNotNull);
      expect(res!.mime, 'audio/mp4');
      expect(created.single.stopCalls, 1);
      expect(created.single.disposeCalls, 1);
      final cfg = created.single.configs.single;
      expect(cfg.encoder, AudioEncoder.aacLc);
      expect(cfg.bitRate, 128000);
      expect(cfg.sampleRate, 48000);
      expect(cfg.numChannels, 1);
      expect(cfg.autoGain, isFalse);
      expect(cfg.echoCancel, isFalse);
      expect(cfg.noiseSuppress, isFalse);
      expect(cfg.androidConfig.manageBluetooth, isFalse);
      expect(cfg.androidConfig.audioSource, AndroidAudioSource.mic);

      expect(await vr.start(), isNull);
      await vr.cancel();
      await pumpEventQueue();
      expect(created, hasLength(2));
      expect(created[1].cancelCalls, 1);
      expect(created[1].disposeCalls, 1);

      final denied = <_FakeRecorder>[];
      final noPerm = VoiceRecorder(
        createRecorder: () {
          final r = _FakeRecorder(allowPermission: false);
          denied.add(r);
          return r;
        },
        tempDir: () async => tmp,
      );
      addTearDown(noPerm.dispose);
      expect(await noPerm.start(), isNotNull);
      expect(noPerm.recording, isFalse);
      expect(denied.single.disposeCalls, 1);
    });

    test('на Android использует MediaRecorder и откатывается на AudioRecord при сбое', () async {
      final tmp = await Directory.systemTemp.createTemp('burrow_rec_fb_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final directConfigs = <RecordConfig>[];
      var seq = 0;
      await startVoiceRecorderWithFallback(
        start: (config, path) async => directConfigs.add(config),
        encoder: AudioEncoder.aacLc,
        nextPath: () => '${tmp.path}/direct-${seq++}.m4a',
        isAndroid: true,
      );
      expect(directConfigs, hasLength(1));
      expect(directConfigs.single.androidConfig.useLegacy, isTrue);
      expect(directConfigs.single.androidConfig.manageBluetooth, isFalse);
      expect(directConfigs.single.androidConfig.audioSource, AndroidAudioSource.mic);
      expect(directConfigs.single.bitRate, 128000);
      expect(directConfigs.single.sampleRate, 48000);

      final fbConfigs = <RecordConfig>[];
      final fbPaths = <String>[];
      final deleted = <String>[];
      await startVoiceRecorderWithFallback(
        start: (config, path) async {
          fbConfigs.add(config);
          fbPaths.add(path);
          await File(path).writeAsBytes(const [9, 8]);
          if (fbConfigs.length == 1) {
            throw StateError('MediaRecorder failed');
          }
        },
        encoder: AudioEncoder.aacLc,
        nextPath: () => '${tmp.path}/fb-${seq++}.m4a',
        isAndroid: true,
        deleteFile: (path) async {
          deleted.add(path);
          await File(path).delete();
        },
      );
      expect(fbConfigs, hasLength(2));
      expect(fbConfigs[0].androidConfig.useLegacy, isTrue);
      expect(fbConfigs[1].androidConfig.useLegacy, isFalse);
      expect(fbConfigs[1].androidConfig.manageBluetooth, isFalse);
      expect(fbConfigs[1].androidConfig.audioSource, AndroidAudioSource.mic);
      expect(fbConfigs[1].bitRate, 128000);
      expect(fbConfigs[1].sampleRate, 48000);
      expect(fbPaths[0], isNot(fbPaths[1]));
      expect(deleted, [fbPaths[0]]);
      expect(await File(fbPaths[0]).exists(), isFalse);
      expect(await File(fbPaths[1]).exists(), isTrue);

      var aborted = false;
      var abortStarts = 0;
      await expectLater(
        () => startVoiceRecorderWithFallback(
          start: (config, path) async {
            abortStarts++;
            aborted = true;
            throw StateError('MediaRecorder aborted');
          },
          encoder: AudioEncoder.aacLc,
          nextPath: () => '${tmp.path}/abort-${seq++}.m4a',
          isAndroid: true,
          isAborted: () => aborted,
        ),
        throwsStateError,
      );
      expect(abortStarts, 1);
    });
  });
}
