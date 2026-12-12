import 'dart:convert';

// Модели протокола Burrow v1 (docs/openapi.yaml в репозитории сервера).
// Написаны руками: их немного. Если разрастутся — генерировать из openapi.yaml.

class ServerInfo {
  ServerInfo({
    required this.server,
    required this.api,
    required this.version,
    required this.registration,
    required this.maxFileMb,
    this.minClientVersion,
    this.latestClientVersion,
    this.downloadUrl,
  });

  factory ServerInfo.fromJson(Map<String, dynamic> j) {
    final client = j['client'] is Map ? j['client'] as Map : const {};
    String? str(String k) => client[k] is String && (client[k] as String).isNotEmpty ? client[k] as String : null;
    return ServerInfo(
      server: j['server'] as String,
      api: j['api'] as String,
      version: j['version'] as String? ?? '',
      registration: j['registration'] as String? ?? 'invite_only',
      maxFileMb: (j['limits']?['max_file_mb'] as num?)?.toInt() ?? 0,
      minClientVersion: str('min_version'),
      latestClientVersion: str('latest_version'),
      downloadUrl: str('download_url'),
    );
  }

  final String server;
  final String api;
  final String version;
  final String registration; // invite_only | open | closed
  final int maxFileMb;

  /// Раздел `client`: старее [minClientVersion] сервер не пускает, [latestClientVersion] —
  /// свежая версия (предложить обновиться), [downloadUrl] — где скачать.
  final String? minClientVersion;
  final String? latestClientVersion;
  final String? downloadUrl;
}

class User {
  User({
    required this.id,
    required this.username,
    required this.address,
    required this.displayName,
    this.bio = '',
    this.avatarMedia,
    this.isBot = false,
    this.isAdmin = false,
    this.lastSeen = 0,
    this.online = false,
    this.hidesLastSeen = false,
    this.privacy,
    this.deleted = false,
    this.links = const [],
    this.twoFactor = false,
  });

  factory User.fromJson(Map<String, dynamic> j) => User(
    id: j['id'] as String,
    username: j['username'] as String,
    address: j['address'] as String,
    displayName: cleanName(j['display_name'] as String? ?? ''),
    bio: cleanName(j['bio'] as String? ?? '', multiline: true),
    avatarMedia: j['avatar_media'] as String?,
    isBot: j['is_bot'] as bool? ?? false,
    isAdmin: j['is_admin'] as bool? ?? false,
    lastSeen: (j['last_seen'] as num?)?.toInt() ?? 0,
    online: j['online'] as bool? ?? false,
    hidesLastSeen: j['hides_last_seen'] as bool? ?? false,
    privacy: j['privacy'] is Map<String, dynamic> ? Privacy.fromJson(j['privacy'] as Map<String, dynamic>) : null,
    deleted: j['deleted'] as bool? ?? false,
    links: ProfileLink.listFromJson(j['links']),
    twoFactor: j['two_factor'] as bool? ?? false,
  );

  final String id;
  final String username;
  final String address; // @user:domain
  final String displayName;
  final String bio;
  final String? avatarMedia;
  final bool isBot;

  /// Администратор сервера (только в своём профиле).
  final bool isAdmin;

  /// Когда был в сети (мс); 0 — неизвестно или скрыто.
  final int lastSeen;
  final bool online;
  final bool hidesLastSeen;

  /// Только в своём профиле.
  final Privacy? privacy;

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'address': address,
    'display_name': displayName,
    'bio': bio,
    'avatar_media': avatarMedia,
    'is_bot': isBot,
    if (isAdmin) 'is_admin': true,
    'last_seen': lastSeen,
    'hides_last_seen': hidesLastSeen,
    if (privacy != null) 'privacy': privacy!.toJson(),
    if (deleted) 'deleted': true,
    if (links.isNotEmpty) 'links': [for (final l in links) l.toJson()],
    if (twoFactor) 'two_factor': true,
  };

  /// Включена двухфакторная защита (только в своём профиле).
  final bool twoFactor;

  /// Аккаунт удалён администратором: писать ему нельзя, вместо имени — «Удалённый аккаунт».
  final bool deleted;

  /// Соцсети и сайт из профиля (сервер с возможностью profile_links).
  final List<ProfileLink> links;

  String get title => deleted ? 'Удалённый аккаунт' : (displayName.isNotEmpty ? displayName : username);
}

