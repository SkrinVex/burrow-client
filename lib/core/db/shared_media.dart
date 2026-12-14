// «Медиа, файлы, ссылки» чата: выборки из локальной базы без изменения схемы.
// Вложения лежат JSON-массивом в messages.attachments, поэтому фильтр по типу файла —
// через json_each; строки сначала сужаются индексом messages_chat (аккаунт + чат).
import 'dart:convert';

import 'package:drift/drift.dart';

import '../api/models.dart';
import '../text/links.dart';
import 'database.dart';

enum SharedKind { media, files, voice, links }

/// Сколько чего есть в чате. media и files — число вложений, voice и links — сообщений.
class SharedCounts {
  const SharedCounts({this.media = 0, this.files = 0, this.voice = 0, this.links = 0});

  final int media;
  final int files;
  final int voice;
  final int links;

  int of(SharedKind k) => switch (k) {
    SharedKind.media => media,
    SharedKind.files => files,
    SharedKind.voice => voice,
    SharedKind.links => links,
  };

  bool get isEmpty => media + files + voice + links == 0;
}

/// Место, с которого читать следующую страницу (сообщения идут от новых к старым).
class SharedCursor {
  const SharedCursor(this.createdAt, this.clientMsgId);

  SharedCursor.after(MessageRow m) : this(m.createdAt, m.clientMsgId);

  final int createdAt;
  final String clientMsgId;
}

/// Фото, векторные изображения и видео, которые показываются сеткой и открываются просмотрщиком.
bool isGridMedia(Attachment a) => a.isPreviewableImage || a.isVideo;

/// Один элемент вкладки: вложение (медиа, файл, голосовое) или ссылка из текста.
class SharedItem {
  const SharedItem({required this.message, this.attachment, this.link, this.content});

  final MessageRow message;
  final Attachment? attachment;
  final MessageLink? link;
  final Content? content;
}

// То же, что Attachment.isPreviewableImage / isVideo, но на стороне SQLite.
const _mime = r"json_extract(a.value, '$.mime')";
const _name = r"lower(json_extract(a.value, '$.name'))";
const _gridMime =
    "($_mime IN ('image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/bmp', "
    "'image/x-ms-bmp', 'image/x-icon', 'image/vnd.microsoft.icon') OR $_mime LIKE 'image/svg%' OR $_mime LIKE 'video/%' OR $_name LIKE '%.svg')";
const _type = r"json_extract(m.content, '$.type')";

String _where(SharedKind kind) => switch (kind) {
  SharedKind.media =>
    "m.attachments <> '[]' AND $_type <> 'voice' AND EXISTS (SELECT 1 FROM json_each(m.attachments) a WHERE $_gridMime)",
  SharedKind.files =>
    "m.attachments <> '[]' AND $_type <> 'voice' AND EXISTS (SELECT 1 FROM json_each(m.attachments) a WHERE NOT $_gridMime)",
  SharedKind.voice => "m.attachments <> '[]' AND $_type = 'voice'",
  // Грубый отбор; точный разбор ссылок — в extractLinks.
  SharedKind.links =>
    "$_type IN ('text', 'media') AND (m.content LIKE '%http://%' OR m.content LIKE '%https://%' "
        "OR m.content LIKE '%www.%' OR m.content LIKE '%\"type\":\"link\"%')",
};

const _base = 'm.account_id = ? AND m.chat_id = ? AND m.deleted = 0';

extension SharedMediaQueries on AppDatabase {
  /// Страница сообщений нужного вида, от новых к старым, строго старше [before].
  Future<List<MessageRow>> sharedMessages(
    String accountId,
    String chatId,
    SharedKind kind, {
    SharedCursor? before,
    int limit = 60,
  }) {
    final vars = <Variable<Object>>[Variable.withString(accountId), Variable.withString(chatId)];
    var cursor = '';
    if (before != null) {
      cursor = ' AND (m.created_at < ? OR (m.created_at = ? AND m.client_msg_id < ?))';
      vars.addAll([
        Variable.withInt(before.createdAt),
        Variable.withInt(before.createdAt),
        Variable.withString(before.clientMsgId),
      ]);
    }
    vars.add(Variable.withInt(limit));
    return customSelect(
      'SELECT m.* FROM messages m WHERE $_base AND ${_where(kind)}$cursor '
      'ORDER BY m.created_at DESC, m.client_msg_id DESC LIMIT ?',
      variables: vars,
      readsFrom: {messages},
    ).map((r) => messages.map(r.data)).get();
  }

  /// Сообщение по client_msg_id — для «Показать в чате».
  Future<MessageRow?> messageByKey(String accountId, String clientMsgId) =>
      (select(messages)
            ..where((m) => m.accountId.equals(accountId) & m.clientMsgId.equals(clientMsgId) & m.deleted.equals(false)))
          .getSingleOrNull();

