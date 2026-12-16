import 'dart:async';

import 'package:burrow/core/push/chat_sound.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Сигнал только в активном чате, без повтора при серии и во время записи', () async {
    var plays = 0;
    var enabled = false;
    final sound = ChatSound(
      enabled: () async => enabled,
      play: () async {
        plays++;
      },
    );
    final owner = Object();
    Future<void> incoming({bool muted = false, bool active = true}) =>
        sound.incoming(muted: muted, stillActive: () => active);
    await incoming();
    enabled = true;
    await incoming(muted: true);
    await incoming(active: false);
    sound.setRecording(owner, true);
    await incoming();
    expect(plays, 0);
    sound.setRecording(owner, false);
    await Future.wait([incoming(), incoming()]);
    await incoming();
    expect(plays, 1);
  });

  test('Начало записи во время чтения настроек отменяет ожидающий сигнал', () async {
    final enabled = Completer<bool>();
    var played = false;
    final sound = ChatSound(
      enabled: () => enabled.future,
      play: () async {
        played = true;
      },
    );
    final pending = sound.incoming(muted: false, stillActive: () => true);
    sound.setRecording(Object(), true);
    enabled.complete(true);
    await pending;
    expect(played, isFalse);
  });
}