/// Человек на сервере глазами администратора.
class Account {
  Account({
    required this.user,
    this.isAdmin = false,
    this.blocked = false,
    this.blockedAt,
    this.sessions = 0,
    this.seenAt = 0,
  });

  factory Account.fromJson(Map<String, dynamic> j) => Account(
    user: User.fromJson(j),
    isAdmin: j['is_admin'] as bool? ?? false,
    blocked: j['blocked'] as bool? ?? false,
    blockedAt: (j['blocked_at'] as num?)?.toInt(),
    sessions: (j['sessions'] as num?)?.toInt() ?? 0,
    seenAt: (j['seen_at'] as num?)?.toInt() ?? 0,
  );

  final User user;
  final bool isAdmin;
  final bool blocked;
  final int? blockedAt;

  /// Сколько устройств сейчас вошло в аккаунт.
  final int sessions;

  /// Последний визит (мс); администратору виден, даже если скрыт от остальных.
  final int seenAt;
}

/// Страница сервера: справка, политика, контакты или своя страница администратора.
class ServerPage {
  ServerPage({
    required this.slug,
    required this.title,
    required this.url,
    this.body = '',
    this.visible = true,
    this.builtin = false,
    this.edited = false,
  });

  factory ServerPage.fromJson(Map<String, dynamic> j) => ServerPage(
    slug: j['slug'] as String,
    title: cleanName(j['title'] as String? ?? ''),
    url: j['url'] as String? ?? '/p/${j['slug']}',
    body: j['body'] as String? ?? '',
    visible: j['visible'] as bool? ?? true,
    builtin: j['builtin'] as bool? ?? false,
    edited: j['edited'] as bool? ?? false,
  );

  Map<String, dynamic> toJson() => {'slug': slug, 'title': title, 'url': url, 'visible': visible, 'builtin': builtin};

  final String slug;
  final String title;

  /// Путь на сервере, например /privacy или /p/rules.
  final String url;

  /// Markdown (только для администратора).
  final String body;
  final bool visible;
  final bool builtin;

  /// Встроенная страница со своим текстом вместо шаблона.
  final bool edited;
}

/// Как связаться с администратором сервера.
class ServerContact {
  ServerContact({required this.kind, required this.value, this.label = ''});

  factory ServerContact.fromJson(Map<String, dynamic> j) => ServerContact(
    kind: j['kind'] as String? ?? 'text',
    value: cleanName(j['value'] as String? ?? ''),
    label: cleanName(j['label'] as String? ?? ''),
  );

  Map<String, dynamic> toJson() => {'kind': kind, 'value': value, if (label.isNotEmpty) 'label': label};

  /// burrow, telegram, email, phone, link, text.
  final String kind;
  final String value;
  final String label;
}

/// Что сервер рассказывает о себе: страницы и контакты администратора.
class ServerAbout {
  ServerAbout({required this.pages, required this.contacts});

  factory ServerAbout.fromJson(Map<String, dynamic> j) => ServerAbout(
    pages: [for (final p in (j['pages'] as List? ?? const [])) ServerPage.fromJson(p as Map<String, dynamic>)],
    contacts: [for (final c in (j['contacts'] as List? ?? const [])) ServerContact.fromJson(c as Map<String, dynamic>)],
  );

  Map<String, dynamic> toJson() => {
    'pages': [for (final p in pages) p.toJson()],
    'contacts': [for (final c in contacts) c.toJson()],
  };

  final List<ServerPage> pages;
  final List<ServerContact> contacts;
}

/// Одноразовый код сброса пароля.
class ResetCode {
  ResetCode(this.code, this.expiresAt);

  factory ResetCode.fromJson(Map<String, dynamic> j) =>
      ResetCode(j['code'] as String, (j['expires_at'] as num?)?.toInt() ?? 0);

