import 'dart:io';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:burrow/features/media/media_gallery.dart';
import 'package:flutter/gestures.dart';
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

Future<void> _waitForImages(WidgetTester t, int count, {Finder? finder}) async {
  final images = finder ?? find.byType(Image);
  for (var i = 0; i < 50 && images.evaluate().length < count; i++) {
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

  testWidgets('Одиночное фото без метаданных после декодирования занимает всю ширину без обрезки', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: AttachmentsView(items: [atts.first], cache: cache, maxWidth: 300, edgeToEdge: true),
          ),
        ),
      ),
    );

    final decoded = find.byWidgetPredicate((w) => w is RawImage && w.image != null);
    await _waitForImages(t, 1, finder: decoded);
    expect(decoded, findsOneWidget);
    expect(t.widget<RawImage>(decoded).fit, BoxFit.contain);
    expect(t.getSize(decoded), const Size.square(300));
  });

  test('clampZoomMatrix и zoomMatrixAt ограничивают масштаб и смещение', () {
    const viewport = Size(400, 800);
    expect(clampZoomMatrix(Matrix4.identity(), viewport), Matrix4.identity());
    expect(clampZoomMatrix(Matrix4.diagonal3Values(0.5, 0.5, 1), viewport), Matrix4.identity());

    final over = Matrix4.diagonal3Values(2.0, 2.0, 1)..setTranslationRaw(50, 80, 0);
    final clamped = clampZoomMatrix(over, viewport);
    expect(clamped.getMaxScaleOnAxis(), closeTo(2.0, 0.001));
    expect(clamped.getTranslation().x, 0.0);
    expect(clamped.getTranslation().y, 0.0);

    const focal = Offset(200, 300);
    final zoomed = zoomMatrixAt(current: Matrix4.identity(), targetScale: 2.5, focalPoint: focal, viewport: viewport);
    expect(zoomed.getMaxScaleOnAxis(), closeTo(2.5, 0.001));
    final transformed = MatrixUtils.transformPoint(zoomed, focal);
    expect(transformed.dx, closeTo(focal.dx, 0.5));
    expect(transformed.dy, closeTo(focal.dy, 0.5));

    final maxClamped = zoomMatrixAt(current: zoomed, targetScale: 10.0, focalPoint: focal, viewport: viewport);
    expect(maxClamped.getMaxScaleOnAxis(), closeTo(galleryMaxScale, 0.001));
  });

  test('При возврате с эластичного увеличения до 6× центр кадра остаётся на месте', () {
    const viewport = Size(400, 800);
    const center = Offset(200, 400);
    final stretched = elasticZoomMatrix(
      scale: galleryMaxElasticScale,
      sceneFocal: center,
      screenFocal: center,
      viewport: viewport,
    );
    final settled = zoomMatrixAt(
      current: stretched,
      targetScale: galleryMaxScale,
      focalPoint: center,
      viewport: viewport,
    );
    expect(zoomScaleOf(settled), galleryMaxScale);
    expect(MatrixUtils.transformPoint(settled, center), center);
  });

  testWidgets(
    'MediaGallery поддерживает зум кнопками, колесом мыши, тап-оверлеи, миниатюры, свайп-закрытие и сохранение',
    (t) async {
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
        content: '{"type":"media","text":"Подпись"}',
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
            content: Content(type: 'media', text: 'Подпись'),
          ),
      ];
      String? savedOne;
      List<String>? savedAll;

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => openGallery(
                  context,
                  items: items,
                  index: 0,
                  cache: cache,
                  senderNameOf: (_) => 'Боб Романов',
                  onSave: (a) async => savedOne = a.id,
                  onSaveAll: (all) async => savedAll = [for (final a in all) a.id],
                ),
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Открыть'));
      await t.pumpAndSettle();
      await _waitForImages(t, 1);
      await t.pumpAndSettle();

      expect(find.text('1 из 3'), findsOneWidget);
      expect(find.textContaining('Боб Романов'), findsOneWidget);

      // Сохранить текущий и сохранить все.
      await t.tap(find.byTooltip('Сохранить'));
      await t.pump();
      expect(savedOne, 'img1');

      await t.tap(find.byTooltip('Сохранить все (3)'));
      await t.pump();
      expect(savedAll, ['img1', 'img2', 'img3']);

      // Кнопки масштаба и сброс.
      await t.tap(find.byTooltip('Приблизить'));
      await t.pumpAndSettle();
      expect(find.text('135%'), findsOneWidget);

      await t.tap(find.byTooltip('Отдалить'));
      await t.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      // Колесо мыши приближает и отдаляет вокруг курсора.
      final pvCenter = t.getCenter(find.byType(PageView));
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(mouse.hover(pvCenter));
      await t.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
      await t.pumpAndSettle();
      expect(find.text('118%'), findsOneWidget);
      await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await t.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      // Двойной тап приближает на 250%, повторный сбрасывает на 100%.
      await t.tapAt(pvCenter);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(pvCenter);
      await t.pumpAndSettle();
      expect(find.text('250%'), findsOneWidget);

      await t.tapAt(pvCenter);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(pvCenter);
      await t.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      // Одиночный тап скрывает и возвращает оверлеи.
      await t.tapAt(pvCenter);
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      final hiddenOpacity = t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first);
      expect(hiddenOpacity.opacity, 0.0);

      await t.tapAt(pvCenter);
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      final shownOpacity = t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first);
      expect(shownOpacity.opacity, 1.0);

      // Переключение по нижней ленте миниатюр (тап по 2-й миниатюре).
      await t.tap(find.byTooltip('Приблизить'));
      await t.pumpAndSettle();
      expect(find.text('135%'), findsOneWidget);

      final thumbs = find.descendant(of: find.byType(ListView), matching: find.byType(GestureDetector));
      expect(thumbs, findsNWidgets(3));
      await t.tap(thumbs.at(1));
      await t.pumpAndSettle();
      expect(find.text('2 из 3'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      await t.tap(thumbs.at(0));
      await t.pumpAndSettle();
      expect(find.text('1 из 3'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);

      // Вертикальный свайп вниз закрывает галерею.
      await t.fling(find.byType(PageView), const Offset(0, 260), 1200);
      await t.pumpAndSettle();
      expect(find.text('Открыть'), findsOneWidget);
    },
  );

  Future<void> openSinglePhoto(WidgetTester t) async {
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
      content: '{"type":"media","text":""}',
      reactions: '{}',
      status: MsgStatus.sent,
      reactedBy: '{}',
      attachments: '[]',
      voiceListened: false,
      hideForwardSender: false,
      anonymousForward: false,
    );
    final items = [
      SharedItem(
        message: row,
        attachment: atts.first,
        content: Content(type: 'media', text: ''),
      ),
    ];
    await t.pumpWidget(
      MaterialApp(
        home: MediaGallery(items: items, index: 0, cache: cache),
      ),
    );
    await _waitForImages(t, 1);
    await t.pumpAndSettle();
  }

  for (final staggered in [false, true]) {
    final release = staggered ? 'с микродвижением второго пальца' : 'одновременно';
    testWidgets('MediaGallery сохраняет позицию фото после отпускания пальцев $release', (t) async {
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await openSinglePhoto(t);

      final center = t.getCenter(find.byType(PageView));
      final left = await t.startGesture(center - const Offset(40, 0));
      final right = await t.startGesture(center + const Offset(40, 0));
      // Время событий нужно для расчёта скорости отпускания пальца.
      const frame = Duration(milliseconds: 16);
      for (var step = 1; step <= 6; step++) {
        await left.moveBy(const Offset(-10, 0), timeStamp: frame * step);
        await right.moveBy(const Offset(10, 0), timeStamp: frame * step);
        await t.pump(frame);
      }

      final photo = find.descendant(of: find.byType(PageView), matching: find.byType(Image));
      final before = t.getCenter(photo);
      expect(find.byTooltip('Сбросить масштаб'), findsOneWidget);
      await left.up(timeStamp: frame * 7);
      if (staggered) {
        await right.moveBy(const Offset(1, 0), timeStamp: frame * 7);
        await t.pump(frame);
      }
      await right.up(timeStamp: frame * (staggered ? 8 : 7));
      await t.pumpAndSettle();
      expect((t.getCenter(photo) - before).distance, lessThanOrEqualTo(1.1));
    });
  }

  testWidgets('MediaGallery поддерживает щипок двумя пальцами, эластичное отдаление и возврат к 100%', (t) async {
    await openSinglePhoto(t);
    final scaleFinder = find.descendant(of: find.byTooltip('Сбросить масштаб'), matching: find.byType(Text));
    int currentPercent() => int.parse(t.widget<Text>(scaleFinder).data!.replaceAll('%', ''));

    expect(currentPercent(), 100);
    final center = t.getCenter(find.byType(PageView));

    // Щипок на приближение двумя пальцами.
    final p1 = await t.startGesture(center - const Offset(30, 0), pointer: 11);
    final p2 = await t.startGesture(center + const Offset(30, 0), pointer: 12);
    for (var step = 1; step <= 6; step++) {
      await p1.moveBy(const Offset(-12, 0));
      await p2.moveBy(const Offset(12, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await p1.up();
    await p2.up();
    await t.pumpAndSettle();
    expect(currentPercent(), greaterThan(150));

    // Сброс двойным тапом перед тестом эластичного отдаления.
    await t.tapAt(center);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(center);
    await t.pumpAndSettle();
    expect(currentPercent(), 100);

    // Эластичное отдаление ниже 100% при удержании и плавный возврат к 100% после отпускания.
    final q1 = await t.startGesture(center - const Offset(140, 0), pointer: 21);
    final q2 = await t.startGesture(center + const Offset(140, 0), pointer: 22);
    for (var step = 1; step <= 6; step++) {
      await q1.moveBy(const Offset(16, 0));
      await q2.moveBy(const Offset(-16, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(currentPercent(), lessThan(100));
    expect(currentPercent(), greaterThanOrEqualTo(45));

    await q1.up();
    await q2.up();
    await t.pumpAndSettle();
    expect(currentPercent(), 100);
  });

  testWidgets('MediaGallery учитывает безопасные отступы строки состояния и панели навигации', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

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
      content: '{"type":"media","text":"Подпись с отступом"}',
      reactions: '{}',
      status: MsgStatus.sent,
      reactedBy: '{}',
      attachments: '[]',
      voiceListened: false,
      hideForwardSender: false,
      anonymousForward: false,
    );
    final items = [
      SharedItem(
        message: row,
        attachment: atts.first,
        content: Content(type: 'media', text: 'Подпись с отступом'),
      ),
    ];

    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(412, 915),
            padding: EdgeInsets.only(top: 44, bottom: 28),
            viewPadding: EdgeInsets.only(top: 44, bottom: 28),
            viewInsets: EdgeInsets.only(bottom: 260),
          ),
          child: MediaGallery(items: items, index: 0, cache: cache),
        ),
      ),
    );
    await _waitForImages(t, 1);
    await t.pumpAndSettle();

    final backRect = t.getRect(find.byTooltip('Назад'));
    final captionRect = t.getRect(find.text('Подпись с отступом'));
    final imageRect = t.getRect(find.byType(Image).first);

    expect(backRect.top, greaterThanOrEqualTo(44.0));
    expect(captionRect.bottom, lessThanOrEqualTo(915.0 - 28.0));
    expect(imageRect.top, greaterThanOrEqualTo(44.0));
    expect(imageRect.bottom, lessThanOrEqualTo(915.0 - 28.0));
  });

  testWidgets('MediaGallery показывает в нижней ленте миниатюры только текущего сообщения-альбома', (t) async {
    final img4 = Attachment(id: 'img4', mime: 'image/png', size: _png1x1.length, name: 'p4.png');
    await t.runAsync(() async {
      final dir = await MediaCache.dirFor('acc', root: () async => tmp);
      await File('${dir.path}/${img4.id}').writeAsBytes(_png1x1);
    });

    const msgA = MessageRow(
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
      content: '{"type":"media","text":"Одиночное фото"}',
      reactions: '{}',
      status: MsgStatus.sent,
      reactedBy: '{}',
      attachments: '[]',
      voiceListened: false,
      hideForwardSender: false,
      anonymousForward: false,
    );
    const msgB = MessageRow(
      accountId: 'acc',
      clientMsgId: 'c2',
      id: 'm2',
      chatId: 'ch',
      chatSeq: 2,
      senderId: 'bob',
      sender: '@bob:test.local',
      createdAt: 1700000060000,
      revision: 0,
      deleted: false,
      content: '{"type":"media","text":"Пачка из трёх"}',
      reactions: '{}',
      status: MsgStatus.sent,
      reactedBy: '{}',
      attachments: '[]',
      voiceListened: false,
      hideForwardSender: false,
      anonymousForward: false,
    );
    final items = [
      SharedItem(
        message: msgA,
        attachment: img4,
        content: Content(type: 'media', text: 'Одиночное фото'),
      ),
      for (final a in atts)
        SharedItem(
          message: msgB,
          attachment: a,
          content: Content(type: 'media', text: 'Пачка из трёх'),
        ),
    ];

    await t.pumpWidget(
      MaterialApp(
        home: MediaGallery(items: items, index: 1, cache: cache),
      ),
    );
    await _waitForImages(t, 1);
    await t.pumpAndSettle();

    expect(find.text('2 из 4'), findsOneWidget);
    expect(find.descendant(of: find.byType(ListView), matching: find.byType(GestureDetector)), findsNWidgets(3));

    await t.drag(find.byType(PageView), const Offset(450, 0));
    await t.pumpAndSettle();
    await _waitForImages(t, 1);
    expect(find.text('1 из 4'), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
  });
}
