import 'dart:io';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:burrow/features/media/media_gallery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

const _png1x1 = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

Future<void> _waitForImages(WidgetTester t, int count) async {
  for (var i = 0; i < 25 && find.byType(Image).evaluate().length < count; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

void main() {
  late Directory tmp;
  late MediaCache cache;
  late List<Attachment> atts;

  setUpAll(() async => initializeDateFormatting('ru'));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('burrow_gallery_test_');
    cache = MediaCache(ApiClient(apiBase: 'http://localhost'), 'acc', root: () async => tmp);
    final dir = await MediaCache.dirFor('acc', root: () async => tmp);
    await dir.create(recursive: true);
    atts = [
      for (var i = 1; i <= 3; i++) Attachment(id: 'img$i', mime: 'image/png', size: _png1x1.length, name: 'p$i.png'),
    ];
    for (final a in atts) {
      await File('${dir.path}/${a.id}').writeAsBytes(_png1x1);
    }
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  testWidgets('MediaGallery листает пачку из 3 фото свайпом и показывает подпись', (t) async {
    const row = MessageRow(
      accountId: 'acc',
      clientMsgId: 'c1',
      id: 'm1',
      chatId: 'ch',
      chatSeq: 1,
      senderId: 'bob',
      sender: '@bob:test.local',
      createdAt: 1700000000000,
      revision: 0,
      deleted: false,
      content: '{"type":"media","text":"Три кадра с поездки"}',
      reactions: '{}',
      status: MsgStatus.sent,
      reactedBy: '{}',
      attachments: '[]',
      voiceListened: false,
      hideForwardSender: false,
      anonymousForward: false,
    );
    final items = [
      for (final a in atts)
        SharedItem(
          message: row,
          attachment: a,
          content: Content(type: 'media', text: 'Три кадра с поездки'),
        ),
    ];

    await t.pumpWidget(
      MaterialApp(
        home: MediaGallery(items: items, index: 0, cache: cache),
      ),
    );
    await _waitForImages(t, 1);
    await t.pumpAndSettle();

    expect(find.text('1 из 3'), findsOneWidget);
    expect(find.text('Три кадра с поездки'), findsOneWidget);

    await t.drag(find.byType(PageView), const Offset(-450, 0));
    await t.pumpAndSettle();
    await _waitForImages(t, 1);
    expect(find.text('2 из 3'), findsOneWidget);

    await t.drag(find.byType(PageView), const Offset(-450, 0));
    await t.pumpAndSettle();
    await _waitForImages(t, 1);
    expect(find.text('3 из 3'), findsOneWidget);
  });

  testWidgets('AttachmentsView передаёт в onOpenImage конкретное нажатое фото', (t) async {
    Attachment? picked;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AttachmentsView(items: atts, cache: cache, maxWidth: 300, onOpenImage: (a) => picked = a),
        ),
      ),
    );
    await _waitForImages(t, 3);
    await t.pumpAndSettle();

    final images = find.byType(Image);
    expect(images, findsNWidgets(3));
    await t.tap(images.at(1));
    expect(picked?.id, 'img2');
  });
}
