import 'dart:io';

import 'package:burrow/core/media/desktop_video.dart';
import 'package:burrow/features/chat/video_note_bubble.dart';
import 'package:burrow/features/voice/player.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubVoiceBackend implements VoiceBackend {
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
  bool ready = true;

  final speeds = <double>[];

  @override
  Future<bool> play(File file, {required Duration from, required double speed}) async => true;

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> stop() async => ready = false;
}

void main() {
  tearDown(() {
    VoicePlayer.instance.setBackendForTest(null);
    VoicePlayer.instance.onBeforePlay = null;
    VideoNotePlayback.instance.pauseActive();
  });

  test('VoicePlayer циклически переключает скорость 1.0 -> 1.5 -> 2.0 -> 1.0', () async {
    final backend = _StubVoiceBackend();
    final vp = VoicePlayer.instance;
    vp.setBackendForTest(backend);
    await vp.setSpeed(1.0);
    expect(vp.speed, 1.0);

    await vp.cycleSpeed();
    expect(vp.speed, 1.5);
    await vp.cycleSpeed();
    expect(vp.speed, 2.0);
    await vp.cycleSpeed();
    expect(vp.speed, 1.0);

    expect(backend.speeds.sublist(backend.speeds.length - 3), [1.5, 2.0, 1.0]);
  });

  test('VideoNotePlayback поддерживает скорости [0.5, 1.0, 1.5, 2.0] и взаимно исключает VoicePlayer', () {
    expect(VideoNotePlayback.speeds, [0.5, 1.0, 1.5, 2.0]);

    final vnp = VideoNotePlayback.instance;
    var pausedA = 0;
    var pausedB = 0;
    vnp.requestPlay('vn-a', () => pausedA++);
    expect(vnp.activeKey, 'vn-a');
    expect(VoicePlayer.instance.onBeforePlay, isNotNull);

    vnp.requestPlay('vn-b', () => pausedB++);
    expect(pausedA, 1);
    expect(vnp.activeKey, 'vn-b');

    // Когда начинает играть голосовое сообщение, активный кружок ставится на паузу.
    VoicePlayer.instance.onBeforePlay!();
    expect(pausedB, 1);
    expect(vnp.activeKey, isNull);
  });

  test('DesktopVideoController хранит начальные параметры скорости, звука и повтора', () {
    final ctrl = DesktopVideoController(File('demo.mp4'), looping: true, muted: true, initialSpeed: 1.5);
    expect(ctrl.looping, isTrue);
    expect(ctrl.volume, 0.0);
    expect(ctrl.speed, 1.5);
    expect(ctrl.aspectRatio, closeTo(16 / 9, 0.001));
    ctrl.dispose();
  });
}
