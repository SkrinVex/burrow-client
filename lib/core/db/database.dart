// Локальная база — единственный источник правды для интерфейса (docs/10-message-state.md).
// Экран читает отсюда Stream'ы; писать сюда может только SyncEngine.
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';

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
  IntColumn get pinPosition => integer().nullable()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get role => text().withDefault(const Constant('member'))();
  TextColumn get lastText => text().withDefault(const Constant(''))();
  IntColumn get lastAt => integer().withDefault(const Constant(0))();
  // v5: группы, аватарки, настройки чата.
  TextColumn get about => text().withDefault(const Constant(''))();
  TextColumn get avatarMedia => text().nullable()();
  TextColumn get peerAvatar => text().nullable()();
  IntColumn get memberCount => integer().withDefault(const Constant(0))();
  IntColumn get mutedUntil => integer().withDefault(const Constant(0))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  // Своё последнее сообщение — для галочек в списке чатов.
  TextColumn get lastSenderId => text().nullable()();
  // v9: тег и делегированные права текущего пользователя в чате.
  TextColumn get myTag => text().withDefault(const Constant(''))();
  TextColumn get myTagColor => text().withDefault(const Constant(''))();
  TextColumn get myPrivilegesJson => text().withDefault(const Constant('[]'))();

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
  TextColumn get replyTo => text().nullable()(); // id сообщения, на которое это ответ
  TextColumn get reactedBy => text().withDefault(const Constant('{}'))(); // JSON: эмодзи → [user_id]
  TextColumn get attachments => text().withDefault(const Constant('[]'))(); // JSON: [{id, mime, size, name}]
  // v5: почему не отправилось (текст от сервера) — показываем под сообщением.
  TextColumn get error => text().nullable()();
  // v8: прослушано ли голосовое получателем (или мной для чужих).
  BoolColumn get voiceListened => boolean().withDefault(const Constant(false))();
  // v9: атрибуция пересланного сообщения (forwarded_from, forward_info) и скрытие автора до отправки.
  TextColumn get forwardedFrom => text().nullable()();
  TextColumn get forwardMetaJson => text().nullable()();
  BoolColumn get hideForwardSender => boolean().withDefault(const Constant(false))();
  // v10: анонимная пересылка (плашка «Переслано» без имени автора).
  BoolColumn get anonymousForward => boolean().withDefault(const Constant(false))();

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
  TextColumn get replyTo => text().nullable()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get nextAttemptAt => integer().withDefault(const Constant(0))();
  // v9: пересылка в очереди отправки.
  TextColumn get forwardedFrom => text().nullable()();
  BoolColumn get hideForwardSender => boolean().withDefault(const Constant(false))();
  // v10: анонимная пересылка в очереди.
  BoolColumn get anonymousForward => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {accountId, clientMsgId};
}

/// Черновик: недописанное сообщение в чате. Живёт только на этом устройстве
/// и переживает перезапуск приложения.
class Drafts extends Table {
  TextColumn get accountId => text()();
  TextColumn get chatId => text()();
  TextColumn get body => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {accountId, chatId};
}

/// Профили людей, которых уже видели: чтобы профиль, имена в группах и аватарки
/// показывались без сети. data — профиль как его отдал сервер (JSON).
@DataClassName('KnownUserRow')
class KnownUsers extends Table {
  TextColumn get accountId => text()();
  TextColumn get id => text()();
  TextColumn get address => text()();
  TextColumn get username => text()();
  TextColumn get data => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {accountId, id};
}

/// Участники групп и каналов (последний известный состав).
@DataClassName('ChatMemberRow')
class ChatMembers extends Table {
  TextColumn get accountId => text()();
  TextColumn get chatId => text()();
  TextColumn get userId => text()();
  TextColumn get role => text().withDefault(const Constant('member'))();
  // v9: тег, цвет и делегированные права участника.
  TextColumn get tag => text().withDefault(const Constant(''))();
  TextColumn get tagColor => text().withDefault(const Constant(''))();
  TextColumn get privilegesJson => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {accountId, chatId, userId};
}

