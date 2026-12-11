import 'dart:convert';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/voice/recorder.dart';
import 'package:burrow/features/voice/voice_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
