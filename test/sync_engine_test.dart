// Сценарии из docs/10-message-state.md для клиентской стороны.
import 'dart:async';
import 'dart:convert';

import 'package:burrow/app/providers.dart' show shouldShowChatNotification, isChatMuted;
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/core/share/incoming_share.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const me = 'user-me';
const peer = 'user-peer';
const chatId = 'chat-1';

class FakeApi implements BurrowApi {
  final log = <SyncEvent>[];
  int _chatSeq = 0;
  int sendCalls = 0;
  Completer<void>? holdSend; // задержать ответ на POST
  Object? sendError;
  String? lastReplyTo;
  Content? lastContent;
  String? lastForwardedFrom;
  bool? lastHideForwardSender;
  bool? lastAnonymousForward;

  Map<String, dynamic> msgJson(String clientId, String sender, String text, {int? seq, int revision = 0}) => {
    'id': 'srv-$clientId',
    'client_msg_id': clientId,
    'chat_id': chatId,
    'chat_seq': seq ?? ++_chatSeq,
    'sender_id': sender,
    'sender': '@$sender:test.local',
    'created_at': 1,
    'revision': revision,
    'content': <String, dynamic>{'type': 'text', 'text': text},
  };

  SyncEvent push(String type, Map<String, dynamic> data) {
    final e = SyncEvent(seq: log.length + 1, type: type, data: data);
    log.add(e);
    return e;
  }

  int syncPageSize = 1000;
  Object? syncError; // ответ на /sync и /chats

  @override
  Future<SyncPage> sync(int since) async {
    if (syncError != null) throw syncError!;
    return SyncPage(
      events: log.where((e) => e.seq > since).take(syncPageSize).toList(),
      nextSince: (since + syncPageSize).clamp(0, log.length),
      hasMore: log.length > since + syncPageSize,
      reset: false,
    );
  }

  @override
  Future<Message> send(
    String chatId,
    String clientMsgId,
    Content content, {
    String? replyTo,
    String? forwardedFrom,
    bool hideForwardSender = false,
    bool anonymousForward = false,
  }) async {
    sendCalls++;
    lastReplyTo = replyTo;
    lastContent = content;
    lastForwardedFrom = forwardedFrom;
    lastHideForwardSender = hideForwardSender;
    lastAnonymousForward = anonymousForward;
    if (sendError != null) throw sendError!;
    final existing = log.where((e) => e.type == 'message.new' && e.data['client_msg_id'] == clientMsgId);
    final json = existing.isNotEmpty
        ? existing.first.data
        : {...msgJson(clientMsgId, me, content.text), 'reply_to': ?replyTo};
    if (existing.isEmpty) push('message.new', json);
    await holdSend?.future;
    return Message.fromJson(json);
  }

  List<Chat> serverChats = [];
  @override
  Future<List<Chat>> chats() async {
    if (syncError != null) throw syncError!;
    return serverChats;
  }

  List<Message> serverHistory = [];
  @override
  Future<List<Message>> history(String chatId, {int? before, int limit = 50}) async => serverHistory;

  @override
  Future<List<Message>> historyAround(String chatId, String id) async => serverHistory;
  @override
  Future<void> markRead(String chatId, int upTo) async {}

  @override
  Future<Message> edit(String messageId, String text, {LinkPreview? preview}) async {
    final orig = log.lastWhere((e) => e.data['id'] == messageId).data;
    final json = {
      ...orig,
      'revision': (orig['revision'] as int) + 1,
      'edited_at': 2,
      'content': {'type': 'text', 'text': text},
    };
    push('message.edited', json);
    return Message.fromJson(json);
  }

  @override
  Future<void> deleteMessage(String messageId, {required bool forAll}) async {}

  final listenedMessages = <String>[];
  @override
  Future<void> markVoiceListened(String messageId) async => listenedMessages.add(messageId);

  final supportedFeatures = <String>{'voice_listened', 'presence_chat'};
  @override
  Future<bool> supports(String feature) async => supportedFeatures.contains(feature);

  final reacted = <String, Set<String>>{};
  @override
  Future<Message> react(String messageId, String emoji, {required bool on}) async {
    final users = reacted.putIfAbsent(emoji, () => {});
    on ? users.add(me) : users.remove(me);
    final orig = log.lastWhere((e) => e.data['id'] == messageId).data;
    return Message.fromJson({
      ...orig,
      'reactions': {
        for (final e in reacted.entries)
          if (e.value.isNotEmpty) e.key: e.value.length,
      },
      'reacted_by': {
        for (final e in reacted.entries)
          if (e.value.isNotEmpty) e.key: e.value.toList(),
      },
    });
  }
}