  final String code;
  final int expiresAt;
}

class Privacy {
  const Privacy({this.lastSeen = 'everyone', this.groups = 'everyone'});

  factory Privacy.fromJson(Map<String, dynamic> j) =>
      Privacy(lastSeen: j['last_seen'] as String? ?? 'everyone', groups: j['groups'] as String? ?? 'everyone');

  final String lastSeen; // everyone | nobody
  final String groups; // everyone | contacts

  Map<String, dynamic> toJson() => {'last_seen': lastSeen, 'groups': groups};
}

/// Участник чата.
class Member {
  Member({required this.user, required this.role});

  factory Member.fromJson(Map<String, dynamic> j) =>
      Member(user: User.fromJson(j['user'] as Map<String, dynamic>), role: j['role'] as String? ?? 'member');

  final User user;
  final String role; // owner | admin | member | subscriber

  bool get isAdmin => role == 'owner' || role == 'admin';
}

/// Инвайт на сервер.
class Invite {
  Invite({required this.code, required this.maxUses, required this.uses, this.expiresAt});

  factory Invite.fromJson(Map<String, dynamic> j) => Invite(
    code: j['code'] as String,
    maxUses: (j['max_uses'] as num?)?.toInt() ?? 0,
    uses: (j['uses'] as num?)?.toInt() ?? 0,
    expiresAt: (j['expires_at'] as num?)?.toInt(),
  );

  final String code;
  final int maxUses;
  final int uses;
  final int? expiresAt;
}

/// Настройка сервера, которую администратор меняет без перезапуска.
class ServerSetting {
  ServerSetting({
    required this.key,
    required this.type,
    required this.value,
    required this.defaultValue,
    required this.overridden,
    required this.title,
    this.help = '',
    this.unit = '',
    this.options = const [],
    this.min,
    this.max,
  });

  factory ServerSetting.fromJson(Map<String, dynamic> j) => ServerSetting(
    key: j['key'] as String,
    type: j['type'] as String,
    value: j['value'],
    defaultValue: j['default'],
    overridden: j['overridden'] as bool? ?? false,
    title: j['title'] as String? ?? j['key'] as String,
    help: j['help'] as String? ?? '',
    unit: j['unit'] as String? ?? '',
    options: [for (final o in (j['options'] as List? ?? const [])) o as String],
    min: (j['min'] as num?)?.toInt(),
    max: (j['max'] as num?)?.toInt(),
  );

  static List<ServerSetting> listFromJson(Map<String, dynamic> j) => [
    for (final s in (j['settings'] as List? ?? const [])) ServerSetting.fromJson(s as Map<String, dynamic>),
  ];

  final String key;
  final String type; // int | bool | enum
  final Object? value;
  final Object? defaultValue;
  final bool overridden;
  final String title;
  final String help;
  final String unit;
  final List<String> options;
  final int? min;
  final int? max;
}

class ServerStats {
  ServerStats({
    required this.users,
    required this.chats,
    required this.messages,
    required this.messagesToday,
    required this.mediaBytes,
    required this.databaseBytes,
  });

  factory ServerStats.fromJson(Map<String, dynamic> j) {
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return ServerStats(
      users: n('users'),
      chats: n('chats'),
      messages: n('messages'),
      messagesToday: n('messages_24h'),
      mediaBytes: n('media_bytes'),
      databaseBytes: n('database_bytes'),
    );
  }

  final int users, chats, messages, messagesToday, mediaBytes, databaseBytes;
}

class Entity {
  Entity({required this.type, required this.offset, required this.length, this.url, this.userId, this.address});

  factory Entity.fromJson(Map<String, dynamic> j) => Entity(
    type: j['type'] as String,
    offset: (j['offset'] as num).toInt(),
    length: (j['length'] as num).toInt(),
    url: j['url'] as String?,
    userId: j['user_id'] as String?,
    address: j['address'] as String?,
  );

