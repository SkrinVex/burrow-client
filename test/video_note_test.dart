import 'dart:io';

import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/features/chat/video_note_bubble.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeMediaCache extends MediaCache {
  _FakeMediaCache(this.file) : super(ApiClient(apiBase: 'http://localhost'), 'acc');

  final File file;

  @override
  Future<File?> getThumb(String mediaId, {String? thumbMediaId}) async => null;

  @override
  Future<File> get(String mediaId, {void Function(int got, int total)? onProgress, bool avatar = false}) async => file;
}

void main() {
  const ch = MethodChannel('burrow/media_player');
  late List<({String method, Map<dynamic, dynamic>? args})> calls;
  late int nextId;
  late bool throwOnCreate;
  late _FakeMediaCache cache;

  setUp(() {
    calls = [];
    nextId = 0;
    throwOnCreate = false;
    cache = _FakeMediaCache(File('/tmp/fake_video_note.mp4'));
    VideoNotePlayback.instance.setSpeed(1.0);
    VideoNotePlayback.instance.pauseActive();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      final args = call.arguments as Map<dynamic, dynamic>?;
      calls.add((method: call.method, args: args));
      if (call.method == 'create') {
        if (throwOnCreate) {
          throw PlatformException(code: 'unsupported', message: 'decode failed');
        }
        final id = ++nextId;
        return <String, dynamic>{'id': id, 'textureId': id * 10, 'width': 480, 'height': 480, 'durationMs': 3000};
      }
      return null;
    });
  });

  tearDown(() {
    VideoNotePlayback.instance.pauseActive();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
  });

  testWidgets('VideoNoteBubble показывает ровно один Texture при открытом окне и освобождает при закрытии', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: Center(
            child: VideoNoteBubble(messageKey: 'm-1', videoMediaId: 'vid-1', durationMs: 3000, cache: cache),
          ),
        ),
      ),
    );

    await t.tap(find.byType(VideoNoteBubble));
    await t.pumpAndSettle();

    expect(calls.where((c) => c.method == 'create'), hasLength(1));
    expect(calls.where((c) => c.method == 'play'), hasLength(1));
    expect(find.byType(Texture), findsOneWidget);
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 10);

    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();

    expect(find.byType(Texture), findsNothing);
    expect(calls.where((c) => c.method == 'dispose'), hasLength(1));
  });

  testWidgets('переключение между двумя VideoNoteBubble освобождает прошлый плеер и не плодит Texture', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                VideoNoteBubble(messageKey: 'm-1', videoMediaId: 'vid-1', durationMs: 3000, cache: cache),
                const SizedBox(height: 12),
                VideoNoteBubble(messageKey: 'm-2', videoMediaId: 'vid-2', durationMs: 3000, cache: cache),
              ],
            ),
          ),
        ),
      ),
    );

    await t.tap(find.byType(VideoNoteBubble).first);
    await t.pumpAndSettle();
    expect(find.byType(Texture), findsOneWidget);
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 10);

    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();

    await t.tap(find.byType(VideoNoteBubble).last);
    await t.pumpAndSettle();
    expect(find.byType(Texture), findsOneWidget);
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 20);
    expect(calls.where((c) => c.method == 'create'), hasLength(2));
    expect(calls.where((c) => c.method == 'dispose').length, greaterThanOrEqualTo(1));
  });

  testWidgets('ошибка инициализации десктопного кружка показывает «Повторить» без зависания', (t) async {
    throwOnCreate = true;
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: Center(
            child: VideoNoteBubble(messageKey: 'm-err', videoMediaId: 'vid-err', durationMs: 3000, cache: cache),
          ),
        ),
      ),
    );

    await t.tap(find.byType(VideoNoteBubble));
    await t.pumpAndSettle();

    expect(find.text('Повторить'), findsOneWidget);
    expect(find.byType(Texture), findsNothing);
  });
}
