// Локальная база — единственный источник правды для интерфейса (docs/10-message-state.md).
// Экран читает отсюда Stream'ы; писать сюда может только SyncEngine.
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

/// Статус своего сообщения. Только растёт (кроме повтора после FAILED).
/// «Прочитано» не хранится в сообщении: оно вычисляется из peer_read_up_to чата.
abstract final class MsgStatus {
  static const failed = -1;
  static const sending = 0;
  static const sent = 1;
}

@DataClassName('AccountRow')
class Accounts extends Table {
  TextColumn get id => text()(); // username:domain
  TextColumn get userId => text()();
  TextColumn get username => text()();
  TextColumn get domain => text()();
  TextColumn get apiBase => text()();
  IntColumn get lastSeq => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ChatRow')
class Chats extends Table {
  TextColumn get accountId => text()();
  TextColumn get id => text()();
  TextColumn get type => text()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get peerId => text().nullable()();
  TextColumn get peerAddress => text().nullable()();
  TextColumn get peerName => text().nullable()();
  IntColumn get lastChatSeq => integer().withDefault(const Constant(0))();
  IntColumn get readUpTo => integer().withDefault(const Constant(0))();
  IntColumn get peerReadUpTo => integer().withDefault(const Constant(0))();
  IntColumn get unread => integer().withDefault(const Constant(0))();
  IntColumn get unreadMentions => integer().withDefault(const Constant(0))();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get role => text().withDefault(const Constant('member'))();
  TextColumn get lastText => text().withDefault(const Constant(''))();
  IntColumn get lastAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {accountId, id};
}

@DataClassName('MessageRow')
class Messages extends Table {
  TextColumn get accountId => text()();
  // Ключ — client_msg_id: эхо по WebSocket, ответ на POST и повторная доставка
  // превращаются в обновление одной строки (правило 2).
  TextColumn get clientMsgId => text()();
  TextColumn get id => text().nullable()(); // выдаёт сервер
  TextColumn get chatId => text()();
  IntColumn get chatSeq => integer().nullable()(); // нет, пока не отправлено
  TextColumn get senderId => text()();
  TextColumn get sender => text()();
  IntColumn get createdAt => integer()();
  IntColumn get editedAt => integer().nullable()();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get content => text()(); // JSON
  TextColumn get reactions => text().withDefault(const Constant('{}'))(); // JSON
  IntColumn get status => integer().withDefault(const Constant(MsgStatus.sent))();

  @override
  Set<Column> get primaryKey => {accountId, clientMsgId};
}

/// Очередь отправки: переживает обрыв сети и убийство приложения.
@DataClassName('OutboxRow')
class Outbox extends Table {
  TextColumn get accountId => text()();
  TextColumn get clientMsgId => text()();
  TextColumn get chatId => text()();
  TextColumn get content => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get nextAttemptAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {accountId, clientMsgId};
}

@DriftDatabase(tables: [Accounts, Chats, Messages, Outbox])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(
        executor ??
            // Папка данных приложения, а не «Документы»: на Linux её может не быть,
            // и пользователю там база не нужна.
            driftDatabase(
              name: 'burrow',
              native: const DriftNativeOptions(databaseDirectory: getApplicationSupportDirectory),
            ),
      );

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('CREATE INDEX IF NOT EXISTS messages_chat ON messages(account_id, chat_id, chat_seq)');
    },
  );

  /// Чаты: закреплённые, потом свежие.
  Stream<List<ChatRow>> watchChats(String accountId) =>
      (select(chats)
            ..where((c) => c.accountId.equals(accountId))
            ..orderBy([(c) => OrderingTerm.desc(c.pinned), (c) => OrderingTerm.desc(c.lastAt)]))
          .watch();

  Stream<ChatRow?> watchChat(String accountId, String chatId) =>
      (select(chats)..where((c) => c.accountId.equals(accountId) & c.id.equals(chatId))).watchSingleOrNull();

  /// Сообщения чата по chat_seq; неотправленные (без chat_seq) — в конце по локальному времени.
  Stream<List<MessageRow>> watchMessages(String accountId, String chatId) =>
      (select(messages)
            ..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId))
            ..orderBy([
              (m) => OrderingTerm(expression: m.chatSeq.isNull()),
              (m) => OrderingTerm.asc(m.chatSeq),
              (m) => OrderingTerm.asc(m.createdAt),
            ]))
          .watch();
}