  final String type; // bold | italic | code | pre | link | mention | spoiler | strike
  final int offset; // UTF-16
  final int length;
  final String? url;
  final String? userId; // mention: свой сервер
  final String? address; // mention: всегда @user:domain

  // user_id и address хранятся локально, чтобы упоминание открывало профиль.
  // Сервер присланные клиентом упоминания всё равно отбрасывает и размечает текст сам.
  Map<String, dynamic> toJson() => {
    'type': type,
    'offset': offset,
    'length': length,
    if (url != null) 'url': url,
    if (userId != null) 'user_id': userId,
    if (address != null) 'address': address,
  };
}

class Content {
  Content({
    required this.type,
    this.text = '',
    this.entities = const [],
    this.media = const [],
    this.duration = 0,
    this.waveform = '',
    this.preview,
  });

  factory Content.text(String text, {LinkPreview? preview}) => Content(type: 'text', text: text, preview: preview);

  factory Content.fromJson(Map<String, dynamic> j) => Content(
    type: j['type'] as String? ?? 'text',
    text: j['text'] as String? ?? '',
    entities: [for (final e in (j['entities'] as List? ?? const [])) Entity.fromJson(e as Map<String, dynamic>)],
    media: [for (final m in (j['media'] as List? ?? const [])) m as String],
    duration: (j['duration'] as num?)?.toInt() ?? 0,
    waveform: j['waveform'] as String? ?? '',
    preview: j['preview'] is Map<String, dynamic> ? LinkPreview.fromJson(j['preview'] as Map<String, dynamic>) : null,
  );

  final String type;
  final String text;
  final List<Entity> entities;
  final List<String> media;

  /// Голосовое: длительность в миллисекундах и форма волны (base64, уровни 0–255).
  final int duration;
  final String waveform;

  /// Карточка ссылки, которую собрал отправитель (получатели сайт не открывают).
  final LinkPreview? preview;

  /// Карточку показываем, только если ссылка ещё есть в тексте (после правки могла пропасть).
  LinkPreview? get shownPreview {
    final p = preview;
    return p != null && p.url.isNotEmpty && text.contains(p.url) ? p : null;
  }

  /// Уровни громкости 0..1 для рисования волны голосового.
  List<double> get levels {
    if (waveform.isEmpty) return const [];
    try {
      return [for (final b in base64Decode(waveform)) b / 255];
    } catch (_) {
      return const [];
    }
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    if (text.isNotEmpty) 'text': text,
    if (entities.isNotEmpty) 'entities': [for (final e in entities) e.toJson()],
    if (media.isNotEmpty) 'media': media,
    if (duration > 0) 'duration': duration,
    if (waveform.isNotEmpty) 'waveform': waveform,
    if (preview != null) 'preview': preview!.toJson(),
  };
}

/// Превью ссылки: заголовок, описание и картинка (media id, загружена отправителем).
class LinkPreview {
  const LinkPreview({required this.url, this.title = '', this.description = '', this.siteName = '', this.image});

  factory LinkPreview.fromJson(Map<String, dynamic> j) => LinkPreview(
    url: j['url'] as String? ?? '',
    title: cleanName(j['title'] as String? ?? ''),
    description: cleanName(j['description'] as String? ?? '', multiline: true),
    siteName: cleanName(j['site_name'] as String? ?? ''),
    image: j['image'] as String?,
  );

  /// Как ссылка написана в тексте сообщения.
  final String url;
  final String title;
  final String description;
  final String siteName;
  final String? image;

  bool get isEmpty => title.isEmpty && description.isEmpty && image == null;

  LinkPreview withImage(String? image) =>
      LinkPreview(url: url, title: title, description: description, siteName: siteName, image: image);

  Map<String, dynamic> toJson() => {
    'url': url,
    if (title.isNotEmpty) 'title': title,
    if (description.isNotEmpty) 'description': description,
    if (siteName.isNotEmpty) 'site_name': siteName,
    if (image != null) 'image': image,
  };
}

/// Описание вложения: что это и сколько весит, чтобы показать до скачивания.
class Attachment {
  Attachment({required this.id, required this.mime, required this.size, required this.name});

