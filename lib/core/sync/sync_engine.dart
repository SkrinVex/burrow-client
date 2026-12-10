// SyncEngine — единственный, кто пишет в локальную базу (docs/10-message-state.md).
//
// Пять правил против дублей:
// 1. Интерфейс показывает только базу.
// 2. Ключ сообщения — client_msg_id, все записи — upsert по нему.
// 3. Один писатель: ответ на POST, событие из WebSocket и страница /sync идут
//    через одни и те же функции под одним замком.
// 4. Статус только растёт, правка применяется только с большей ревизией.
// 5. События применяются строго по seq; дыра — догружаем через /sync.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../db/database.dart';

/// DISCONNECTED → CONNECTING → SYNCING → LIVE (машина состояний из docs/10).
enum ConnState { disconnected, connecting, syncing, live }

/// Код закрытия WebSocket: сеанс этого устройства завершён — нужен вход заново.
const closeSessionRevoked = 4001;

typedef WsConnect = WebSocketChannel Function(Uri uri, Map<String, String> headers);

class AccountInfo {
  const AccountInfo({
    required this.id,
    required this.userId,
    required this.username,
    required this.domain,
    required this.apiBase,
    required this.token,
    required this.deviceId,
  });

  final String id;
  final String userId;
  final String username;
  final String domain;
  final String apiBase;
  final String token;
  final String deviceId;
}

class SyncEngine {
  SyncEngine({
    required this.db,
    required this.api,
    required this.account,
    WsConnect? connect,
    Random? random,
    this.onSessionRevoked,
  }) : _connect = connect ?? _defaultConnect,
       _random = random ?? Random();

  final AppDatabase db;
  final BurrowApi api;
  final AccountInfo account;
  final WsConnect _connect;
  final Random _random;
  final void Function()? onSessionRevoked;

  final _lock = Lock();
  final _uuid = const Uuid();

  final _state = StreamController<ConnState>.broadcast();
  ConnState _current = ConnState.disconnected;
  Stream<ConnState> get states => _state.stream;
  ConnState get state => _current;

  /// Летучие события: typing, presence. В базу не пишутся.
  final _ephemeral = StreamController<SyncEvent>.broadcast();

  /// Новые чужие сообщения, которых я ещё не видел: для системных уведомлений.
  Stream<Message> get incoming => _incoming.stream;
  final _incoming = StreamController<Message>.broadcast();
  Stream<SyncEvent> get ephemeral => _ephemeral.stream;

  bool _running = false;
  WebSocketChannel? _ws;
  Completer<void>? _wakeUp;
  int _attempt = 0;
  DateTime _lastTyping = DateTime.fromMillisecondsSinceEpoch(0);

  String get _acc => account.id;

