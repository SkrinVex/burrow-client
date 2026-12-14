import 'dart:convert';

import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/chat/message_bubble.dart';
import 'package:burrow/features/forward/chat_picker_sheet.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MessageRow _msg({
  String id = 'm1',
  String clientMsgId = 'c1',
  String content = '{"type":"text","text":"Текст сообщения"}',
  String? forwardedFrom,
  String? forwardMetaJson,
}) => MessageRow(
  accountId: 'acc',
  clientMsgId: clientMsgId,
  id: id,
  chatId: 'chat-1',
  chatSeq: 1,
  senderId: 'u-bob',
  sender: '@bob:test.local',
  createdAt: 1700000000000,
  revision: 0,
  deleted: false,
  content: content,
  reactions: '{}',
  status: MsgStatus.sent,
  reactedBy: '{}',
  attachments: '[]',
  voiceListened: false,
  forwardedFrom: forwardedFrom,
  forwardMetaJson: forwardMetaJson,
  hideForwardSender: false,
  anonymousForward: false,
);

class _StubSavedApi extends ApiClient {
  _StubSavedApi(this.savedChat) : super(apiBase: 'http://localhost');

  final Chat savedChat;

  @override
  Future<List<Chat>> chats() async => [savedChat];
}

void main() {
  test('ForwardInfo и Message корректно разбирают атрибуцию пересылки', () {
    final msg = Message.fromJson({
      'id': 'm-fwd',
      'client_msg_id': 'c-fwd',
      'chat_id': 'c-target',
      'chat_seq': 5,
      'sender_id': 'u-alice',
      'sender': '@alice:test.local',
      'created_at': 1700000001000,
      'forwarded_from': 'orig-1',
      'forward_info': {
        'sender_id': 'u-bob',
        'sender_name': 'Боб',
        'sender_address': '@bob:test.local',
        'chat_id': 'c-news',
        'chat_title': 'Новости Burrow',
        'chat_public_name': 'news',
        'from_channel': true,
        'date': 1700000000000,
      },
      'content': {'type': 'text', 'text': 'Важная новость'},
    });

    expect(msg.forwardedFrom, 'orig-1');
    expect(msg.forwardInfo, isNotNull);
    expect(msg.forwardInfo!.senderName, 'Боб');
    expect(msg.forwardInfo!.chatTitle, 'Новости Burrow');
    expect(msg.forwardInfo!.chatPublicName, 'news');
    expect(msg.forwardInfo!.fromChannel, isTrue);
  });

  group('MessageBubble плашка пересылки', () {
    Widget wrap(Widget child) => ProviderScope(
      child: MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(body: SizedBox(width: 480, child: child)),
      ),
    );

    testWidgets('показывает плашку канала при пересылке из канала', (t) async {
      final infoMap = {
        'sender_name': 'Редактор',
        'chat_title': 'Канал Новостей',
        'chat_public_name': 'news',
        'from_channel': true,
        'date': 1700000000000,
      };
      final info = jsonEncode(infoMap);
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(forwardedFrom: 'orig-1', forwardMetaJson: info),
            forward: ForwardInfo.fromJson(infoMap),
            mine: false,
            readByPeer: false,
          ),
        ),
      );
      expect(find.textContaining('Переслано'), findsOneWidget);
      expect(find.textContaining('Канал Новостей'), findsOneWidget);
    });

    testWidgets('показывает имя автора и скрытую пересылку без автора', (t) async {
      final infoA = {'sender_name': 'Алиса', 'from_channel': false};
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(forwardedFrom: 'orig-2', forwardMetaJson: jsonEncode(infoA)),
            forward: ForwardInfo.fromJson(infoA),
            mine: true,
            readByPeer: false,
          ),
        ),
      );
      expect(find.textContaining('Переслано от Алиса'), findsOneWidget);

      final infoHidden = {'from_channel': false};
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(forwardedFrom: 'orig-3', forwardMetaJson: jsonEncode(infoHidden)),
            forward: ForwardInfo.fromJson(infoHidden),
            mine: true,
            readByPeer: false,
          ),
        ),
      );
      expect(find.text('Переслано'), findsOneWidget);
    });
  });

  testWidgets('showForwardPickerSheet показывает живое превью и 3 режима пересылки', (t) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await db
        .into(db.chats)
        .insertOnConflictUpdate(
          ChatsCompanion.insert(
            accountId: 'acc',
            id: 'group-1',
            type: 'group',
            title: const Value('Рабочая группа'),
            role: const Value('member'),
            lastAt: const Value(2000),
          ),
        );
    await db
        .into(db.chats)
        .insertOnConflictUpdate(
          ChatsCompanion.insert(
            accountId: 'acc',
            id: 'chan-sub',
            type: 'channel',
            title: const Value('Чужой канал'),
            role: const Value('subscriber'),
            lastAt: const Value(3000),
          ),
        );
    await db
        .into(db.chats)
        .insertOnConflictUpdate(
          ChatsCompanion.insert(
            accountId: 'acc',
            id: 'chan-admin',
            type: 'channel',
            title: const Value('Мой канал'),
            role: const Value('admin'),
            lastAt: const Value(4000),
          ),
        );

    ForwardChoice? result;
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showForwardPickerSheet(context, accountId: 'acc', db: db, messages: [_msg()]);
                },
                child: const Text('Выбрать'),
              ),
            ),
          ),
        ),
      ),
    );

    await t.tap(find.text('Выбрать'));
    await t.pumpAndSettle();

    expect(find.text('Избранное'), findsOneWidget);
    expect(find.text('Рабочая группа'), findsOneWidget);
    expect(find.text('Мой канал'), findsOneWidget);
    expect(find.text('Чужой канал'), findsNothing);
    // Живой предпросмотр показывает плашку с именем автора по умолчанию.
    expect(find.text('Переслано от @bob:test.local'), findsOneWidget);

    // Снимаем «Показывать имя отправителя» -> остаётся плашка «Переслано» (anonymousForward).
    await t.tap(find.text('Показывать имя отправителя'));
    await t.pump();
    expect(find.text('Переслано'), findsOneWidget);

    await t.tap(find.text('Избранное'));
    await t.pump();
    await t.tap(find.text('Переслать'));
    await t.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.showForwarded, isTrue);
    expect(result!.showSenderName, isFalse);
    expect(result!.anonymousForward, isTrue);
    expect(result!.hideSender, isFalse);
    expect(result!.targets.single.id, virtualSavedChatId);

    // Снимаем «Показывать, что переслано» -> плашка в превью исчезает, возвращается hideSender: true.
    await t.tap(find.text('Выбрать'));
    await t.pumpAndSettle();
    await t.tap(find.text('Показывать, что переслано'));
    await t.pump();
    expect(find.text('Переслано'), findsNothing);
    await t.tap(find.text('Рабочая группа'));
    await t.pump();
    await t.tap(find.text('Переслать'));
    await t.pumpAndSettle();
    expect(result!.hideSender, isTrue);
    expect(result!.anonymousForward, isFalse);
  });

  test('resolveTargetChatId кэширует Избранное в базе через engine.ensureChatCached', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final savedChat = Chat(
      id: 'srv-saved-1',
      type: 'saved',
      title: 'Избранное',
      lastChatSeq: 0,
      readUpTo: 0,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      archived: false,
      role: 'owner',
      createdAt: 1000,
    );
    final api = _StubSavedApi(savedChat);
    final engine = SyncEngine(
      api: api,
      db: db,
      account: const AccountInfo(
        id: 'acc',
        userId: 'u1',
        username: 'alice',
        domain: 'test.local',
        apiBase: 'http://localhost',
        token: 't',
        deviceId: 'd',
      ),
    );
    final virtual = ChatRow(
      accountId: 'acc',
      id: virtualSavedChatId,
      type: 'saved',
      title: 'Избранное',
      lastChatSeq: 0,
      readUpTo: 0,
      peerReadUpTo: 0,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      role: 'owner',
      lastText: '',
      lastAt: 0,
      about: '',
      memberCount: 1,
      mutedUntil: 0,
      archived: false,
      myTag: '',
      myTagColor: '',
      myPrivilegesJson: '[]',
    );
    final resolvedId = await resolveTargetChatId(virtual, api, engine: engine, myUsername: 'alice');
    expect(resolvedId, 'srv-saved-1');
    final row = await db.savedChat('acc');
    expect(row, isNotNull);
    expect(row!.type, 'saved');
    expect(row.id, 'srv-saved-1');
  });

  test('describeIncomingShare формирует читаемую сводку', () {
    expect(describeIncomingShare(text: '  Привет мир  '), 'Привет мир');
    expect(describeIncomingShare(files: const []), '');
  });
}