  factory Attachment.fromJson(Map<String, dynamic> j) => Attachment(
    id: j['id'] as String,
    mime: j['mime'] as String? ?? 'application/octet-stream',
    size: (j['size'] as num?)?.toInt() ?? 0,
    name: cleanName(j['name'] as String? ?? ''),
  );

  final String id;
  final String mime;
  final int size;
  final String name;

  bool get isImage => mime == 'image/jpeg' || mime == 'image/png' || mime == 'image/gif' || mime == 'image/webp';
  bool get isVideo => mime.startsWith('video/');
  bool get isAudio => mime.startsWith('audio/');

  Map<String, dynamic> toJson() => {'id': id, 'mime': mime, 'size': size, 'name': name};

  static List<Attachment> listFromJson(Object? j) => [
    if (j is List)
      for (final a in j)
        if (a is Map<String, dynamic> && a['id'] is String) Attachment.fromJson(a),
  ];
}

class Message {
  Message({
    required this.id,
    required this.clientMsgId,
    required this.chatId,
    required this.chatSeq,
    required this.senderId,
    required this.sender,
    required this.createdAt,
    required this.revision,
    required this.deleted,
    required this.content,
    required this.reactions,
    this.reactedBy = const {},
    this.attachments = const [],
    this.voiceListened = false,
    this.editedAt,
    this.replyTo,
  });

  factory Message.fromJson(Map<String, dynamic> j) => Message(
    id: j['id'] as String,
    clientMsgId: j['client_msg_id'] as String,
    chatId: j['chat_id'] as String,
    chatSeq: (j['chat_seq'] as num).toInt(),
    senderId: j['sender_id'] as String,
    sender: j['sender'] as String,
    createdAt: (j['created_at'] as num).toInt(),
    editedAt: (j['edited_at'] as num?)?.toInt(),
    revision: (j['revision'] as num?)?.toInt() ?? 0,
    deleted: j['deleted'] as bool? ?? false,
    replyTo: j['reply_to'] as String?,
    content: Content.fromJson(j['content'] as Map<String, dynamic>? ?? const {}),
    reactions: {
      for (final e in (j['reactions'] as Map<String, dynamic>? ?? const {}).entries) e.key: (e.value as num).toInt(),
    },
    reactedBy: parseReactedBy(j['reacted_by']),
    attachments: Attachment.listFromJson(j['attachments']),
    voiceListened: j['voice_listened'] == true,
  );

  final String id;
  final String clientMsgId;
  final String chatId;
  final int chatSeq;
  final String senderId;
  final String sender;
  final int createdAt;
  final int? editedAt;
  final int revision;
  final bool deleted;
  final String? replyTo;
  final Content content;
  final Map<String, int> reactions;
  final Map<String, List<String>> reactedBy; // эмодзи → кто поставил (до 100)
  final List<Attachment> attachments;
  final bool voiceListened;
}

class Chat {
  Chat({
    required this.id,
    required this.type,
    required this.title,
    required this.lastChatSeq,
    required this.readUpTo,
    required this.unread,
    required this.unreadMentions,
    required this.pinned,
    required this.archived,
    required this.role,
    required this.createdAt,
    this.about = '',
    this.avatarMedia,
    this.memberCount = 0,
    this.mutedUntil = 0,
    this.peer,
    this.publicName,
    this.joinMode = 'invite',
  });

  factory Chat.fromJson(Map<String, dynamic> j) {
    final me = j['me'] as Map<String, dynamic>? ?? const {};
    return Chat(
      id: j['id'] as String,
      type: j['type'] as String,
      title: cleanName(j['title'] as String? ?? ''),
      lastChatSeq: (j['last_chat_seq'] as num?)?.toInt() ?? 0,
      readUpTo: (me['read_up_to'] as num?)?.toInt() ?? 0,
      unread: (j['unread_count'] as num?)?.toInt() ?? 0,
      unreadMentions: (j['unread_mentions'] as num?)?.toInt() ?? 0,
      pinned: me['pinned'] as bool? ?? false,
      archived: me['archived'] as bool? ?? false,
      role: me['role'] as String? ?? 'member',
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      about: cleanName(j['about'] as String? ?? '', multiline: true),
      avatarMedia: j['avatar_media'] as String?,
      memberCount: (j['member_count'] as num?)?.toInt() ?? 0,
      mutedUntil: (me['muted_until'] as num?)?.toInt() ?? 0,
      peer: j['peer'] == null ? null : User.fromJson(j['peer'] as Map<String, dynamic>),
      publicName: j['public_name'] as String?,
      joinMode: j['join_mode'] as String? ?? 'invite',
    );
  }