void main() {
  late AppDatabase db;
  late FakeApi api;
  late SyncEngine engine;
  const acc = 'me@test.local';

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    api = FakeApi();
    engine = SyncEngine(
      db: db,
      api: api,
      account: const AccountInfo(
        id: acc,
        userId: me,
        username: 'me',
        domain: 'test.local',
        apiBase: 'http://x/api/v1',
        token: 't',
        deviceId: 'd',
      ),
    );
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: acc,
            userId: me,
            username: 'me',
            domain: 'test.local',
            apiBase: 'http://x/api/v1',
          ),
        );
    await db.into(db.chats).insert(ChatsCompanion.insert(accountId: acc, id: chatId, type: 'direct'));
  });

  tearDown(() => db.close());

  Future<List<MessageRow>> rows() => db.select(db.messages).get();
  Future<int> lastSeq() async => (await db.select(db.accounts).getSingle()).lastSeq;

  test('отправка: одно сообщение, статус SENT, очередь пуста', () async {
    await engine.sendText(chatId, 'привет');
    await engine.pumpOutbox();
    final r = await rows();
    expect(r, hasLength(1));
    expect(r.single.status, MsgStatus.sent);
    expect(r.single.chatSeq, 1);
    expect(await db.select(db.outbox).get(), isEmpty);
  });

  test('событие по WebSocket пришло раньше ответа на POST → одно сообщение', () async {
    api.holdSend = Completer();
    await engine.sendText(chatId, 'гонка');
    await Future<void>.delayed(Duration.zero); // POST ушёл, ответ задержан
    await engine.handleLive(api.log.single); // эхо обогнало ответ
    api.holdSend!.complete();
    await engine.pumpOutbox();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final r = await rows();
    expect(r, hasLength(1));
    expect(r.single.status, MsgStatus.sent);
  });

  test('повторная доставка одного события и переподключение → без дублей', () async {
    final e = api.push('message.new', api.msgJson('c1', peer, 'раз'));
    await engine.handleLive(e);
    await engine.handleLive(e);
    await engine.catchUp(); // переподключение с last_seq
    expect(await rows(), hasLength(1));
    expect(await lastSeq(), 1);
    final chat = await db.select(db.chats).getSingle();
    expect(chat.unread, 1);
  });

  test('пропуск seq → клиент сам догружает дыру', () async {
    api.push('message.new', api.msgJson('a', peer, '1'));
    api.push('message.new', api.msgJson('b', peer, '2'));
    final third = api.push('message.new', api.msgJson('c', peer, '3'));
    await engine.handleLive(third); // пришло только третье
    final r = await rows();
    expect(r.map((m) => m.chatSeq), unorderedEquals([1, 2, 3]));
    expect(await lastSeq(), 3);
  });

  test('статус не понижается, старая правка не перетирает новую', () async {
    await engine.applyEvents([
      api.push('message.edited', api.msgJson('c1', peer, 'v2', seq: 1, revision: 2)),
      api.push('message.new', api.msgJson('c1', peer, 'v0', seq: 1, revision: 0)),
    ]);
    final r = (await rows()).single;
    expect(r.content, contains('v2'));
    expect(r.revision, 2);
  });

  test('правка поста канала не стирает мою реакцию (в правке сервер не пишет, кто реагировал)', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('p1', peer, 'пост', seq: 1)),
      api.push('message.reactions', {
        'id': 'srv-p1',
        'chat_id': chatId,
        'reactions': {'👍': 2},
        'reacted_by': {
          '👍': [me],
        },
      }),
      api.push('message.edited', {
        ...api.msgJson('p1', peer, 'пост (правка)', seq: 1, revision: 1),
        'reactions': {'👍': 2},
        'reacted_by': <String, dynamic>{},
      }),
    ]);
    final r = (await rows()).single;
    expect(r.content, contains('правка'));
    expect(jsonDecode(r.reactions), {'👍': 2});
    expect(jsonDecode(r.reactedBy), {
      '👍': [me],
    });
  });

  test('нет сети → сообщение остаётся в очереди; отказ сервера → FAILED и повтор с тем же id', () async {
    api.sendError = ApiException(0, 'network', 'нет сети');
    final id = await engine.sendText(chatId, 'в метро');
    await engine.pumpOutbox();
    expect((await rows()).single.status, MsgStatus.sending);
    expect(await db.select(db.outbox).get(), hasLength(1));

    api.sendError = ApiException(403, 'forbidden', 'нет доступа');
    await (db.update(db.outbox)).write(const OutboxCompanion(nextAttemptAt: Value(0)));
    await engine.pumpOutbox();
    expect((await rows()).single.status, MsgStatus.failed);

    api.sendError = null;
    await engine.retry(id);
    await engine.pumpOutbox();
    final r = await rows();
    expect(r, hasLength(1));
    expect(r.single.clientMsgId, id);
    expect(r.single.status, MsgStatus.sent);
  });

  test('сервер не пускает эту версию: сообщение ждёт в очереди, не становится ошибкой', () async {
    api.sendError = ApiException(426, 'client_outdated', 'Обновите приложение');
    await engine.sendText(chatId, 'после обновления');
    await engine.pumpOutbox();
    expect((await rows()).single.status, MsgStatus.sending);
    expect((await db.select(db.outbox).get()).single.attempts, 0);
  });

  test('сервер не пускает эту версию: движок не стучится снова, пока не попросят', () async {
    api.syncError = ApiException(426, 'client_outdated', 'Обновите приложение');
    engine.start();
    for (var i = 0; i < 50 && !engine.outdated; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(engine.outdated, isTrue);

    // Порог сняли — «Проверить снова» запускает синхронизацию заново.
    api.syncError = null;
    engine.retryOutdated();
    expect(engine.outdated, isFalse);
    await engine.stop();
  });

  test('превью ссылки уходит через очередь и переживает отсутствие сети', () async {
    api.sendError = ApiException(0, 'network', 'нет сети');
    const preview = LinkPreview(url: 'https://example.org', title: 'Пример');
    await engine.sendText(chatId, 'см. https://example.org', preview: preview);
    await engine.pumpOutbox();
    final queued = Content.fromJson(
      jsonDecode((await db.select(db.outbox).get()).single.content) as Map<String, dynamic>,
    );
    expect(queued.preview?.title, 'Пример');
    expect(
      Content.fromJson(jsonDecode((await rows()).single.content) as Map<String, dynamic>).preview?.url,
      'https://example.org',
    );

    api.sendError = null;
    await (db.update(db.outbox)).write(const OutboxCompanion(nextAttemptAt: Value(0)));
    await engine.pumpOutbox();
    expect(api.lastContent?.preview?.title, 'Пример');
    expect(api.lastContent?.preview?.image, isNull);
  });

  test('упоминание меня увеличивает счётчик «@», прочитал — сбросился', () async {
    final data = api.msgJson('m1', peer, '@me глянь');
    (data['content'] as Map<String, dynamic>)['entities'] = [
      {'type': 'mention', 'offset': 0, 'length': 3, 'user_id': me, 'address': '@me:test.local'},
    ];
    await engine.handleLive(api.push('message.new', data));
    var chat = await db.select(db.chats).getSingle();
    expect(chat.unreadMentions, 1);
    await engine.markRead(chatId, 1);
    chat = await db.select(db.chats).getSingle();
    expect(chat.unread, 0);
    expect(chat.unreadMentions, 0);
  });

  test('своё сообщение обнуляет непрочитанное до него (как на сервере)', () async {
    await engine.handleLive(api.push('message.new', api.msgJson('p1', peer, 'вопрос')));
    expect((await db.select(db.chats).getSingle()).unread, 1);
    await engine.sendText(chatId, 'ответ');
    await engine.pumpOutbox();
    final chat = await db.select(db.chats).getSingle();
    expect(chat.unread, 0);
    expect(chat.readUpTo, 2);
  });

  test('первый вход: старые снимки чата из журнала не перетирают свежий список', () async {
    Map<String, dynamic> chatJson(int last, int read, int unread) => {
      'id': chatId,
      'type': 'direct',
      'last_chat_seq': last,
      'unread_count': unread,
      'me': {'read_up_to': read, 'role': 'member'},
    };
    api.push('chat.new', chatJson(0, 0, 0));
    api.push('message.new', api.msgJson('m1', peer, 'привет'));
    api.push('message.new', api.msgJson('m2', me, 'ответ'));
    api.push('message.new', api.msgJson('m3', peer, 'спасибо'));
    api.serverChats = [Chat.fromJson(chatJson(3, 2, 1))];
    await engine.refreshChatsForTest();
    await engine.catchUp();
    final chat = await db.select(db.chats).getSingle();
    expect(chat.readUpTo, 2);
    expect(chat.lastChatSeq, 3);
    expect(chat.unread, 1);
  });

  test('сессия пережила базу: строка аккаунта создаётся, seq сохраняется', () async {
    await db.delete(db.accounts).go();
    await engine.ensureAccount();
    await engine.handleLive(api.push('message.new', api.msgJson('x', peer, 'раз')));
    expect(await lastSeq(), 1);
  });

  test('ответ собеседника = он прочитал мои сообщения до него (✓✓)', () async {
    await engine.sendText(chatId, 'как дела?');
    await engine.pumpOutbox();
    await engine.handleLive(api.log.single);
    await engine.handleLive(api.push('message.new', api.msgJson('r1', peer, 'норм')));
    expect((await db.select(db.chats).getSingle()).peerReadUpTo, 1);
  });

  test('пауза переподключения: растёт до 30 с', () {
    final d = [for (var i = 0; i < 8; i++) engine.backoff(i).inMilliseconds];
    expect(d.first, inInclusiveRange(800, 1200));
    expect(d.last, inInclusiveRange(24000, 36000));
  });

  test('ответ: reply_to уходит на сервер и сохраняется локально, переживает повтор', () async {
    await engine.handleLive(api.push('message.new', api.msgJson('q1', peer, 'вопрос')));
    api.sendError = ApiException.network();
    final id = await engine.sendText(chatId, 'ответ', replyTo: 'srv-q1');
    await engine.pumpOutbox();
    var row = await (db.select(db.messages)..where((m) => m.clientMsgId.equals(id))).getSingle();
    expect(row.replyTo, 'srv-q1');
    expect(row.status, MsgStatus.sending, reason: 'сетевая ошибка — повторим позже');

    api.sendError = null;
    await db.update(db.outbox).write(const OutboxCompanion(nextAttemptAt: Value(0)));
    await engine.pumpOutbox();
    expect(api.lastReplyTo, 'srv-q1');
    row = await (db.select(db.messages)..where((m) => m.clientMsgId.equals(id))).getSingle();
    expect(row.status, MsgStatus.sent);
    expect(row.replyTo, 'srv-q1');
  });

  test('любая ошибка отправки, не только ApiException, оставляет сообщение в очереди', () async {
    api.sendError = StateError('boom');
    await engine.sendText(chatId, 'привет');
    await engine.pumpOutbox();
    expect(await db.select(db.outbox).get(), hasLength(1));
    expect((await db.select(db.messages).getSingle()).status, MsgStatus.sending);
  });

  test('битое событие пропускается, синхронизация идёт дальше', () async {
    await engine.applyEvents([
      api.push('message.new', {'id': 1, 'chat_id': null}),
      api.push('message.new', api.msgJson('ok', peer, 'дошло')),
    ]);
    expect(await lastSeq(), 2);
    expect((await db.select(db.messages).getSingle()).content, contains('дошло'));
  });

  test('выход стирает данные аккаунта', () async {
    await engine.handleLive(api.push('message.new', api.msgJson('a', peer, 'секрет')));
    await db.wipeAccount(acc);
    expect(await db.select(db.messages).get(), isEmpty);
    expect(await db.select(db.chats).get(), isEmpty);
    expect(await db.select(db.accounts).get(), isEmpty);
  });

  test('правка, реакция и удаление у всех применяются сразу, без ожидания сокета', () async {
    await engine.handleLive(api.push('message.new', api.msgJson('m', me, 'черновик')));
    await engine.edit('srv-m', 'чистовик');
    var row = await db.select(db.messages).getSingle();
    expect(row.content, contains('чистовик'));
    expect(row.editedAt, isNotNull);

    await engine.react('srv-m', '👍', on: true);
    row = await db.select(db.messages).getSingle();
    expect(row.reactions, '{"👍":1}');
    expect(row.reactedBy, contains(me));
    await engine.react('srv-m', '👍', on: false);
    expect((await db.select(db.messages).getSingle()).reactions, '{}');

    await engine.deleteMessage('srv-m', forAll: true);
    expect((await db.select(db.messages).getSingle()).deleted, isTrue);
  });

  test('Догрузка нескольких страниц даёт одну сводку с последним сообщением каждого чата', () async {
    final live = <Message>[];
    final batches = <List<MissedChat>>[];
    final liveSub = engine.incoming.listen(live.add);
    final missedSub = engine.missed.listen(batches.add);
    addTearDown(liveSub.cancel);
    addTearDown(missedSub.cancel);

    api.syncPageSize = 2;
    for (var i = 1; i <= 5; i++) {
      api.push('message.new', api.msgJson('missed-$i', peer, 'Пропущено $i'));
    }
    api.push('message.new', {...api.msgJson('another', peer, 'Другой чат'), 'chat_id': 'chat-2'});
    await engine.catchUp();
    await engine.catchUp();
    await pumpEventQueue();
    expect(live, isEmpty);
    expect(batches.single.map((item) => item.count), [5, 1]);
    expect(batches.single.first.latest.content.text, 'Пропущено 5');

    await engine.handleLive(api.push('message.new', api.msgJson('after', peer, 'Онлайн')));
    await pumpEventQueue();
    expect(live.single.content.text, 'Онлайн');
    expect(batches, hasLength(1));
  });

  test('уведомления: новое чужое сообщение — один раз, своё и повтор — нет', () async {
    final got = <Message>[];
    final sub = engine.incoming.listen(got.add);
    final e = api.push('message.new', api.msgJson('c1', peer, 'привет'));
    await engine.handleLive(e);
    await engine.handleLive(e); // повторная доставка
    await engine.sendText(chatId, 'ответ');
    await engine.pumpOutbox();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(got.map((m) => m.content.text), ['привет']);
  });

  test('файлы: сообщение с вложениями хранит их описание и уходит как media', () async {
    final files = [Attachment(id: 'f1', mime: 'image/jpeg', size: 10, name: 'a.jpg')];
    await engine.sendMedia(chatId, files, caption: 'смотри');
    expect((await rows()).single.attachments, contains('a.jpg'));
    await engine.pumpOutbox();
    expect(api.lastContent!.type, 'media');
    expect(api.lastContent!.media, ['f1']);
    expect(api.lastContent!.text, 'смотри');
  });

  test('очередь: в чате строгий порядок — ждущее сообщение не обгоняют', () async {
    api.sendError = ApiException(429, 'rate_limited', 'подождите', retryAfter: const Duration(minutes: 1));
    final first = await engine.sendText(chatId, 'первое');
    await engine.pumpOutbox();
    api.sendError = null;
    await engine.sendText(chatId, 'второе');
    await engine.pumpOutbox();
    // Первое ждёт Retry-After — второе за ним, не вперёд.
    expect((await rows()).every((m) => m.status == MsgStatus.sending), isTrue);
    expect(api.sendCalls, 1);
    final ob = await (db.select(db.outbox)..where((o) => o.clientMsgId.equals(first))).getSingle();
    expect(ob.attempts, 0, reason: '429 — не попытка: сообщение не провалится, сколько бы ни ждало');
    expect(ob.nextAttemptAt, greaterThan(DateTime.now().add(const Duration(seconds: 50)).millisecondsSinceEpoch));

    await (db.update(db.outbox)).write(const OutboxCompanion(nextAttemptAt: Value(0)));
    await engine.pumpOutbox();
    final r = await rows();
    expect(r.every((m) => m.status == MsgStatus.sent), isTrue);
    expect(
      [for (final m in r..sort((a, b) => a.chatSeq!.compareTo(b.chatSeq!))) m.content],
      [contains('первое'), contains('второе')],
    );
  });

  test('отказ сервера: причина сохраняется; неотправленное можно отменить', () async {
    api.sendError = ApiException(403, 'not_member', 'Вы не участник этого чата');
    final id = await engine.sendText(chatId, 'не дойдёт');
    await engine.pumpOutbox();
    final r = (await rows()).single;
    expect(r.status, MsgStatus.failed);
    expect(r.error, 'Вы не участник этого чата');
    await engine.cancel(id);
    expect(await rows(), isEmpty);
    expect(await db.select(db.outbox).get(), isEmpty);
    expect((await db.select(db.chats).getSingle()).lastText, '');
  });

  test('удаление последнего сообщения убирает его текст из списка чатов и счётчик', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('a', peer, 'первое')),
      api.push('message.new', api.msgJson('b', peer, 'секрет')),
    ]);
    expect((await db.select(db.chats).getSingle()).lastText, 'секрет');
    await engine.applyEvents([
      api.push('message.deleted', {'id': 'srv-b', 'chat_id': chatId, 'chat_seq': 2, 'for_all': true}),
    ]);
    final chat = await db.select(db.chats).getSingle();
    expect(chat.lastText, 'первое');
    expect(chat.unread, 1);
  });

  test('группы: меня исключили — чат и его сообщения исчезают; chat.updated меняет название', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('a', peer, 'привет')),
      api.push('chat.updated', {
        'id': chatId,
        'title': 'Новое имя',
        'about': '',
        'avatar_media': null,
        'member_count': 5,
      }),
    ]);
    var chat = await db.select(db.chats).getSingle();
    expect(chat.title, 'Новое имя');
    expect(chat.memberCount, 5);
    await engine.applyEvents([
      api.push('chat.member_left', {'chat_id': chatId, 'user_id': 'someone', 'by': peer, 'member_count': 4}),
    ]);
    chat = await db.select(db.chats).getSingle();
    expect(chat.memberCount, 4);
    await engine.applyEvents([
      api.push('chat.member_left', {'chat_id': chatId, 'user_id': me, 'by': peer, 'member_count': 3}),
    ]);
    expect(await db.select(db.chats).get(), isEmpty);
    expect(await rows(), isEmpty);
  });

  test('Очистка убирает историю и превью, последующее сообщение остаётся', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('first', peer, 'старое')),
      api.push('chat.history_cleared', {'chat_id': chatId, 'through': 1}),
    ]);
    expect(await rows(), isEmpty);
    final chat = await db.select(db.chats).getSingle();
    expect(chat.lastText, isEmpty);
    expect(chat.unread, 0);
    await engine.applyEvents([api.push('message.new', api.msgJson('second', peer, 'новое'))]);
    expect((await rows()).single.chatSeq, 2);
  });
  test('chat.deleted: группу удалили целиком — чат, сообщения и черновик исчезают', () async {
    await engine.applyEvents([api.push('message.new', api.msgJson('a', peer, 'привет'))]);
    expect(await db.select(db.chats).get(), hasLength(1));
    await engine.applyEvents([
      api.push('chat.deleted', {'chat_id': chatId, 'by_moderator': true}),
    ]);
    expect(await db.select(db.chats).get(), isEmpty);
    expect(await rows(), isEmpty);
  });

  test('настройки чата приходят с других устройств: без звука, закреп', () async {
    await engine.applyEvents([
      api.push('chat.prefs', {'chat_id': chatId, 'pinned': true, 'archived': false, 'muted_until': 99}),
    ]);
    final chat = await db.select(db.chats).getSingle();
    expect(chat.pinned, isTrue);
    expect(chat.mutedUntil, 99);
  });

  test('Позиции закреплений приходят из снимка и меняются атомарно через chat.prefs', () async {
    await engine.ensureChatCached(
      Chat.fromJson({
        'id': chatId,
        'type': 'direct',
        'me': {'pinned': true, 'pin_position': 1},
      }),
    );
    await engine.ensureChatCached(
      Chat.fromJson({
        'id': 'other',
        'type': 'group',
        'me': {'pinned': true, 'pin_position': 2},
      }),
    );
    await (db.update(db.chats)..where((c) => c.id.equals('other'))).write(const ChatsCompanion(lastAt: Value(100)));
    Future<List<String>> ids() async => (await db.watchChats(acc).first).map((c) => c.id).toList();
    expect(await ids(), [chatId, 'other']);
    await engine.applyEvents([
      api.push('chat.prefs', {
        'chat_id': chatId,
        'pinned': true,
        'pin_position': 2,
        'pin_order': ['other', chatId],
      }),
    ]);
    expect(await ids(), ['other', chatId]);
    await (db.update(db.chats)..where((c) => c.id.equals(chatId))).write(const ChatsCompanion(lastAt: Value(200)));
    expect(await ids(), ['other', chatId]);
    await engine.applyEvents([
      api.push('chat.prefs', {'chat_id': 'other', 'pinned': false, 'pin_position': 0}),
    ]);
    expect(await ids(), [chatId, 'other']);
  });

  test('presence: статус собеседника хранится в памяти движка', () async {
    await engine.handleLive(SyncEvent(seq: 0, type: 'presence', data: {'user_id': peer, 'online': true, 'at': 5}));
    expect(engine.presence[peer]?.online, isTrue);
  });

  test('голосовые: message.listened и markVoiceListened не перетираются и не шлют за свои', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('v_own', me, '')..['content'] = {'type': 'voice', 'duration': 2000}),
      api.push('message.new', api.msgJson('v_peer', peer, '')..['content'] = {'type': 'voice', 'duration': 3000}),
    ]);

    // За своё голосовое markVoiceListened запрос на сервер не уходит.
    await engine.markVoiceListened('srv-v_own');
    expect(api.listenedMessages, isEmpty);

    // Чужое голосовое помечается и отправляется на сервер ровно один раз.
    await engine.markVoiceListened('srv-v_peer');
    await engine.markVoiceListened('srv-v_peer');
    expect(api.listenedMessages, ['srv-v_peer']);

    // Событие message.listened помечает своё сообщение прослушанным, и повторный upsert это не затирает.
    await engine.applyEvents([
      api.push('message.listened', {'id': 'srv-v_own', 'chat_id': chatId, 'user_id': peer}),
      api.push(
        'message.edited',
        api.msgJson('v_own', me, '', seq: 1, revision: 1)..['content'] = {'type': 'voice', 'duration': 2000},
      ),
    ]);
    final all = {for (final m in await rows()) m.clientMsgId: m};
    expect(all['v_own']?.voiceListened, isTrue);
    expect(all['v_peer']?.voiceListened, isTrue);
  });

  test('пачка событий [message.new, chat.read] не шлёт incoming и публикует readChats', () async {
    final inc = <Message>[];
    final reads = <String>[];
    final sub1 = engine.incoming.listen(inc.add);
    final sub2 = engine.readChats.listen(reads.add);
    addTearDown(() async {
      await sub1.cancel();
      await sub2.cancel();
    });

    await engine.applyEvents([
      api.push('message.new', api.msgJson('read_in_batch', peer, 'прочитано на ПК', seq: 1)),
      api.push('chat.read', {'chat_id': chatId, 'user_id': me, 'up_to': 1}),
    ]);
    await pumpEventQueue();
    expect(inc, isEmpty);
    expect(reads, [chatId]);

    final chat = await db.select(db.chats).getSingle();
    expect(shouldShowChatNotification(chat, 1, mention: true, nowMs: 0), isFalse);
    expect(shouldShowChatNotification(chat, 2, mention: false, nowMs: 0), isTrue);
  });

  test('setActiveChat отправляет active_chat в кадрах presence при подключении и смене', () async {
    final sent = <Map<String, dynamic>>[];
    final ws = _FakeWsChannel(sent.add);
    final liveEngine = SyncEngine(
      db: db,
      api: api,
      account: const AccountInfo(
        id: acc,
        userId: me,
        username: 'me',
        domain: 'test.local',
        apiBase: 'http://x/api/v1',
        token: 't',
        deviceId: 'd',
      ),
      connect: (_, _) => ws,
    );
    liveEngine.setActiveChat(chatId);
    liveEngine.start();
    await liveEngine.states.firstWhere((s) => s == ConnState.live);
    liveEngine.setAway(false);
    liveEngine.setActiveChat('chat-2');
    liveEngine.setAway(true);
    await liveEngine.dispose();
    await ws.closeAll();

    expect(
      sent,
      containsAllInOrder([
        {
          'type': 'presence',
          'data': {'away': false, 'active_chat': chatId},
        },
        {
          'type': 'presence',
          'data': {'away': false, 'active_chat': 'chat-2'},
        },
        {
          'type': 'presence',
          'data': {'away': true, 'active_chat': ''},
        },
      ]),
    );
  });

  test('retry сохраняет forwardedFrom и hideForwardSender при анонимной пересылке', () async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            accountId: acc,
            clientMsgId: 'orig-cmid',
            id: const Value('orig-srv-1'),
            chatId: chatId,
            senderId: peer,
            sender: '@peer:test.local',
            createdAt: 1,
            content: jsonEncode({'type': 'text', 'text': 'оригинал'}),
          ),
        );
    final origRow = await (db.select(db.messages)..where((r) => r.clientMsgId.equals('orig-cmid'))).getSingle();

    api.supportedFeatures.add('message_forward');
    api.sendError = ApiException(400, 'bad_request', 'boom');
    await engine.forwardMessages(toChatId: chatId, sources: [origRow], hideSender: true);
    await engine.pumpOutbox();

    var all = await rows();
    final fwd = all.firstWhere((r) => r.clientMsgId != 'orig-cmid');
    expect(fwd.status, MsgStatus.failed);
    expect(fwd.forwardedFrom, 'orig-srv-1');
    expect(fwd.hideForwardSender, isTrue);
    expect(fwd.forwardMetaJson, isNull);

    api.sendError = null;
    await engine.retry(fwd.clientMsgId);
    await engine.pumpOutbox();

    expect(api.lastForwardedFrom, 'orig-srv-1');
    expect(api.lastHideForwardSender, isTrue);
  });

  test('пересылка с anonymousForward: сохраняет флаг в outbox, шлёт при повторе и откатывается без фичи', () async {
    expect(db.schemaVersion, greaterThanOrEqualTo(10));
    await engine.applyEvents([api.push('message.new', api.msgJson('orig-a', peer, 'оригинал', seq: 1))]);
    final orig = (await db.select(db.messages).get()).firstWhere((m) => m.clientMsgId == 'orig-a');

    api.supportedFeatures.addAll([ServerFeatures.messageForward, ServerFeatures.messageForwardAnonymous]);
    api.sendError = ApiException(400, 'bad_request', 'boom');
    await engine.forwardMessages(toChatId: chatId, sources: [orig], anonymousForward: true);
    await engine.pumpOutbox();

    final failed = (await rows()).firstWhere((m) => m.clientMsgId != 'orig-a');
    expect(failed.status, MsgStatus.failed);
    expect(failed.anonymousForward, isTrue);
    expect(failed.hideForwardSender, isFalse);

    api.sendError = null;
    await engine.retry(failed.clientMsgId);
    await engine.pumpOutbox();
    expect(api.lastAnonymousForward, isTrue);
    expect(api.lastHideForwardSender, isFalse);

    // Fallback для старого сервера: есть message_forward, но нет message_forward_anonymous.
    Map<String, dynamic>? sentBody;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.endsWith('/.well-known/burrow')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'features': [ServerFeatures.messageForward],
                },
              ),
            );
            return;
          }
          sentBody = Map<String, dynamic>.from(options.data as Map);
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: api.msgJson('srv-fb', me, 'оригинал', seq: 9)),
          );
        },
      ),
    );
    final oldApi = ApiClient(apiBase: 'http://old-forward.test/api/v1', token: 't', dio: dio);
    await oldApi.send(chatId, 'fb-1', Content.text('оригинал'), forwardedFrom: 'orig-srv-1', anonymousForward: true);
    expect(sentBody!.containsKey('anonymous_forward'), isFalse);
    expect(sentBody!['hide_forward_sender'], isTrue);
  });

  test('удалённые сообщения: не создают заглушку, монотонны и скрыты из watchMessages и shared_media', () async {
    await engine.applyEvents([
      api.push('message.new', api.msgJson('d1', peer, 'первое', seq: 1)),
      api.push('message.new', api.msgJson('d2', peer, 'второе', seq: 2)),
    ]);
    final allBefore = await rows();
    final first = allBefore.firstWhere((m) => m.clientMsgId == 'd1');
    final second = allBefore.firstWhere((m) => m.clientMsgId == 'd2');
    expect(await db.newerCount(first), 1);

    await engine.applyEvents([
      api.push('message.deleted', {'id': 'srv-d2', 'chat_id': chatId, 'chat_seq': 2, 'for_all': true}),
    ]);

    final visible = await db.watchMessages(acc, chatId).first;
    expect(visible.map((m) => m.clientMsgId), ['d1']);
    expect(await db.messageByKey(acc, second.clientMsgId), isNull);
    expect(await db.newerCount(first), 0);

    final chat = await db.select(db.chats).getSingle();
    expect(chat.lastText, 'первое');
    expect(chat.lastText, isNot('Сообщение удалено'));

    // Повторный message.new без deleted не воскрешает удалённое сообщение (монотонность).
    await engine.applyEvents([api.push('message.new', api.msgJson('d2', peer, 'воскресшее', seq: 2))]);
    final rowAfter = (await rows()).firstWhere((m) => m.clientMsgId == 'd2');
    expect(rowAfter.deleted, isTrue);
    expect((await db.watchMessages(acc, chatId).first).map((m) => m.clientMsgId), ['d1']);
  });

  test('isChatMuted(-1, now) считает бессрочный мьют активным', () {
    expect(isChatMuted(-1, 1000000), isTrue);
    expect(isChatMuted(0, 1000000), isFalse);
    expect(isChatMuted(2000000, 1000000), isTrue);
    expect(isChatMuted(500000, 1000000), isFalse);
  });

  test('IncomingSharePayload.resolve игнорирует CLI-флаги вроде --minimized', () async {
    final resolved = await const IncomingSharePayload(paths: ['--minimized', '-v', 'Текст из шаринга']).resolve();
    expect(resolved.files, isEmpty);
    expect(resolved.text, 'Текст из шаринга');
  });

  test('loadHistory обновляет превью чата, если новейшее сообщение на сервере удалено', () async {
    api.serverHistory = [
      Message.fromJson(api.msgJson('h1', peer, 'живое сообщение', seq: 1)),
      Message.fromJson({...api.msgJson('h2', peer, '', seq: 2), 'deleted': true}),
    ];
    await engine.loadHistory(chatId);
    final chat = await db.select(db.chats).getSingle();
    expect(chat.lastText, 'живое сообщение');
    final visible = await db.watchMessages(acc, chatId).first;
    expect(visible.map((m) => m.clientMsgId), ['h1']);
  });

  test('удаление и повторный message.new сохраняют очищенные attachments, reactions и hideForwardSender', () async {
    final full = {
      ...api.msgJson('x1', peer, 'вложение', seq: 1),
      'forwarded_from': 'orig-9',
      'hide_forward_sender': true,
      'reactions': {'👍': 1},
      'reacted_by': {
        '👍': [peer],
      },
      'attachments': [
        {'id': 'att-1', 'name': 'photo.jpg', 'mime': 'image/jpeg', 'size': 42},
      ],
    };
    await engine.applyEvents([api.push('message.new', full)]);
    await engine.applyEvents([
      api.push('message.deleted', {'id': 'srv-x1', 'chat_id': chatId, 'chat_seq': 1, 'for_all': true}),
    ]);
    // Повторное событие с прежней полезной нагрузкой не должно возвращать удалённые поля.
    await engine.applyEvents([api.push('message.new', full)]);

    final row = (await db.select(db.messages).get()).firstWhere((m) => m.clientMsgId == 'x1');
    expect(row.deleted, isTrue);
    expect(row.attachments, '[]');
    expect(row.reactions, '{}');
    expect(row.reactedBy, '{}');
    expect(row.hideForwardSender, isFalse);
  });
}

class _FakeWsSink extends Fake implements WebSocketSink {
  _FakeWsSink(this.onJson);

  final void Function(Map<String, dynamic>) onJson;

  @override
  void add(dynamic data) => onJson(jsonDecode(data as String) as Map<String, dynamic>);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
}

class _FakeWsChannel extends Fake implements WebSocketChannel {
  _FakeWsChannel(void Function(Map<String, dynamic>) onJson) : sink = _FakeWsSink(onJson);

  final _stream = StreamController<dynamic>();

  @override
  final WebSocketSink sink;

  @override
  Stream<dynamic> get stream => _stream.stream;

  @override
  Future<void> get ready async {}

  @override
  int? get closeCode => 1000;

  Future<void> closeAll() => _stream.close();
}