  /// Сообщение по серверному id — для перехода по цитате ответа за пределами окна.
  Future<MessageRow?> messageById(String accountId, String id) =>
      (select(messages)
            ..where((m) => m.accountId.equals(accountId) & m.id.equals(id) & m.deleted.equals(false))
            ..limit(1))
          .getSingleOrNull();

  /// Пакетная выборка оригиналов ответов по серверным id.
  Future<Map<String, MessageRow>> messagesByIds(String accountId, String chatId, Iterable<String> ids) async {
    final list = {
      for (final id in ids)
        if (id.isNotEmpty) id,
    }.toList();
    if (list.isEmpty) return const {};
    final rows =
        await (select(messages)..where(
              (m) =>
                  m.accountId.equals(accountId) & m.chatId.equals(chatId) & m.id.isIn(list) & m.deleted.equals(false),
            ))
            .get();
    return {
      for (final r in rows)
        if (r.id != null) r.id!: r,
    };
  }

  /// Минимальный chat_seq среди загруженных сообщений чата.
  Future<int?> oldestChatSeq(String accountId, String chatId) async {
    final row =
        await (select(messages)
              ..where((m) => m.accountId.equals(accountId) & m.chatId.equals(chatId) & m.chatSeq.isNotNull())
              ..orderBy([(m) => OrderingTerm.asc(m.chatSeq)])
              ..limit(1))
            .getSingleOrNull();
    return row?.chatSeq;
  }

  /// Сколько сообщений в ленте чата ниже (новее) [m]: столько ленте нужно прочитать из базы,
  /// чтобы дотянуться до него. Порядок — как в watchMessages.
  Future<int> newerCount(MessageRow m) {
    final seq = m.chatSeq;
    final where = seq == null ? 'chat_seq IS NULL AND created_at > ?' : '(chat_seq IS NULL OR chat_seq > ?)';
    return customSelect(
      'SELECT count(*) AS n FROM messages WHERE account_id = ? AND chat_id = ? AND deleted = 0 AND $where',
      variables: [
        Variable.withString(m.accountId),
        Variable.withString(m.chatId),
        Variable.withInt(seq ?? m.createdAt),
      ],
      readsFrom: {messages},
    ).map((r) => r.read<int>('n')).getSingle();
  }

  /// Счётчики для профиля и шапки экрана; обновляются с каждым новым сообщением.
  Stream<SharedCounts> watchSharedCounts(String accountId, String chatId) {
    String items(String cond) =>
        '(SELECT count(*) FROM messages m, json_each(m.attachments) a '
        "WHERE $_base AND m.attachments <> '[]' AND $_type <> 'voice' AND $cond)";
    String msgs(SharedKind k) => '(SELECT count(*) FROM messages m WHERE $_base AND ${_where(k)})';
    final v = [Variable.withString(accountId), Variable.withString(chatId)];
    return customSelect(
      'SELECT ${items(_gridMime)} AS media, ${items('NOT $_gridMime')} AS files, '
      '${msgs(SharedKind.voice)} AS voice, ${msgs(SharedKind.links)} AS links',
      variables: [...v, ...v, ...v, ...v],
      readsFrom: {messages},
    ).watchSingle().map(
      (r) => SharedCounts(
        media: r.read<int>('media'),
        files: r.read<int>('files'),
        voice: r.read<int>('voice'),
        links: r.read<int>('links'),
      ),
    );
  }
}

/// Разложить страницу сообщений на элементы вкладки: в сообщении бывает несколько
/// вложений, а в тексте — несколько ссылок.
List<SharedItem> sharedItems(SharedKind kind, Iterable<MessageRow> rows) {
  final out = <SharedItem>[];
  for (final m in rows) {
    Content content;
    try {
      content = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
    } catch (_) {
      continue;
    }
    final atts = kind == SharedKind.links ? const <Attachment>[] : Attachment.listFromJson(jsonDecode(m.attachments));
    switch (kind) {
      case SharedKind.media:
        for (final a in atts.where(isGridMedia)) {
          out.add(SharedItem(message: m, attachment: a, content: content));
        }
      case SharedKind.files:
        for (final a in atts.where((a) => !isGridMedia(a))) {
          out.add(SharedItem(message: m, attachment: a, content: content));
        }
      case SharedKind.voice:
        if (atts.isNotEmpty) out.add(SharedItem(message: m, attachment: atts.first, content: content));
      case SharedKind.links:
        for (final l in extractLinks(content)) {
          out.add(SharedItem(message: m, link: l, content: content));
        }
    }
  }
  return out;
}