  final String id;
  final String type; // saved | direct | group | channel
  final String title;
  final int lastChatSeq;
  final int readUpTo;
  final int unread;
  final int unreadMentions;
  final bool pinned;
  final bool archived;
  final String role;
  final int createdAt;
  final String about;
  final String? avatarMedia;
  final int memberCount;
  final int mutedUntil;
  final User? peer;

  /// Имя для ссылки /c/{имя}; null — чат закрытый, по имени не находится.
  final String? publicName;

  /// Как вступить без приглашения: invite | open | request.
  final String joinMode;
}

class SyncEvent {
  SyncEvent({required this.seq, required this.type, required this.data});

  factory SyncEvent.fromJson(Map<String, dynamic> j) => SyncEvent(
    seq: (j['seq'] as num?)?.toInt() ?? 0,
    type: j['type'] as String,
    data: (j['data'] as Map<String, dynamic>?) ?? const {},
  );

  final int seq; // 0 у летучих событий (typing, presence)
  final String type;
  final Map<String, dynamic> data;
}

class SyncPage {
  SyncPage({required this.events, required this.nextSince, required this.hasMore, required this.reset});

  factory SyncPage.fromJson(Map<String, dynamic> j) => SyncPage(
    events: [for (final e in (j['events'] as List? ?? const [])) SyncEvent.fromJson(e as Map<String, dynamic>)],
    nextSince: (j['next_since'] as num?)?.toInt() ?? 0,
    hasMore: j['has_more'] as bool? ?? false,
    reset: j['reset'] as bool? ?? false,
  );

  final List<SyncEvent> events;
  final int nextSince;
  final bool hasMore;
  final bool reset;
}

class LoginResult {
  LoginResult({required this.token, required this.deviceId, required this.user});

  /// Ответ входа. При включённой 2FA сервер вместо сеанса отдаёт билет —
  /// тогда бросаем [TwoFactorRequired], и вход продолжается кодом.
  static LoginResult parse(Map<String, dynamic> j) {
    if (j['two_factor_required'] == true) throw TwoFactorRequired(j['ticket'] as String? ?? '');
    return LoginResult.fromJson(j);
  }

  factory LoginResult.fromJson(Map<String, dynamic> j) => LoginResult(
    token: j['session_token'] as String,
    deviceId: j['device_id'] as String,
    user: User.fromJson(j['user'] as Map<String, dynamic>),
  );

  final String token;
  final String deviceId;
  final User user;
}

// ───────────── Двухфакторная защита, ссылки в чаты, заявки ─────────────

/// Пароль верный, но нужен код из приложения-аутентификатора (или код восстановления).
class TwoFactorRequired implements Exception {
  const TwoFactorRequired(this.ticket);

  /// Билет на 5 минут и 5 попыток: с ним и кодом вход завершает POST /auth/login/2fa.
  final String ticket;

  @override
  String toString() => 'Нужен код подтверждения';
}

/// Новый секрет для приложения-аутентификатора (2FA ещё не включена).
class TwoFactorSetup {
  TwoFactorSetup({required this.secret, required this.uri});

  factory TwoFactorSetup.fromJson(Map<String, dynamic> j) =>
      TwoFactorSetup(secret: j['secret'] as String, uri: j['otpauth_uri'] as String);

  final String secret;
  final String uri; // otpauth://totp/…
}

