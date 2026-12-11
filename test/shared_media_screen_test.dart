import 'dart:convert';

import 'package:burrow/app/providers.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/features/media/shared_media_screen.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ru');
    // Каждый тест открывает свою базу в памяти — это не «две копии одной базы».
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('подписи счётчиков и месяцев', () {
    expect(sharedCountLabel(SharedKind.files, 1), '1 файл');
    expect(sharedCountLabel(SharedKind.files, 3), '3 файла');
    expect(sharedCountLabel(SharedKind.links, 11), '11 ссылок');
    expect(sharedCountLabel(SharedKind.voice, 21), '21 голосовое');
    final now = DateTime(2026, 12, 11);
    expect(monthLabel(DateTime(2026, 3, 5), now: now), 'Март');
    expect(monthLabel(DateTime(2025, 3, 5), now: now), 'Март 2025');
  });

  Future<AppDatabase> withMessages(List<(Content, List<Attachment>)> msgs) async {
    final db = AppDatabase(NativeDatabase.memory());
    var n = 0;
    for (final (c, atts) in msgs) {
      n++;
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              accountId: 'acc',
              clientMsgId: 'm$n',
              chatId: 'c1',
              chatSeq: Value(n),
              senderId: 'u2',
              sender: '@bob:example.com',
              createdAt: DateTime(2026, 12, 1, 10, n).millisecondsSinceEpoch,
              content: jsonEncode(c.toJson()),
              attachments: Value(jsonEncode([for (final a in atts) a.toJson()])),
            ),
          );
    }
    return db;
  }

  // Запросы к базе идут по-настоящему асинхронно, поэтому pumpAndSettle не годится.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = const Size(500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          sessionProvider.overrideWithValue(const AsyncValue.data(null)),
          mediaCacheForProvider.overrideWith((ref, id) => null),
        ],
        child: MaterialApp(
          theme: burrowLightTheme,
          home: SharedMediaScreen(accountId: 'acc', chatId: 'c1', title: 'Боб'),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester, AppDatabase db) async {
    // Сначала снять подписки на базу (drift отписывается таймером), потом закрыть её.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }

  testWidgets('вкладки только с тем, что есть в чате', (tester) async {
    final db = await tester.runAsync(
      () => withMessages([
        (Content(type: 'media', media: ['p1']), [Attachment(id: 'p1', mime: 'image/jpeg', size: 10, name: 'a.jpg')]),
        (
          Content(type: 'media', media: ['f1']),
          [Attachment(id: 'f1', mime: 'application/pdf', size: 2048, name: 'отчёт.pdf')],
        ),
        (Content.text('глянь https://www.example.org/page'), const <Attachment>[]),
      ]),
    );
    await show(tester, db!);

    expect(find.text('Медиа'), findsOneWidget);
    expect(find.text('Файлы'), findsOneWidget);
    expect(find.text('Ссылки'), findsOneWidget);
    expect(find.text('Голосовые'), findsNothing);
    expect(find.text('Декабрь'), findsOneWidget);

    await tester.tap(find.text('Файлы'));
    await settle(tester);
    expect(find.text('отчёт.pdf'), findsOneWidget);

    await tester.tap(find.text('Ссылки'));
    await settle(tester);
    expect(find.text('example.org'), findsOneWidget);

    await close(tester, db);
  });

  testWidgets('пустой чат — заглушка без вкладок', (tester) async {
    final db = await tester.runAsync(() => withMessages([(Content.text('привет'), const <Attachment>[])]));
    await show(tester, db!);
    expect(find.byType(TabBar), findsNothing);
    expect(find.textContaining('Здесь будут'), findsOneWidget);
    await close(tester, db);
  });
}
