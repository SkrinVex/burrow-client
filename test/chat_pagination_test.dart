import 'dart:convert';

import 'package:burrow/app/providers.dart';
import 'package:burrow/app/server_features.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:burrow/features/chat/chat_screen.dart';
import 'package:burrow/features/chat/message_bubble.dart';
import 'package:burrow/widgets/skeleton.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators, InsertMode, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

const _acc = AccountInfo(
  id: 'me:test.local',
  userId: 'u-me',
  username: 'me',
  domain: 'test.local',
  apiBase: 'http://localhost/api/v1',
  token: 'tok',
  deviceId: 'dev-1',
);

class _StubPaginationApi extends ApiClient {
  _StubPaginationApi({this.onHistory, this.searchEnabled = false}) : super(apiBase: 'http://localhost/api/v1');

  final bool searchEnabled;
  final aroundCalls = <String>[];

  @override
  Future<List<Message>> historyAround(String chatId, String id) async {
    aroundCalls.add(id);
    return [for (var i = 1; i <= 35; i++) _serverMsg(chatId, i, text: i == 10 ? 'Далёкий список' : 'Пункт $i')];
  }

  @override
  Future<MessageSearchPage> searchMessages(String chatId, String query, {int? before}) async => (
    hits: const [MessageSearchHit(id: 'srv-c1-10', text: 'Далёкий список', sender: 'bob', createdAt: 1)],
    nextBefore: null,
  );

  final Future<List<Message>> Function(String chatId, int? before, int limit)? onHistory;
  final historyCalls = <({String chatId, int? before, int limit})>[];

  @override
  Future<bool> supports(String feature) async => false;

  @override
  Future<void> markRead(String chatId, int upTo) async {}

  @override
  Future<List<Chat>> chats() async => const [];

  @override
  Future<User> me() async => User(id: 'u-me', address: '@me:test.local', username: 'me', displayName: 'Me');

  @override
  Future<List<Member>> memberList(String chatId, {int limit = 200}) async => const [];

  @override
  Future<List<Message>> history(String chatId, {int? before, int limit = 50}) async {
    historyCalls.add((chatId: chatId, before: before, limit: limit));
    if (onHistory != null) return onHistory!(chatId, before, limit);
    return const [];
  }
}

Message _serverMsg(String chatId, int seq, {String? text, String? replyTo}) => Message.fromJson({
  'id': 'srv-$chatId-$seq',
  'client_msg_id': 'c-$chatId-$seq',
  'chat_id': chatId,
  'chat_seq': seq,
  'sender_id': seq.isEven ? 'u-me' : 'u-bob',
  'sender': seq.isEven ? '@me:test.local' : '@bob:test.local',
  'created_at': 1700000000000 + seq * 1000,
  'revision': 0,
  'reply_to': ?replyTo,
  'content': <String, dynamic>{'type': 'text', 'text': text ?? 'Сообщение #$seq'},
});

Future<void> _seedMessages(
  AppDatabase db,
  String chatId,
  int fromSeq,
  int toSeq, {
  String Function(int seq)? textFor,
  String? Function(int seq)? replyFor,
}) async {
  await db.batch((b) {
    for (var seq = fromSeq; seq <= toSeq; seq++) {
      final text = textFor?.call(seq) ?? 'Сообщение #$seq';
      b.insert(
        db.messages,
        MessagesCompanion.insert(
          accountId: _acc.id,
          clientMsgId: 'c-$chatId-$seq',
          id: Value('srv-$chatId-$seq'),
          chatId: chatId,
          chatSeq: Value(seq),
          senderId: seq.isEven ? 'u-me' : 'u-bob',
          sender: seq.isEven ? '@me:test.local' : '@bob:test.local',
          createdAt: 1700000000000 + seq * 1000,
          content: jsonEncode({'type': 'text', 'text': text}),
          replyTo: Value(replyFor?.call(seq)),
          status: const Value(MsgStatus.sent),
        ),
        mode: InsertMode.insertOrReplace,
      );
    }
  });
}