/// Пригласительная ссылка в группу или канал.
class ChatLink {
  ChatLink({
    required this.code,
    required this.urlPath,
    required this.createdAt,
    this.createdBy,
    this.expiresAt,
    this.maxUses = 0,
    this.uses = 0,
    this.approval = false,
    this.title = '',
    this.revoked = false,
  });

  factory ChatLink.fromJson(Map<String, dynamic> j) => ChatLink(
    code: j['code'] as String,
    urlPath: j['url_path'] as String? ?? '/join/${j['code']}',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    createdBy: j['created_by'] as String?,
    expiresAt: (j['expires_at'] as num?)?.toInt(),
    maxUses: (j['max_uses'] as num?)?.toInt() ?? 0,
    uses: (j['uses'] as num?)?.toInt() ?? 0,
    approval: j['approval'] as bool? ?? false,
    title: cleanName(j['title'] as String? ?? ''),
    revoked: j['revoked'] as bool? ?? false,
  );

  final String code;
  final String urlPath;
  final int createdAt;
  final String? createdBy;
  final int? expiresAt; // мс; null — бессрочно
  final int maxUses; // 0 — без ограничения
  final int uses;
  final bool approval;
  final String title;
  final bool revoked;

  bool expired([DateTime? now]) => expiresAt != null && expiresAt! <= (now ?? DateTime.now()).millisecondsSinceEpoch;

  bool get exhausted => maxUses > 0 && uses >= maxUses;

  /// Ссылкой ещё можно вступить.
  bool get active => !revoked && !expired() && !exhausted;
}

/// Заявка на вступление (видят владелец и админы).
class JoinRequest {
  JoinRequest({required this.user, required this.createdAt, required this.via, this.linkCode});

  factory JoinRequest.fromJson(Map<String, dynamic> j) => JoinRequest(
    user: User.fromJson(j['user'] as Map<String, dynamic>),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    via: j['via'] as String? ?? 'public',
    linkCode: j['link_code'] as String?,
  );

  final User user;
  final int createdAt;
  final String via; // public | link
  final String? linkCode;
}

/// Заблокированный в чате: удалён с запретом вернуться по ссылке, имени или заявке.
class ChatBan {
  ChatBan({required this.user, required this.createdAt, this.bannedBy});

  factory ChatBan.fromJson(Map<String, dynamic> j) => ChatBan(
    user: User.fromJson(j['user'] as Map<String, dynamic>),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    bannedBy: j['banned_by'] as String?,
  );

  final User user;
  final int createdAt; // мс

  /// Id того, кто заблокировал.
  final String? bannedBy;
}

/// Ошибка API со стабильным кодом (`invite_required`, `rate_limited`…).
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message, {this.retryAfter});

  /// Нет связи или ответ, который не удалось разобрать: можно повторить.
  ApiException.network() : this(0, 'network', 'Нет связи с сервером');

  final int status;
  final String code;
  final String message;

  /// Для 429: через сколько повторить (из Retry-After).
  final Duration? retryAfter;

  /// Сеанс этого устройства больше не действует — нужен вход заново.
  /// Неверный пароль или код и сгоревший билет входа тоже приходят как 401, но сеанс
  /// при этом жив: такие ответы разлогином не считаются.
  bool get isUnauthorized => status == 401 && !_notLogout.contains(code);

  static const _notLogout = {'wrong_password', 'invalid_code', 'ticket_invalid', 'invalid_credentials'};

  /// Повторять бессмысленно: сервер ответил осознанным отказом.
  bool get isPermanent => status >= 400 && status < 500 && status != 408 && status != 429;

  @override
  String toString() => message;
}

final _invisible = RegExp(
  '[\u0000-\u0008\u000B-\u001F\u007F\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]',
);
final _invisibleLine = RegExp('[\u0000-\u001F\u007F\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]');

/// Имя или описание от сервера без управляющих и bidi-символов: имя с U+202E
/// не сможет показаться задом наперёд и выдать себя за другое. Сервер чистит то же самое, это вторая линия —
/// на случай чужого (федеративного) сервера.
String cleanName(String s, {bool multiline = false}) =>
    s.replaceAll(multiline ? _invisible : _invisibleLine, '').trim();

