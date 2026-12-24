import 'dart:io';

import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/media/clipboard_files.dart';
import 'package:burrow/features/chat/composer.dart';
import 'package:burrow/features/chat/uploads.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(apiBase: 'http://localhost');

  final uploaded = <({String name, String mime, int size})>[];
  int _n = 0;

  @override
  Future<bool> supports(String feature) async => false;

  @override
  Future<({int maxFile, int quota, int used, int voiceSeconds})> mediaLimits() async =>
      (maxFile: 0, quota: 0, used: 0, voiceSeconds: 900);

  @override
  Future<Attachment> upload(
    File file, {
    required String name,
    required String mime,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final len = await file.length();
    uploaded.add((name: name, mime: mime, size: len));
    onProgress?.call(len, len);
    return Attachment(id: 'm${++_n}', mime: mime, size: len, name: name);
  }
}

Uint8List _makePng() {
  final im = img.Image(width: 4, height: 4)..clear(img.ColorRgb8(240, 130, 50));
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  late Directory tmp;
  late Uint8List pngBytes;
  String? plainClipboard;
  late _FakeApiClient api;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('burrow_clip_test_');
    pngBytes = _makePng();
    plainClipboard = null;
    api = _FakeApiClient();

    ClipboardFiles.testHasMedia = null;
    ClipboardFiles.testRead = null;
    ClipboardFiles.testReadUri = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return plainClipboard == null ? null : <String, dynamic>{'text': plainClipboard};
        }
        if (call.method == 'Clipboard.hasStrings') {
          return <String, dynamic>{'value': plainClipboard != null && plainClipboard!.isNotEmpty};
        }
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          plainClipboard = args?['text'] as String?;
          return null;
        }
        return null;
      },
    );
  });

  tearDown(() async {
    ClipboardFiles.testHasMedia = null;
    ClipboardFiles.testRead = null;
    ClipboardFiles.testReadUri = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  testWidgets('Копирование отдаёт системе пиксели фотографии без пути и подписи', (t) async {
    const channel = MethodChannel('burrow/clipboard');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? write;
    messenger.setMockMethodCallHandler(channel, (call) async {
      write = call;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final copied = await t.runAsync(() async {
      final file = await File('${tmp.path}/original').writeAsBytes(pngBytes);
      return ClipboardFiles.writeImage(file, 'image/png');
    });
    expect(copied, isTrue);
    expect(write?.method, 'writeImage');
    final args = write!.arguments as List;
    expect(args.take(2), [4, 4]);
    expect((args[2] as Uint8List).take(4), [240, 130, 50, 255]);
    expect(plainClipboard, isNull);
  });

  Widget host({
    List<(List<Attachment>, String)>? sentMedia,
    List<String>? sentText,
    String? editing,
    bool allowAttach = true,
  }) => MaterialApp(
    theme: burrowDarkTheme,
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Composer(
          chatId: 'chat1',
          api: api,
          myUserId: 'me',
          myDomain: 'example.org',
          editing: editing,
          onSend: (t, _) => sentText?.add(t),
          onTyping: () {},
          onSendMedia: allowAttach ? (files, caption) => sentMedia?.add((files, caption)) : null,
        ),
      ),
    ),
  );

  Future<void> waitUploads(WidgetTester t, int count) async {
    for (var i = 0; i < 80; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump();
      if (api.uploaded.length >= count && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    expect(api.uploaded.length, greaterThanOrEqualTo(count));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await t.pumpAndSettle();
  }

  test('clipboardImageName выбирает расширение и очищает имя из URI', () {
    final dt = DateTime(2026, 12, 12, 13, 45, 9);
    expect(clipboardImageName('image/png', now: dt), 'image_20261212_134509.png');
    expect(clipboardImageName('image/jpeg', now: dt), 'image_20261212_134509.jpg');
    expect(clipboardImageName('image/webp', now: dt), 'image_20261212_134509.webp');
    expect(clipboardImageName('image/gif', now: dt), 'image_20261212_134509.gif');
    expect(clipboardImageName('image/bmp', now: dt), 'image_20261212_134509.bmp');
    expect(clipboardImageName('image/png', uri: 'content://media/external/shot:1.webp', now: dt), 'shot_1.webp');
    expect(clipboardImageName('image/webp', uri: 'content://kb/noext', now: dt), 'image_20261212_134509.webp');
  });

  testWidgets('Ctrl+V с картинкой в буфере прикрепляет и отправляет фото с подписью', (t) async {
    ClipboardFiles.testRead = () async => ClipboardReadResult(
      files: [PastedFile(bytes: pngBytes, name: 'clip.png', mime: 'image/png', temporary: true)],
    );
    final sentMedia = <(List<Attachment>, String)>[];

    await t.pumpWidget(host(sentMedia: sentMedia));
    await t.pumpAndSettle();

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    await waitUploads(t, 1);

    expect(find.byType(UploadStrip), findsOneWidget);
    expect(api.uploaded.single.mime, 'image/jpeg');
    expect(api.uploaded.single.name, 'clip.jpg');

    await t.enterText(find.byType(TextField), 'Скриншот');
    await t.pump();
    await t.tap(find.byTooltip('Отправить'));
    await t.pumpAndSettle();

    expect(sentMedia.length, 1);
    expect(sentMedia.single.$1.length, 1);
    expect(sentMedia.single.$2, 'Скриншот');
  });

  testWidgets('вставка с не-латинской раскладкой (другой logicalKey при physicalKey V) работает как Ctrl+V', (t) async {
    ClipboardFiles.testRead = () async => ClipboardReadResult(
      files: [PastedFile(bytes: pngBytes, name: 'ru.png', mime: 'image/png', temporary: true)],
    );

    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyM, physicalKey: PhysicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyM, physicalKey: PhysicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    await waitUploads(t, 1);
    expect(find.byType(UploadStrip), findsOneWidget);
    expect(api.uploaded.single.name, 'ru.jpg');
  });

  testWidgets('вставка нескольких файлов соблюдает лимит 10 через PasteTextIntent', (t) async {
    final files = <PastedFile>[];
    for (var i = 0; i < 12; i++) {
      final f = File('${tmp.path}/doc_$i.txt')..writeAsStringSync('file $i');
      files.add(PastedFile(path: f.path, name: 'doc_$i.txt', mime: 'text/plain', temporary: false));
    }

    ClipboardFiles.testRead = () async => ClipboardReadResult(files: files, skippedDirs: 1);
    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    await t.tap(find.byType(TextField));
    await t.pump();
    Actions.invoke(t.element(find.byType(TextField)), const PasteTextIntent(SelectionChangedCause.toolbar));

    await waitUploads(t, 10);
    expect(api.uploaded.length, 10);
    expect(find.textContaining('Прикреплено 10 из 12 файлов'), findsOneWidget);
  });

  testWidgets('вставка одних папок показывает предупреждение и ничего не прикрепляет', (t) async {
    ClipboardFiles.testRead = () async => const ClipboardReadResult(files: [], skippedDirs: 2);
    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();

    expect(find.text('Папки нельзя прикрепить — выберите файлы'), findsOneWidget);
    expect(find.byType(UploadStrip), findsNothing);
    expect(api.uploaded, isEmpty);
  });

  testWidgets('Ctrl+Shift+V вставляет текст даже при картинке в буфере, а без медиа Ctrl+V вставляет текст', (t) async {
    plainClipboard = 'обычный текст';
    ClipboardFiles.testRead = () async => ClipboardReadResult(
      files: [PastedFile(bytes: pngBytes, name: 'img.png', mime: 'image/png', temporary: true)],
    );

    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    // Ctrl+Shift+V принудительно вставляет текст.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();

    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'обычный текст');
    expect(find.byType(UploadStrip), findsNothing);

    // Без медиа в буфере Ctrl+V тоже вставляет текст.
    ClipboardFiles.testRead = () async => null;
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();

    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'обычный текстобычный текст');
  });

  testWidgets('при редактировании сообщения отключаются contentInsertion и вставка файлов', (t) async {
    plainClipboard = 'дополнение';
    ClipboardFiles.testRead = () async => ClipboardReadResult(
      files: [PastedFile(bytes: pngBytes, name: 'img.png', mime: 'image/png', temporary: true)],
    );

    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();
    await t.pumpWidget(host(editing: 'исходный ', sentMedia: []));
    await t.pumpAndSettle();

    final tf = t.widget<TextField>(find.byType(TextField));
    expect(tf.contentInsertionConfiguration, isNull);

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();

    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'исходный дополнение');
    expect(api.uploaded, isEmpty);
  });

  testWidgets('Android клавиатурная вставка через contentInsertionConfiguration (байты и URI)', (t) async {
    final uriFile = File('${tmp.path}/gboard_clip.png')..writeAsBytesSync(pngBytes);

    ClipboardFiles.testReadUri = (uri, {mime}) async =>
        PastedFile(path: uriFile.path, name: 'screenshot.png', mime: mime ?? 'image/png', temporary: false);

    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    final cfg = t.widget<TextField>(find.byType(TextField)).contentInsertionConfiguration!;
    expect(cfg.allowedMimeTypes, contains('image/png'));

    // 1. Вставка с байтами (KeyboardInsertedContent.data != null).
    cfg.onContentInserted(KeyboardInsertedContent(mimeType: 'image/png', uri: 'content://ime/1', data: pngBytes));
    await waitUploads(t, 1);
    expect(api.uploaded.first.mime, 'image/jpeg');

    // 2. Запасной путь: data == null, только content:// URI.
    cfg.onContentInserted(const KeyboardInsertedContent(mimeType: 'image/png', uri: 'content://ime/2', data: null));
    await waitUploads(t, 2);
    expect(api.uploaded.length, 2);
    expect(api.uploaded[1].name, 'screenshot.jpg');
  });

  testWidgets('контекстное меню показывает Вставить при картинке в буфере без текста', (t) async {
    ClipboardFiles.testHasMedia = () async => true;
    ClipboardFiles.testRead = () async => ClipboardReadResult(
      files: [PastedFile(bytes: pngBytes, name: 'menu.png', mime: 'image/png', temporary: true)],
    );

    await t.pumpWidget(host(sentMedia: []));
    await t.pumpAndSettle();

    await t.longPress(find.byType(TextField));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();

    final pasteBtn = find.text('Paste');
    expect(pasteBtn, findsOneWidget);
    await t.tap(pasteBtn);
    await waitUploads(t, 1);

    expect(find.byType(UploadStrip), findsOneWidget);
    expect(api.uploaded.single.name, 'menu.jpg');
  });

  testWidgets('временные файлы удаляются при очистке, а оригинальные файлы на диске не трогаются', (t) async {
    final userFile = File('${tmp.path}/keep_me.txt')..writeAsStringSync('important user data');

    final uploads = Uploads(api);
    await t.runAsync(() async {
      await uploads.addLocalFile(userFile, name: 'keep_me.txt', mimeHint: 'text/plain', temporary: false);
      await uploads.addBytes(pngBytes, name: 'temp.png', mimeHint: 'image/png');
    });

    expect(uploads.items.length, 2);
    final createdTemp = uploads.items[1].tempFile;
    expect(createdTemp, isNotNull);
    expect(createdTemp!.existsSync(), isTrue);

    uploads.clear();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

    expect(createdTemp.existsSync(), isFalse);
    expect(userFile.existsSync(), isTrue);
    uploads.dispose();
  });
}