int _listItemCount(WidgetTester t) =>
    (t.widget<ListView>(find.byType(ListView)).childrenDelegate as SliverChildBuilderDelegate).childCount!;

Future<void> settle(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initializeDateFormatting('ru');
  });

  group('База данных v11 и выборки ответов', () {
    test('индекс messages_id, messageById и messagesByIds работают и исключают удалённые', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      expect(db.schemaVersion, greaterThanOrEqualTo(11));

      final indexes = await db.customSelect("PRAGMA index_list('messages')").get();
      expect(indexes.map((r) => r.read<String>('name')), contains('messages_id'));

      await db.into(db.chats).insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'direct'));
      await _seedMessages(db, 'c1', 1, 5);
      await (db.update(db.messages)..where((m) => m.accountId.equals(_acc.id) & m.id.equals('srv-c1-3'))).write(
        const MessagesCompanion(deleted: Value(true)),
      );

      expect((await db.messageById(_acc.id, 'srv-c1-2'))?.chatSeq, 2);
      expect(await db.messageById(_acc.id, 'srv-c1-3'), isNull);

      final batch = await db.messagesByIds(_acc.id, 'c1', ['srv-c1-1', 'srv-c1-3', 'srv-c1-5', 'missing']);
      expect(batch.keys.toSet(), {'srv-c1-1', 'srv-c1-5'});
      expect(await db.oldestChatSeq(_acc.id, 'c1'), 1);
    });
  });

  group('Постраничная прогрузка ChatScreen', () {
    late AppDatabase db;
    late _StubPaginationApi api;
    late SyncEngine engine;

    Future<void> pumpChat(WidgetTester t, {String chatId = 'c1'}) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            sessionProvider.overrideWithValue(const AsyncValue.data(_acc)),
            apiProvider.overrideWithValue(api),
            engineProvider.overrideWithValue(engine),
            mediaCacheProvider.overrideWithValue(null),
            connStateProvider.overrideWithValue(const AsyncValue.data(ConnState.live)),
            meProvider.overrideWithValue(const AsyncValue.data(null)),
            activeSupportsProvider.overrideWith((ref, feature) => api.searchEnabled && feature == 'message_search'),
          ],
          child: MaterialApp(
            theme: burrowDarkTheme,
            home: ChatScreen(chatId: chatId),
          ),
        ),
      );
      await settle(t);
    }

    Future<void> initFixture(_StubPaginationApi stubApi) async {
      db = AppDatabase(NativeDatabase.memory());
      api = stubApi;
      engine = SyncEngine(db: db, api: api, account: _acc);
      await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              id: _acc.id,
              userId: _acc.userId,
              username: _acc.username,
              domain: _acc.domain,
              apiBase: _acc.apiBase,
            ),
          );
    }

    Future<void> disposeFixture(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(() async {
        await engine.dispose();
        await db.close();
      });
    }

    testWidgets('галерея из чата открывает выбранное фото и листает только его сообщение', (t) async {
      await t.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.runAsync(() async {
        await initFixture(_StubPaginationApi());
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'direct', lastChatSeq: const Value(2)));
        await _seedMessages(db, 'c1', 1, 2);
        for (final seq in [1, 2]) {
          final ids = seq == 1 ? ['solo'] : ['first', 'second'];
          await (db.update(db.messages)..where((m) => m.chatSeq.equals(seq))).write(
            MessagesCompanion(
              content: Value(jsonEncode(Content(type: 'media', media: ids, text: 'Фото $seq').toJson())),
              attachments: Value(
                jsonEncode([
                  for (final id in ids) Attachment(id: id, mime: 'image/jpeg', size: 100, name: '$id.jpg').toJson(),
                ]),
              ),
            ),
          );
        }
      });

      Future<void> openLastPhoto(String id) async {
        final view = t
            .widgetList<AttachmentsView>(find.byType(AttachmentsView))
            .singleWhere((v) => v.items.last.id == id);
        view.onOpenImage!(view.items.last);
        await settle(t);
      }

      try {
        await pumpChat(t);
        await openLastPhoto('solo');
        await t.drag(find.byType(PageView), const Offset(-600, 0));
        await settle(t);
        expect(find.text('1 из 1'), findsOneWidget);
        await t.tap(find.byTooltip('Назад').last);
        await settle(t);

        await openLastPhoto('second');
        expect(find.text('2 из 2'), findsOneWidget);
        await t.drag(find.byType(PageView), const Offset(600, 0));
        await settle(t);
        expect(find.text('1 из 2'), findsOneWidget);
      } finally {
        await disposeFixture(t);
      }
    });

    testWidgets('сначала берёт только 50 сообщений, плавно расширяет без мерцания и схлопывает при «Вниз»', (t) async {
      await t.runAsync(() async {
        await initFixture(_StubPaginationApi());
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'direct', lastChatSeq: const Value(250)));
        await _seedMessages(db, 'c1', 1, 250);
      });

      try {
        await pumpChat(t);

        expect(_listItemCount(t), 50);
        expect(find.text('Сообщение #250'), findsOneWidget);
        expect(find.text('Сообщение #199'), findsNothing);
        expect(api.historyCalls.single.limit, 50);
        expect(api.historyCalls.single.before, isNull);

        final pos = t.widget<ListView>(find.byType(ListView)).controller!.position;
        // Долистываем до верха окна (50 -> 100 -> 150 -> 200), проверяя отсутствие сброса скролла и скелетона.
        for (final expectedCount in [100, 150, 200]) {
          pos.jumpTo(pos.maxScrollExtent - 50);
          await t.pump();
          expect(find.byType(ChatSkeleton), findsNothing);
          await settle(t);
          expect(_listItemCount(t), expectedCount);
          expect(pos.pixels, greaterThan(0));
        }

        // По нажатию «Вниз» возвращаемся к 0 и схлопываем окно обратно к 50.
        await t.tap(find.byTooltip('Вниз'));
        await t.pump(const Duration(milliseconds: 300));
        await settle(t);
        expect(pos.pixels, 0.0);
        expect(_listItemCount(t), 50);
      } finally {
        await disposeFixture(t);
      }
    });

    testWidgets('при исчерпании локальной БД подгружает историю с сервера и останавливается на пустой странице', (
      t,
    ) async {
      await t.runAsync(() async {
        await initFixture(
          _StubPaginationApi(
            onHistory: (chatId, before, limit) async {
              if (before == null) return [for (var s = 71; s <= 100; s++) _serverMsg(chatId, s)];
              if (before == 71) return [for (var s = 21; s <= 70; s++) _serverMsg(chatId, s)];
              return const [];
            },
          ),
        );
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'direct', lastChatSeq: const Value(100)));
        await _seedMessages(db, 'c1', 71, 100);
      });

      try {
        await pumpChat(t);
        expect(_listItemCount(t), 30);

        final pos = t.widget<ListView>(find.byType(ListView)).controller!.position;
        pos.jumpTo(pos.maxScrollExtent - 50);
        await settle(t);

        expect(api.historyCalls.any((c) => c.before == 71 && c.limit == 50), isTrue);
        expect(_listItemCount(t), 80);

        // Долистываем до 21 -> сервер отдаёт пустую страницу, повторных запросов больше не идёт.
        pos.jumpTo(pos.maxScrollExtent - 50);
        await settle(t);
        final before21Calls = api.historyCalls.where((c) => c.before == 21).length;
        expect(before21Calls, 1);

        pos.jumpTo(pos.maxScrollExtent - 50);
        await settle(t);
        expect(api.historyCalls.where((c) => c.before == 21).length, 1);
      } finally {
        await disposeFixture(t);
      }
    });

    testWidgets('Ответ в группе на длинный список при разной высоте 500 сообщений', (t) async {
      await t.runAsync(() async {
        await initFixture(_StubPaginationApi());
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'group', lastChatSeq: const Value(500)));
        await _seedMessages(
          db,
          'c1',
          1,
          500,
          textFor: (seq) => seq == 51
              ? 'Мой список\n${'Пункт\n' * 38}'
              : seq > 125 && seq < 400
              ? 'Большое сообщение\n' * 8
              : 'Строка $seq',
          replyFor: (seq) => seq == 500 ? 'srv-c1-51' : null,
        );
      });
      try {
        await pumpChat(t);
        final last = t
            .widgetList<MessageBubble>(find.byType(MessageBubble))
            .firstWhere((m) => m.message.chatSeq == 500);
        last.onReplyTap!();
        await settle(t, rounds: 18);
        final target = find.byWidgetPredicate((w) => w is MessageBubble && w.message.chatSeq == 51);
        expect(target, findsOneWidget);
        final top = t.getTopLeft(target).dy;
        final viewport = t.getRect(find.byType(ListView).first);
        expect(top, inInclusiveRange(viewport.top - 3, viewport.bottom - 24));
      } finally {
        await disposeFixture(t);
      }
    });

    testWidgets('Поиск открывает старый результат за пределами кеша одним запросом', (t) async {
      await t.runAsync(() async {
        await initFixture(_StubPaginationApi(searchEnabled: true));
        await db
            .into(db.chats)
            .insert(
              ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'channel', lastChatSeq: const Value(5000)),
            );
        await _seedMessages(db, 'c1', 4951, 5000);
      });
      try {
        await pumpChat(t);
        await t.tap(find.byTooltip('Поиск по сообщениям'));
        await t.pump();
        await t.enterText(find.byType(TextField).first, 'список');
        await settle(t, rounds: 18);
        expect(api.aroundCalls, ['srv-c1-10']);
        expect(find.text('1 из 1'), findsOneWidget);
        expect(find.text('Далёкий список'), findsOneWidget);
      } finally {
        await disposeFixture(t);
      }
    });

    testWidgets('показывает цитату на далёкое сообщение вне окна, прыгает по ней и сбрасывает окно при смене чата', (
      t,
    ) async {
      await t.runAsync(() async {
        await initFixture(_StubPaginationApi());
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c1', type: 'direct', lastChatSeq: const Value(150)));
        await db
            .into(db.chats)
            .insert(ChatsCompanion.insert(accountId: _acc.id, id: 'c2', type: 'direct', lastChatSeq: const Value(10)));
        await _seedMessages(
          db,
          'c1',
          1,
          150,
          textFor: (seq) => seq == 10 ? 'Оригинал из далёкой истории #10' : 'Сообщение #$seq',
          replyFor: (seq) => seq == 150 ? 'srv-c1-10' : null,
        );
        await _seedMessages(db, 'c2', 1, 10, textFor: (seq) => 'Второй чат #$seq');
      });

      try {
        await pumpChat(t, chatId: 'c1');
        expect(_listItemCount(t), 50);
        expect(find.textContaining('Оригинал из далёкой истории #10'), findsOneWidget);

        await t.tap(find.textContaining('Оригинал из далёкой истории #10'));
        await t.pump(const Duration(milliseconds: 350));
        await settle(t, rounds: 10);
        expect(_listItemCount(t), greaterThan(50));
        expect(find.text('Оригинал из далёкой истории #10'), findsAtLeastNWidgets(1));

        // Смена чата через didUpdateWidget сбрасывает _limit и состояние старого чата.
        await pumpChat(t, chatId: 'c2');
        expect(_listItemCount(t), 10);
        expect(find.text('Второй чат #10'), findsOneWidget);
        expect(find.text('Сообщение #150'), findsNothing);
      } finally {
        await disposeFixture(t);
      }
    });
  });
}
