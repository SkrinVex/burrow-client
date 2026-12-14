import 'dart:io';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:flutter_test/flutter_test.dart';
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

void main() {
  test('sanitizeSaveFileName и uniqueSavePath очищают имя и избегают коллизий', () {
    expect(sanitizeSaveFileName('  ../a/b:c*?.png  '), '.._a_b_c__.png'.replaceFirst(RegExp(r'^\.+'), ''));
    expect(sanitizeSaveFileName('../evil.png'), '_evil.png');
    expect(sanitizeSaveFileName('...'), 'file');
    expect(sanitizeSaveFileName('a/b\\c.jpg'), 'a_b_c.jpg');

    final seen = {'/tmp/out/photo.png', '/tmp/out/photo (1).png'};
    expect(uniqueSavePath('/tmp/out/', 'photo.png', exists: seen.contains), '/tmp/out/photo (2).png');
    expect(uniqueSavePath('/tmp/out', '../sub/photo.png', exists: seen.contains), '/tmp/out/_sub_photo.png');
    expect(uniqueSavePath(r'C:\Users\Test\', 'doc.pdf', exists: (_) => false), r'C:\Users\Test\doc.pdf');
  });

  group('AttachmentSaveMenuSection', () {
    late Directory tmp;
    late MediaCache cache;
    late List<Attachment> photos;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('burrow_save_menu_test_');
      cache = MediaCache(ApiClient(apiBase: 'http://localhost'), 'acc', root: () async => tmp);
      final dir = await MediaCache.dirFor('acc', root: () async => tmp);
      await dir.create(recursive: true);
      photos = [
        for (var i = 1; i <= 3; i++)
          Attachment(id: 'p$i', mime: 'image/png', size: _png1x1.length, name: 'shot_$i.png'),
      ];
      for (final a in photos) {
        await File('${dir.path}/${a.id}').writeAsBytes(_png1x1);
      }
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    testWidgets('одно вложение — одна строка Сохранить как…', (t) async {
      int? savedIndex;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AttachmentSaveMenuSection(
              attachments: [photos.first],
              cache: cache,
              expanded: false,
              onToggleExpanded: () {},
              onSaveOne: (i) => savedIndex = i,
              onSaveAll: () {},
            ),
          ),
        ),
      );
      expect(find.text('Сохранить как…'), findsOneWidget);
      await t.tap(find.text('Сохранить как…'));
      expect(savedIndex, 0);
    });

    testWidgets('пачка фото: свёрнутый пункт с Скачать все и раскрываемый список с превью', (t) async {
      var expanded = false;
      var saveAllCalls = 0;
      int? savedIndex;

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => AttachmentSaveMenuSection(
                attachments: photos,
                cache: cache,
                expanded: expanded,
                onToggleExpanded: () => setState(() => expanded = !expanded),
                onSaveOne: (i) => savedIndex = i,
                onSaveAll: () => saveAllCalls++,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Сохранить фото (3)'), findsOneWidget);
      expect(find.text('Скачать все'), findsOneWidget);
      expect(find.text('Фото 1'), findsNothing);

      await t.tap(find.text('Скачать все'));
      expect(saveAllCalls, 1);

      await t.tap(find.text('Сохранить фото (3)'));
      await t.pumpAndSettle();
      for (var i = 0; i < 20 && find.byType(Image).evaluate().length < 3; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }

      expect(find.text('Фото 1'), findsOneWidget);
      expect(find.text('Фото 2'), findsOneWidget);
      expect(find.text('Фото 3'), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(3));

      await t.tap(find.text('Фото 2'));
      expect(savedIndex, 1);
    });

    testWidgets('разнотипные вложения подписываются как Сохранить вложения (N)', (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AttachmentSaveMenuSection(
              attachments: [
                photos.first,
                Attachment(id: 'doc1', mime: 'application/pdf', size: 2048, name: 'spec.pdf'),
              ],
              cache: cache,
              expanded: false,
              onToggleExpanded: () {},
              onSaveOne: (_) {},
              onSaveAll: () {},
            ),
          ),
        ),
      );
      expect(find.text('Сохранить вложения (2)'), findsOneWidget);
      expect(find.text('Скачать все'), findsOneWidget);
    });
  });
}