  // ───────────────────────── соединение ─────────────────────────

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_loop());
  }

  Future<void> stop() async {
    _running = false;
    if (_wakeUp != null && !_wakeUp!.isCompleted) _wakeUp!.complete();
    await _ws?.sink.close();
    _setState(ConnState.disconnected);
  }

  /// Сеть вернулась или приложение открыли — подключаемся сразу, без паузы.
  void reconnectNow() {
    _attempt = 0;
    if (_wakeUp != null && !_wakeUp!.isCompleted) _wakeUp!.complete();
  }

  void _setState(ConnState s) {
    _current = s;
    if (!_state.isClosed) _state.add(s);
  }

  Future<void> _loop() async {
    while (_running) {
      _setState(ConnState.connecting);
      int? closeCode;
      try {
        _setState(ConnState.syncing);
        await ensureAccount();
        // Первый вход на этом устройстве: список чатов целиком (в журнале нет,
        // например, «Избранного», созданного при регистрации), дальше — журнал с нуля.
        if (await _lastSeq() == 0) await _refreshChats();
        await catchUp();
        unawaited(pumpOutbox());
        final since = await _lastSeq();
        final uri = Uri.parse(account.apiBase.replaceFirst(RegExp('^http'), 'ws'))
            .replace(path: '${Uri.parse(account.apiBase).path}/ws', queryParameters: {'since': '$since'});
        final ws = _connect(uri, {'Authorization': 'Bearer ${account.token}'});
        _ws = ws;
        await ws.ready;
        _setState(ConnState.live);
        _attempt = 0;
        await for (final raw in ws.stream) {
          final SyncEvent ev;
          try {
            ev = SyncEvent.fromJson(jsonDecode(raw as String) as Map<String, dynamic>);
          } catch (err) {
            debugPrint('ws: bad frame: $err');
            continue; // битый кадр — не повод рвать соединение
          }
          await handleLive(ev);
        }
        closeCode = ws.closeCode;
      } catch (_) {
        // Сеть, таймаут, сервер перезапускается — просто переподключимся.
      }
      _ws = null;
      _setState(ConnState.disconnected);
      if (closeCode == closeSessionRevoked) {
        _running = false;
        onSessionRevoked?.call();
        return;
      }
      if (!_running) return;
      await _sleep(backoff(_attempt++));
    }
  }

  // Android, Windows, Linux — dart:io: токен в заголовке, свой пинг каждые 25 с
  // (нет понга — сокет считается мёртвым, и цикл переподключается).
  static WebSocketChannel _defaultConnect(Uri uri, Map<String, String> headers) =>
      IOWebSocketChannel.connect(uri, headers: headers, pingInterval: const Duration(seconds: 25));

  /// 1 с, 2 с, 4 с … до 30 с, ±20 %, чтобы клиенты не ломились на сервер разом.
  Duration backoff(int attempt) {
    final base = min(30.0, pow(2, attempt).toDouble());
    return Duration(milliseconds: (base * 1000 * (0.8 + 0.4 * _random.nextDouble())).round());
  }

  Future<void> _sleep(Duration d) {
    final c = _wakeUp = Completer<void>();
    final t = Timer(d, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future.whenComplete(t.cancel);
  }

  /// «Печатает…»: не чаще раза в 3 секунды.
  void sendTyping(String chatId) {
    final now = DateTime.now();
    if (_current != ConnState.live || now.difference(_lastTyping).inSeconds < 3) return;
    _lastTyping = now;
    _ws?.sink.add(
      jsonEncode({
        'type': 'typing',
        'data': {'chat_id': chatId},
      }),
    );
  }

  // ───────────────────────── журнал событий ─────────────────────────

  final _buffer = <int, SyncEvent>{};

  Future<int> _lastSeq() async =>
      (await (db.select(db.accounts)..where((a) => a.id.equals(_acc))).getSingleOrNull())?.lastSeq ?? 0;

  /// Догнать журнал через /sync (SYNCING). Сеть — вне замка, запись — под ним.
  Future<void> catchUp() async {
    while (true) {
      final page = await api.sync(await _lastSeq());
      if (page.reset) {
        await _reset(page.nextSince);
        return;
      }
      await _lock.synchronized(
        () => db.transaction(() async {
          for (final e in page.events) {
            await _applyInTx(e);
          }
        }),
      );
      if (!page.hasMore) break;
    }
    // Живые события, пришедшие во время догрузки, — применяем по порядку.
    await _lock.synchronized(
      () => db.transaction(() async {
        final keys = _buffer.keys.toList()..sort();
        for (final k in keys) {
          await _applyInTx(_buffer.remove(k)!);
        }
      }),
    );
  }

  /// Событие из WebSocket. Летучие — наружу, остальные — строго по seq.
  Future<void> handleLive(SyncEvent e) async {
    if (e.type == 'sync.reset') {
      await _reset(e.seq);
      return;
    }
    if (e.seq == 0) {
      _ephemeral.add(e);
      return;
    }
    final gap = await _lock.synchronized(() async {
      final last = await _lastSeq();
      if (e.seq <= last) return false; // уже применено — пропускаем
      if (e.seq > last + 1) {
        _buffer[e.seq] = e; // дыра: что-то пропустили
        return true;
      }
      await db.transaction(() => _applyInTx(e));
      return false;
    });
    if (gap) await catchUp();
  }

  /// Применение событий — для тестов и для /sync.
  Future<void> applyEvents(List<SyncEvent> events) => _lock.synchronized(
    () => db.transaction(() async {
      for (final e in events) {
        await _applyInTx(e);
      }
    }),
  );

  Future<void> _applyInTx(SyncEvent e) async {
    final last = await _lastSeq();
    if (e.seq <= last) return;
    try {
      await _apply(e);
    } catch (err) {
      // Событие, которое не удалось разобрать (сервер новее или данные битые),
      // не должно останавливать синхронизацию: пропускаем его, seq двигаем.
      debugPrint('sync: skip event ${e.seq} ${e.type}: $err');
    }
    await (db.update(db.accounts)..where((a) => a.id.equals(_acc))).write(AccountsCompanion(lastSeq: Value(e.seq)));
  }

  Future<void> _apply(SyncEvent e) async {
    switch (e.type) {
      case 'message.new':
      case 'message.edited':
        await _upsertMessage(Message.fromJson(e.data), fromEvent: e.type == 'message.new');
      case 'message.deleted':
        await _deleteMessage(e.data);
      case 'message.reactions':
        await (db.update(
          db.messages,
        )..where((m) => m.accountId.equals(_acc) & m.id.equals(e.data['id'] as String))).write(
          MessagesCompanion(
            reactions: Value(jsonEncode(e.data['reactions'] ?? {})),
            reactedBy: Value(jsonEncode(parseReactedBy(e.data['reacted_by']))),
          ),
        );
      case 'chat.new':
      case 'chat.updated':
        await _upsertChat(Chat.fromJson(e.data));
      case 'chat.read':
        await _myRead(e.data['chat_id'] as String, (e.data['up_to'] as num).toInt());
      case 'chat.read_receipt':
        await _peerRead(e.data['chat_id'] as String, (e.data['up_to'] as num).toInt());
      case 'user.updated':
        final u = User.fromJson(e.data);
        await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.peerId.equals(u.id))).write(
          ChatsCompanion(peerName: Value(u.title), peerAddress: Value(u.address)),
        );
      case 'session.revoked':
        if (e.data['session_id'] == account.deviceId) onSessionRevoked?.call();
      default:
      // Неизвестное событие от более нового сервера — пропускаем, но seq двигаем.
    }
  }

  /// Строка аккаунта должна быть в базе: сессия живёт в защищённом хранилище и может
  /// пережить базу (данные приложения очистили). Без строки last_seq не сохраняется.
  Future<void> ensureAccount() => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          id: _acc,
          userId: account.userId,
          username: account.username,
          domain: account.domain,
          apiBase: account.apiBase,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  @visibleForTesting
  Future<void> refreshChatsForTest() => _refreshChats();

  Future<void> _refreshChats() async {
    final chats = await api.chats();
    await _lock.synchronized(
      () => db.transaction(() async {
        for (final c in chats) {
          await _upsertChat(c);
        }
      }),
    );
  }

  Future<void> _reset(int seq) async {
    final chats = await api.chats();
    await _lock.synchronized(
      () => db.transaction(() async {
        for (final c in chats) {
          await _upsertChat(c);
        }
        _buffer.removeWhere((k, _) => k <= seq);
        await (db.update(db.accounts)..where((a) => a.id.equals(_acc))).write(AccountsCompanion(lastSeq: Value(seq)));
      }),
    );
  }

  // ───────────────────────── сообщения ─────────────────────────

  /// Главная функция: одна для ответа на POST, события и истории.
  Future<void> _upsertMessage(Message m, {bool fromEvent = false}) async {
    final existing = await (db.select(
      db.messages,
    )..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(m.clientMsgId))).getSingleOrNull();

    // Правило 4: опоздавшая старая версия не перетирает новую.
    final stale = existing != null && existing.chatSeq != null && existing.revision > m.revision;
    final status = max(existing?.status ?? MsgStatus.sent, MsgStatus.sent);

    await db
        .into(db.messages)
        .insertOnConflictUpdate(
          MessagesCompanion.insert(
            accountId: _acc,
            clientMsgId: m.clientMsgId,
            id: Value(m.id),
            chatId: m.chatId,
            chatSeq: Value(m.chatSeq),
            senderId: m.senderId,
            sender: m.sender,
            createdAt: m.createdAt,
            editedAt: Value(stale ? existing.editedAt : m.editedAt),
            revision: Value(stale ? existing.revision : m.revision),
            deleted: Value(stale ? existing.deleted : m.deleted),
            content: stale ? existing.content : jsonEncode(m.content.toJson()),
            reactions: Value(jsonEncode(m.reactions)),
            status: Value(status),
            replyTo: Value(m.replyTo),
            reactedBy: Value(jsonEncode(m.reactedBy)),
            attachments: Value(jsonEncode([for (final a in m.attachments) a.toJson()])),
          ),
        );

    // Отправлено — из очереди убираем (на случай, если эхо пришло раньше ответа на POST).
    await (db.delete(db.outbox)..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(m.clientMsgId))).go();

    var chat = await _chat(m.chatId);
    if (chat == null) {
      // Чат, о котором мы не знаем (например, после reset) — заглушка, детали догрузятся.
      await db.into(db.chats).insert(ChatsCompanion.insert(accountId: _acc, id: m.chatId, type: 'group'));
      chat = await _chat(m.chatId);
    }
    // Новое для меня — только то, что дальше последнего известного номера в чате:
    // повторная доставка и проигрывание журнала после загрузки списка не считаются дважды.
    final isNewForMe =
        fromEvent &&
        !m.deleted &&
        m.senderId != account.userId &&
        m.chatSeq > chat!.lastChatSeq &&
        m.chatSeq > chat.readUpTo;
    final mentionsMe = m.content.entities.any((e) => e.type == 'mention' && e.userId == account.userId);
    final latest = m.chatSeq >= chat!.lastChatSeq;
    await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(m.chatId))).write(
      ChatsCompanion(
        lastChatSeq: Value(max(chat.lastChatSeq, m.chatSeq)),
        lastText: latest ? Value(_preview(m)) : const Value.absent(),
        lastAt: latest ? Value(m.createdAt) : const Value.absent(),
        unread: isNewForMe ? Value(chat.unread + 1) : const Value.absent(),
        unreadMentions: isNewForMe && mentionsMe ? Value(chat.unreadMentions + 1) : const Value.absent(),
      ),
    );
    if (isNewForMe && !_incoming.isClosed) _incoming.add(m);
    // Собеседник написал = он прочитал всё до своего сообщения (сервер считает так же,
    // но отдельного chat.read_receipt не шлёт, чтобы не удваивать журнал).
    if (m.senderId != account.userId && chat.type != 'channel') await _peerRead(m.chatId, m.chatSeq - 1);
    // Своё сообщение = всё до него прочитано (так же считает сервер).
    if (m.senderId == account.userId && m.chatSeq > chat.readUpTo) await _myRead(m.chatId, m.chatSeq);
  }

  static String _preview(Message m) => m.deleted ? 'Сообщение удалено' : previewOf(m.content, m.attachments);

  /// Строка для списка чатов: текст или подпись, иначе — что за вложение.
  static String previewOf(Content c, List<Attachment> atts) {
    final text = c.text.replaceAll('\n', ' ').trim();
    if (c.type == 'text') return text;
    if (c.type == 'voice') return 'Голосовое сообщение';
    if (c.type == 'sticker') return 'Стикер';
    final kind = atts.isEmpty
        ? 'Файл'
        : atts.every((a) => a.isImage)
        ? (atts.length == 1 ? 'Фото' : 'Фото: ${atts.length}')
        : atts.every((a) => a.isVideo)
        ? 'Видео'
        : (atts.length == 1
              ? atts.first.name.isEmpty
                    ? 'Файл'
                    : atts.first.name
              : 'Файлы: ${atts.length}');
    return text.isEmpty ? kind : '$kind · $text';
  }

  Future<ChatRow?> _chat(String id) =>
      (db.select(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(id))).getSingleOrNull();

  Future<void> _deleteMessage(Map<String, dynamic> d) async {
    final where = db.messages.accountId.equals(_acc) & db.messages.id.equals(d['id'] as String);
    if (d['for_all'] == true) {
      await (db.update(db.messages)..where((_) => where)).write(
        MessagesCompanion(
          deleted: const Value(true),
          content: Value(jsonEncode(Content(type: 'system').toJson())),
        ),
      );
    } else {
      await (db.delete(db.messages)..where((_) => where)).go();
    }
  }

  Future<void> _upsertChat(Chat c) async {
    await db
        .into(db.chats)
        .insert(
          ChatsCompanion.insert(
            accountId: _acc,
            id: c.id,
            type: c.type,
            title: Value(c.title),
            peerId: Value(c.peer?.id),
            peerAddress: Value(c.peer?.address),
            peerName: Value(c.peer?.title),
            lastChatSeq: Value(c.lastChatSeq),
            readUpTo: Value(c.readUpTo),
            unread: Value(c.unread),
            unreadMentions: Value(c.unreadMentions),
            pinned: Value(c.pinned),
            role: Value(c.role),
            lastAt: Value(c.createdAt),
          ),
          // Снимок чата из журнала может быть старше того, что уже есть: «прочитано»
          // и последний номер только растут, счётчики берём только из свежего снимка.
          onConflict: DoUpdate(
            (old) => ChatsCompanion.custom(
              type: Constant(c.type),
              title: Constant(c.title),
              peerId: Constant(c.peer?.id),
              peerAddress: Constant(c.peer?.address),
              peerName: Constant(c.peer?.title),
              lastChatSeq: CustomExpression('max(last_chat_seq, ${c.lastChatSeq})'),
              readUpTo: CustomExpression('max(read_up_to, ${c.readUpTo})'),
              unread: CustomExpression('CASE WHEN ${c.lastChatSeq} >= last_chat_seq THEN ${c.unread} ELSE unread END'),
              unreadMentions: CustomExpression(
                'CASE WHEN ${c.lastChatSeq} >= last_chat_seq THEN ${c.unreadMentions} ELSE unread_mentions END',
              ),
              pinned: Constant(c.pinned),
              role: Constant(c.role),
            ),
          ),
        );
  }

  Future<void> _myRead(String chatId, int upTo) async {
    final chat = await _chat(chatId);
    if (chat == null || upTo <= chat.readUpTo) return;
    final left =
        await (db.selectOnly(db.messages)
              ..addColumns([db.messages.clientMsgId.count()])
              ..where(
                db.messages.accountId.equals(_acc) &
                    db.messages.chatId.equals(chatId) &
                    db.messages.chatSeq.isBiggerThanValue(upTo) &
                    db.messages.senderId.equals(account.userId).not(),
              ))
            .map((r) => r.read(db.messages.clientMsgId.count()) ?? 0)
            .getSingle();
    await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
      ChatsCompanion(
        readUpTo: Value(upTo),
        unread: Value(min(chat.unread, left)),
        unreadMentions: left == 0 ? const Value(0) : const Value.absent(),
      ),
    );
  }

  Future<void> _peerRead(String chatId, int upTo) async {
    await db.customUpdate(
      'UPDATE chats SET peer_read_up_to = max(peer_read_up_to, ?) WHERE account_id = ? AND id = ?',
      variables: [Variable.withInt(upTo), Variable.withString(_acc), Variable.withString(chatId)],
      updates: {db.chats},
    );
  }

  // ───────────────────────── действия пользователя ─────────────────────────

  /// Отправить текст. Сообщение и задача в очереди пишутся одной транзакцией —
  /// после этого его не потерять, даже если приложение убьют.
  Future<String> sendText(String chatId, String text, {String? replyTo}) =>
      _sendContent(chatId, Content.text(text), const [], replyTo: replyTo);

  /// Отправить уже загруженные на сервер файлы (см. ApiClient.upload) с подписью.
  Future<String> sendMedia(String chatId, List<Attachment> files, {String caption = '', String? replyTo}) =>
      _sendContent(
        chatId,
        Content(type: 'media', text: caption, media: [for (final f in files) f.id]),
        files,
        replyTo: replyTo,
      );

  Future<String> _sendContent(String chatId, Content c, List<Attachment> files, {String? replyTo}) async {
    final clientMsgId = _uuid.v7();
    final content = jsonEncode(c.toJson());
    final now = DateTime.now().millisecondsSinceEpoch;
    await _lock.synchronized(
      () => db.transaction(() async {
        await db
            .into(db.messages)
            .insert(
              MessagesCompanion.insert(
                accountId: _acc,
                clientMsgId: clientMsgId,
                chatId: chatId,
                senderId: account.userId,
                sender: '@${account.username}:${account.domain}',
                createdAt: now,
                content: content,
                status: const Value(MsgStatus.sending),
                replyTo: Value(replyTo),
                attachments: Value(jsonEncode([for (final f in files) f.toJson()])),
              ),
            );
        await db
            .into(db.outbox)
            .insert(
              OutboxCompanion.insert(
                accountId: _acc,
                clientMsgId: clientMsgId,
                chatId: chatId,
                content: content,
                replyTo: Value(replyTo),
              ),
            );
        await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
          ChatsCompanion(lastText: Value(previewOf(c, files)), lastAt: Value(now)),
        );
      }),
    );
    unawaited(pumpOutbox());
    return clientMsgId;
  }

  /// Повтор после FAILED — с тем же client_msg_id.
  Future<void> retry(String clientMsgId) async {
    await _lock.synchronized(() async {
      final m = await (db.select(
        db.messages,
      )..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(clientMsgId))).getSingleOrNull();
      if (m == null || m.status != MsgStatus.failed) return;
      await db.transaction(() async {
        await (db.update(db.messages)..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(clientMsgId)))
            .write(const MessagesCompanion(status: Value(MsgStatus.sending)));
        await db
            .into(db.outbox)
            .insertOnConflictUpdate(
              OutboxCompanion.insert(
                accountId: _acc,
                clientMsgId: clientMsgId,
                chatId: m.chatId,
                content: m.content,
                replyTo: Value(m.replyTo),
              ),
            );
      });
    });
    unawaited(pumpOutbox());
  }

  static const maxAttempts = 8;

  /// Досылка очереди. Одновременно работает только один насос; повторный вызов
  /// ждёт текущий и просит его пройти очередь ещё раз — новое сообщение не застрянет.
  Future<void> pumpOutbox() {
    _pumpAgain = true;
    return _pump ??= _pumpLoop().whenComplete(() => _pump = null);
  }

  Future<void>? _pump;
  bool _pumpAgain = false;

  Future<void> _pumpLoop() async {
    while (_pumpAgain) {
      _pumpAgain = false;
      await _pumpOnce();
    }
  }

  Future<void> _pumpOnce() async {
    {
      while (true) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final next =
            await (db.select(db.outbox)
                  ..where((o) => o.accountId.equals(_acc) & o.nextAttemptAt.isSmallerOrEqualValue(now))
                  ..orderBy([(o) => OrderingTerm.asc(o.clientMsgId)])
                  ..limit(1))
                .getSingleOrNull();
        if (next == null) return;
        try {
          final m = await api.send(
            next.chatId,
            next.clientMsgId,
            Content.fromJson(jsonDecode(next.content) as Map<String, dynamic>),
            replyTo: next.replyTo,
          );
          await _lock.synchronized(() => db.transaction(() => _upsertMessage(m)));
        } catch (err) {
          // Любая ошибка, кроме явного отказа сервера, считается временной:
          // сообщение остаётся в очереди и уйдёт позже.
          final e = err is ApiException ? err : ApiException.network();
          final attempts = next.attempts + 1;
          await _lock.synchronized(
            () => db.transaction(() async {
              if (e.isPermanent || attempts >= maxAttempts) {
                await (db.delete(
                  db.outbox,
                )..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(next.clientMsgId))).go();
                await (db.update(db.messages)..where(
                      (r) =>
                          r.accountId.equals(_acc) &
                          r.clientMsgId.equals(next.clientMsgId) &
                          r.status.equals(MsgStatus.sending),
                    ))
                    .write(const MessagesCompanion(status: Value(MsgStatus.failed)));
              } else {
                await (db.update(
                  db.outbox,
                )..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(next.clientMsgId))).write(
                  OutboxCompanion(
                    attempts: Value(attempts),
                    nextAttemptAt: Value(DateTime.now().add(backoff(attempts)).millisecondsSinceEpoch),
                  ),
                );
              }
            }),
          );
          if (!e.isPermanent) return; // нет сети — подождём переподключения
        }
      }
    }
  }

  /// Правка, удаление и реакции — сразу на сервер; база обновится по событию,
  /// а ответ сервера применяем тут же, чтобы не ждать WebSocket.
  Future<void> edit(String messageId, String text) async {
    final m = await api.edit(messageId, text);
    await _lock.synchronized(() => db.transaction(() => _upsertMessage(m)));
  }

  Future<void> deleteMessage(String messageId, {required bool forAll}) async {
    await api.deleteMessage(messageId, forAll: forAll);
    await _lock.synchronized(() => db.transaction(() => _deleteMessage({'id': messageId, 'for_all': forAll})));
  }

  Future<void> react(String messageId, String emoji, {required bool on}) async {
    final m = await api.react(messageId, emoji, on: on);
    await (db.update(db.messages)..where((r) => r.accountId.equals(_acc) & r.id.equals(messageId))).write(
      MessagesCompanion(reactions: Value(jsonEncode(m.reactions)), reactedBy: Value(jsonEncode(m.reactedBy))),
    );
  }

  /// Догрузить историю чата (вверх по ленте).
  Future<int> loadHistory(String chatId, {int? before}) async {
    final list = await api.history(chatId, before: before);
    await _lock.synchronized(
      () => db.transaction(() async {
        for (final m in list) {
          await _upsertMessage(m);
        }
      }),
    );
    return list.length;
  }

  Future<void> markRead(String chatId, int upTo) async {
    await _lock.synchronized(() => db.transaction(() => _myRead(chatId, upTo)));
    try {
      await api.markRead(chatId, upTo);
    } on ApiException {
      // Не критично: в следующий раз отметим снова.
    }
  }

  Future<void> dispose() async {
    await stop();
    await _state.close();
    await _ephemeral.close();
    await _incoming.close();
  }
}
