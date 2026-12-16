import 'dart:io';

import 'package:audioplayers/audioplayers.dart';

import 'push_prefs.dart';

/// Короткий сигнал для открытого чата. При серии сообщений не накладываем звуки.
class ChatSound {
  ChatSound({this.play, Future<bool> Function()? enabled}) : _enabled = enabled ?? PushPrefs.chatSound;

  static final instance = ChatSound();
  final Future<void> Function()? play;
  final Future<bool> Function() _enabled;
  final _recorders = <Object>{};
  final _cooldown = Stopwatch();
  AudioPlayer? _player;
  bool _busy = false;

  bool get recording => _recorders.isNotEmpty;

  void setRecording(Object owner, bool recording) {
    if (recording) {
      _recorders.add(owner);
    } else {
      _recorders.remove(owner);
    }
  }

  Future<void> incoming({required bool muted, required bool Function() stillActive}) async {
    if (muted || _busy || _recorders.isNotEmpty || (_cooldown.isRunning && _cooldown.elapsedMilliseconds < 650)) return;
    _busy = true;
    try {
      if (!await _enabled() || !stillActive() || _recorders.isNotEmpty) return;
      _cooldown
        ..reset()
        ..start();
      await (play ?? _playTone)();
    } catch (_) {
      // Отсутствие аудиоустройства не должно мешать доставке сообщений.
      final player = _player;
      _player = null;
      try {
        await player?.dispose();
      } catch (_) {}
    } finally {
      _busy = false;
    }
  }

  Future<void> _playTone() async {
    final player = _player ??= AudioPlayer();
    await player.play(
      AssetSource('sounds/incoming_chat.mp3'),
      ctx: Platform.isAndroid
          ? AudioContext(
              android: const AudioContextAndroid(
                contentType: AndroidContentType.sonification,
                usageType: AndroidUsageType.notification,
                audioFocus: AndroidAudioFocus.none,
              ),
            )
          : null,
    );
  }
}