@DriftDatabase(tables: [Accounts, Chats, Messages, Outbox, Drafts, KnownUsers, ChatMembers])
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
  int get schemaVersion => 13;

  Future<void> _createPersonalCache() => customStatement(
    'CREATE TABLE IF NOT EXISTS personal_cache(account_id TEXT PRIMARY KEY, owner TEXT NOT NULL, data TEXT NOT NULL)',
  );

  Future<List<PersonalUser>?> personalCache(String account, String owner) async {
    final row = await customSelect(
      'SELECT data FROM personal_cache WHERE account_id=? AND owner=?',
      variables: [Variable.withString(account), Variable.withString(owner)],
    ).getSingleOrNull();
    if (row == null) return null;
    return [
      for (final item in jsonDecode(row.read<String>('data')) as List)
        PersonalUser.fromJson(item as Map<String, dynamic>),
    ];
  }

  Future<void> cachePersonal(String account, String owner, List<PersonalUser> people) => customStatement(
    'INSERT OR REPLACE INTO personal_cache(account_id,owner,data) SELECT id,user_id,? FROM accounts WHERE id=? AND user_id=?',
    [jsonEncode(people), account, owner],
  );

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createPersonalCache();
      await customStatement('CREATE INDEX IF NOT EXISTS messages_chat ON messages(account_id, chat_id, chat_seq)');
      await customStatement('CREATE INDEX IF NOT EXISTS messages_id ON messages(account_id, id)');
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(messages, messages.replyTo);
        await m.addColumn(outbox, outbox.replyTo);
        // Аккаунты в старом формате id (имя@домен) — сироты: текущий формат имя:домен.
        for (final t in ['messages', 'outbox', 'chats']) {
          await customStatement("DELETE FROM $t WHERE account_id LIKE '%@%'");
        }
        await customStatement("DELETE FROM accounts WHERE id LIKE '%@%'");
      }
      if (from < 3) await m.addColumn(messages, messages.reactedBy);
      if (from < 4) await m.addColumn(messages, messages.attachments);
      if (from < 5) {
        for (final c in [
          chats.about,
          chats.avatarMedia,
          chats.peerAvatar,
          chats.memberCount,
          chats.mutedUntil,
          chats.archived,
          chats.lastSenderId,
        ]) {
          await m.addColumn(chats, c);
        }
        await m.addColumn(messages, messages.error);
      }
      if (from < 6) await m.createTable(drafts);
      if (from < 7) {
        await m.createTable(knownUsers);
        await m.createTable(chatMembers);
      }
      if (from < 8) await m.addColumn(messages, messages.voiceListened);
      if (from < 9) {
        for (final c in [chats.myTag, chats.myTagColor, chats.myPrivilegesJson]) {
          await m.addColumn(chats, c);
        }
        await m.addColumn(messages, messages.forwardedFrom);
        await m.addColumn(messages, messages.forwardMetaJson);
        await m.addColumn(messages, messages.hideForwardSender);
        await m.addColumn(outbox, outbox.forwardedFrom);
        await m.addColumn(outbox, outbox.hideForwardSender);
        for (final c in [chatMembers.tag, chatMembers.tagColor, chatMembers.privilegesJson]) {
          await m.addColumn(chatMembers, c);
        }
      }
      if (from < 10) {
        await m.addColumn(messages, messages.anonymousForward);
        await m.addColumn(outbox, outbox.anonymousForward);
        await customStatement(
          "UPDATE chats SET last_text = '', last_sender_id = NULL WHERE last_text = 'Сообщение удалено'",
        );
      }
      if (from < 13) await _createPersonalCache();
      if (from < 12) await m.addColumn(chats, chats.pinPosition);
      if (from < 11) {
        await customStatement('CREATE INDEX IF NOT EXISTS messages_id ON messages(account_id, id)');
      }
    },
  );

  /// Удалить всё, что относится к аккаунту: после выхода на устройстве не
  /// должно остаться чужой переписки.
  Future<void> wipeAccount(String accountId) => transaction(() async {
    await (delete(messages)..where((m) => m.accountId.equals(accountId))).go();
    await (delete(outbox)..where((o) => o.accountId.equals(accountId))).go();
    await (delete(chats)..where((c) => c.accountId.equals(accountId))).go();
    await (delete(drafts)..where((d) => d.accountId.equals(accountId))).go();
    await (delete(knownUsers)..where((u) => u.accountId.equals(accountId))).go();
    await (delete(chatMembers)..where((m) => m.accountId.equals(accountId))).go();
    await customStatement('DELETE FROM personal_cache WHERE account_id=?', [accountId]);
    await (delete(accounts)..where((a) => a.id.equals(accountId))).go();
  });

  /// Чаты: закреплённые, потом свежие.
  Stream<List<ChatRow>> watchChats(String accountId) =>
      (select(chats)
            ..where((c) => c.accountId.equals(accountId))
            ..orderBy([
              (c) => OrderingTerm.desc(c.pinned),
              (c) => OrderingTerm.asc(c.pinPosition),
              (c) => OrderingTerm.desc(c.lastAt),
            ]))
          .watch();

  Stream<ChatRow?> watchChat(String accountId, String chatId) =>
      (select(chats)..where((c) => c.accountId.equals(accountId) & c.id.equals(chatId))).watchSingleOrNull();

  /// Разовое чтение чата из локальной базы без подписки на поток Drift.
  Future<ChatRow?> chatById(String accountId, String chatId) =>
      (select(chats)..where((c) => c.accountId.equals(accountId) & c.id.equals(chatId))).getSingleOrNull();

  /// Идентификаторы удалённых сообщений чата — для отображения «Сообщение удалено» в цитатах ответа.
  Stream<Set<String>> watchDeletedMessageIds(String accountId, String chatId) =>
      (selectOnly(messages)
            ..addColumns([messages.id])
            ..where(
              messages.accountId.equals(accountId) &
                  messages.chatId.equals(chatId) &
                  messages.deleted.equals(true) &
                  messages.id.isNotNull(),
            ))
          .watch()
          .map((rows) => {for (final r in rows) ?r.read(messages.id)});

  /// Последние [limit] сообщений чата по chat_seq; неотправленные (без chat_seq) —
  /// в конце по локальному времени. Список растёт, когда пользователь листает вверх.
  Stream<List<MessageRow>> watchMessages(String accountId, String chatId, {int limit = 100}) =>
      (select(messages)
            ..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId) & m.deleted.equals(false))
            ..orderBy([
              (m) => OrderingTerm(expression: m.chatSeq.isNull(), mode: OrderingMode.desc),
              (m) => OrderingTerm.desc(m.chatSeq),
              (m) => OrderingTerm.desc(m.createdAt),
            ])
            ..limit(limit))
          .watch()
          .map((l) => l.reversed.toList());

  /// Черновики аккаунта: чат → текст (для списка чатов).
  Stream<Map<String, String>> watchDrafts(String accountId) => (select(
    drafts,
  )..where((d) => d.accountId.equals(accountId))).watch().map((l) => {for (final d in l) d.chatId: d.body});

  Future<Draft?> draft(String accountId, String chatId) =>
      (select(drafts)..where((d) => d.accountId.equals(accountId) & d.chatId.equals(chatId))).getSingleOrNull();

  /// Сохранить черновик; пустой — удалить.
  Future<void> saveDraft(String accountId, String chatId, String body) async {
    if (body.trim().isEmpty) {
      await (delete(drafts)..where((d) => d.accountId.equals(accountId) & d.chatId.equals(chatId))).go();
      return;
    }
    await into(drafts).insertOnConflictUpdate(
      DraftsCompanion.insert(
        accountId: accountId,
        chatId: chatId,
        body: body,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  // ───────────────────────── люди ─────────────────────────

  /// Запомнить профили (из профиля, списка участников, события user.updated).
  Future<void> saveUsers(String accountId, Iterable<User> users) => batch((b) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final u in users) {
      b.insert(
        knownUsers,
        KnownUsersCompanion.insert(
          accountId: accountId,
          id: u.id,
          address: u.address,
          username: u.username,
          data: jsonEncode(u.toJson()),
          updatedAt: now,
        ),
        mode: InsertMode.insertOrReplace,
      );
    }
  });

  /// Профиль по адресу (@имя:домен, @имя или имя) или id.
  Future<User?> knownUser(String accountId, String key) async {
    final k = key.trim();
    final bare = k.startsWith('@') ? k.substring(1) : k;
    final row =
        await (select(knownUsers)
              ..where(
                (u) =>
                    u.accountId.equals(accountId) &
                    (u.id.equals(k) |
                        u.address.equals(k) |
                        u.address.equals('@$bare') |
                        (u.username.equals(bare) & u.address.like('@$bare:%'))),
              )
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : _user(row);
  }

  User? _user(KnownUserRow row) {
    try {
      return User.fromJson(jsonDecode(row.data) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Личный чат с человеком, если он уже есть.
  /// Следующее голосовое в чате после момента [afterCreatedAt] — для очереди воспроизведения.
  /// Следующее голосовое чата после (afterCreatedAt, afterKey): при равном времени — по client_msg_id.
  Future<MessageRow?> nextVoice(String accountId, String chatId, int afterCreatedAt, [String afterKey = '']) =>
      (select(messages)
            ..where(
              (m) =>
                  m.accountId.equals(accountId) &
                  m.chatId.equals(chatId) &
                  (m.createdAt.isBiggerThanValue(afterCreatedAt) |
                      (m.createdAt.equals(afterCreatedAt) & m.clientMsgId.isBiggerThanValue(afterKey))) &
                  m.deleted.equals(false) &
                  m.content.like('%"type":"voice"%'),
            )
            ..orderBy([(m) => OrderingTerm.asc(m.createdAt), (m) => OrderingTerm.asc(m.clientMsgId)])
            ..limit(1))
          .getSingleOrNull();

  Future<ChatRow?> directChatWith(String accountId, String userId) =>
      (select(chats)
            ..where((c) => c.accountId.equals(accountId) & c.type.equals('direct') & c.peerId.equals(userId))
            ..limit(1))
          .getSingleOrNull();

  Future<ChatRow?> savedChat(String accountId) =>
      (select(chats)
            ..where((c) => c.accountId.equals(accountId) & c.type.equals('saved'))
            ..limit(1))
          .getSingleOrNull();

  /// Чаты, куда пользователь может писать (Избранное сверху, далее закреплённые и недавние).
  Future<List<ChatRow>> writableChats(String accountId) async {
    final rows =
        await (select(chats)
              ..where(
                (c) =>
                    c.accountId.equals(accountId) &
                    (c.type.equals('saved') |
                        c.type.equals('direct') |
                        c.type.equals('group') |
                        (c.type.equals('channel') & c.role.isIn(['owner', 'admin']))),
              )
              ..orderBy([
                (c) => OrderingTerm.desc(c.pinned),
                (c) => OrderingTerm.asc(c.pinPosition),
                (c) => OrderingTerm.desc(c.lastAt),
              ]))
            .get();
    rows.sort((a, b) {
      if (a.type == 'saved' && b.type != 'saved') return -1;
      if (b.type == 'saved' && a.type != 'saved') return 1;
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      if (a.pinned) {
        final rank = (a.pinPosition ?? 0).compareTo(b.pinPosition ?? 0);
        if (rank != 0) return rank;
      }
      return b.lastAt.compareTo(a.lastAt);
    });
    return rows;
  }

  static List<String> _decodePrivileges(String raw) {
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return [
          for (final p in list)
            if (p is String) p,
        ];
      }
    } catch (_) {}
    return const [];
  }

  Member? _toMember(TypedResult r) {
    final u = _user(r.readTable(knownUsers));
    if (u == null) return null;
    final m = r.readTable(chatMembers);
    return Member(
      user: u,
      role: m.role,
      tag: m.tag,
      tagColor: m.tagColor,
      privileges: _decodePrivileges(m.privilegesJson),
    );
  }

  /// Последний известный состав чата.
  Future<List<Member>> knownMembers(String accountId, String chatId) async {
    final q = select(chatMembers).join([
      innerJoin(
        knownUsers,
        knownUsers.accountId.equalsExp(chatMembers.accountId) & knownUsers.id.equalsExp(chatMembers.userId),
      ),
    ])..where(chatMembers.accountId.equals(accountId) & chatMembers.chatId.equals(chatId));
    return [for (final r in await q.get()) ?_toMember(r)];
  }

  /// Живой список участников чата с тегами и правами.
  Stream<List<Member>> watchChatMembers(String accountId, String chatId) {
    final q = select(chatMembers).join([
      innerJoin(
        knownUsers,
        knownUsers.accountId.equalsExp(chatMembers.accountId) & knownUsers.id.equalsExp(chatMembers.userId),
      ),
    ])..where(chatMembers.accountId.equals(accountId) & chatMembers.chatId.equals(chatId));
    return q.watch().map((rows) => [for (final r in rows) ?_toMember(r)]);
  }

  /// Заменить состав чата свежим с сервера.
  Future<void> replaceMembers(String accountId, String chatId, List<Member> members) => transaction(() async {
    await saveUsers(accountId, members.map((m) => m.user));
    await (delete(chatMembers)..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId))).go();
    await batch((b) {
      for (final m in members) {
        b.insert(
          chatMembers,
          ChatMembersCompanion.insert(
            accountId: accountId,
            chatId: chatId,
            userId: m.user.id,
            role: Value(m.role),
            tag: Value(m.tag),
            tagColor: Value(m.tagColor),
            privilegesJson: Value(jsonEncode(m.privileges)),
          ),
        );
      }
    });
  });

  /// Обновить тег, цвет, роль и права конкретного участника.
  Future<void> upsertMemberMeta(
    String accountId,
    String chatId,
    String userId, {
    String? role,
    String? tag,
    String? tagColor,
    List<String>? privileges,
  }) async {
    final existing =
        await (select(chatMembers)
              ..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId) & m.userId.equals(userId)))
            .getSingleOrNull();
    if (existing == null) {
      await into(chatMembers).insert(
        ChatMembersCompanion.insert(
          accountId: accountId,
          chatId: chatId,
          userId: userId,
          role: Value(role ?? 'member'),
          tag: Value(tag ?? ''),
          tagColor: Value(tagColor ?? ''),
          privilegesJson: Value(jsonEncode(privileges ?? const <String>[])),
        ),
        mode: InsertMode.insertOrReplace,
      );
      return;
    }
    await (update(
      chatMembers,
    )..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId) & m.userId.equals(userId))).write(
      ChatMembersCompanion(
        role: role == null ? const Value.absent() : Value(role),
        tag: tag == null ? const Value.absent() : Value(tag),
        tagColor: tagColor == null ? const Value.absent() : Value(tagColor),
        privilegesJson: privileges == null ? const Value.absent() : Value(jsonEncode(privileges)),
      ),
    );
  }
}