Map<String, List<String>> parseReactedBy(Object? j) => {
  if (j is Map)
    for (final e in j.entries)
      if (e.key is String && e.value is List)
        e.key as String: [for (final u in e.value as List) ?(u is String ? u : null)],
};

/// 0:07, 1:25, 1:02:03 — длительность голосового или видео (из миллисекунд).
String formatDuration(int ms) {
  final t = (ms / 1000).round();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, sec = t % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

// ───────────────────────── ссылки на профили и чаты ─────────────────────────

/// Соцсеть или сайт в профиле: kind — telegram, discord, …, site; value — имя или https-ссылка.
class ProfileLink {
  const ProfileLink(this.kind, this.value);

  factory ProfileLink.fromJson(Map<String, dynamic> j) => ProfileLink(j['kind'] as String, j['value'] as String);

  static List<ProfileLink> listFromJson(Object? j) => [
    if (j is List)
      for (final l in j)
        if (l is Map<String, dynamic> && l['kind'] is String && l['value'] is String) ProfileLink.fromJson(l),
  ];

  final String kind;
  final String value;

  Map<String, dynamic> toJson() => {'kind': kind, 'value': value};

  @override
  bool operator ==(Object other) => other is ProfileLink && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);
}

/// Чат, в который ведёт ссылка /c/{имя} или /join/{код}: то, что видно до вступления.
class LinkChatPreview {
  LinkChatPreview({
    required this.id,
    required this.type,
    required this.title,
    this.about = '',
    this.avatarMedia,
    this.membersCount = 0,
    this.joinMode,
    this.publicName,
    this.approval = false,
    this.isMember = false,
    this.requestPending = false,
  });

  /// Ответ GET /public/chats/{name} или GET /links/{code}.
  factory LinkChatPreview.fromJson(Map<String, dynamic> j) {
    final c = j['chat'] as Map<String, dynamic>;
    return LinkChatPreview(
      id: c['id'] as String,
      type: c['type'] as String? ?? 'group',
      title: cleanName(c['title'] as String? ?? ''),
      about: cleanName(c['about'] as String? ?? '', multiline: true),
      avatarMedia: c['avatar_media'] as String?,
      membersCount: (c['members_count'] as num?)?.toInt() ?? 0,
      joinMode: c['join_mode'] as String?,
      publicName: c['public_name'] as String?,
      approval: j['approval'] as bool? ?? false,
      isMember: j['is_member'] as bool? ?? false,
      requestPending: j['request_pending'] as bool? ?? false,
    );
  }

  final String id;
  final String type; // group | channel
  final String title;
  final String about;
  final String? avatarMedia;
  final int membersCount;

  /// invite | open | request — только у публичного чата (/c/…).
  final String? joinMode;
  final String? publicName;

  /// Приглашение с одобрением админа (/join/…).
  final bool approval;
  final bool isMember;
  final bool requestPending;

  bool get isChannel => type == 'channel';

  /// Вступить сразу нельзя — только подать заявку.
  bool get byRequest => approval || joinMode == 'request';

  /// Публичный чат только по приглашениям: вступить по имени нельзя.
  bool get closed => joinMode == 'invite';

  LinkChatPreview copyWith({bool? requestPending}) => LinkChatPreview(
    id: id,
    type: type,
    title: title,
    about: about,
    avatarMedia: avatarMedia,
    membersCount: membersCount,
    joinMode: joinMode,
    publicName: publicName,
    approval: approval,
    isMember: isMember,
    requestPending: requestPending ?? this.requestPending,
  );
}

/// Ответ на вступление по ссылке: joined — уже участник, requested — заявка ждёт админа.
class JoinOutcome {
  const JoinOutcome(this.status, this.chatId);

  factory JoinOutcome.fromJson(Map<String, dynamic> j) =>
      JoinOutcome(j['status'] as String? ?? 'joined', j['chat_id'] as String? ?? '');

  final String status;
  final String chatId;

  bool get joined => status == 'joined';
}
