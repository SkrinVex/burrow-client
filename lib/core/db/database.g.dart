// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $AccountsTable extends Accounts
    with TableInfo<$AccountsTable, AccountRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AccountsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _usernameMeta = const VerificationMeta(
    'username',
  );
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
    'username',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _domainMeta = const VerificationMeta('domain');
  @override
  late final GeneratedColumn<String> domain = GeneratedColumn<String>(
    'domain',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _apiBaseMeta = const VerificationMeta(
    'apiBase',
  );
  @override
  late final GeneratedColumn<String> apiBase = GeneratedColumn<String>(
    'api_base',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastSeqMeta = const VerificationMeta(
    'lastSeq',
  );
  @override
  late final GeneratedColumn<int> lastSeq = GeneratedColumn<int>(
    'last_seq',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    userId,
    username,
    domain,
    apiBase,
    lastSeq,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'accounts';
  @override
  VerificationContext validateIntegrity(
    Insertable<AccountRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('username')) {
      context.handle(
        _usernameMeta,
        username.isAcceptableOrUnknown(data['username']!, _usernameMeta),
      );
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    if (data.containsKey('domain')) {
      context.handle(
        _domainMeta,
        domain.isAcceptableOrUnknown(data['domain']!, _domainMeta),
      );
    } else if (isInserting) {
      context.missing(_domainMeta);
    }
    if (data.containsKey('api_base')) {
      context.handle(
        _apiBaseMeta,
        apiBase.isAcceptableOrUnknown(data['api_base']!, _apiBaseMeta),
      );
    } else if (isInserting) {
      context.missing(_apiBaseMeta);
    }
    if (data.containsKey('last_seq')) {
      context.handle(
        _lastSeqMeta,
        lastSeq.isAcceptableOrUnknown(data['last_seq']!, _lastSeqMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AccountRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AccountRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      username: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}username'],
      )!,
      domain: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}domain'],
      )!,
      apiBase: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}api_base'],
      )!,
      lastSeq: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_seq'],
      )!,
    );
  }

  @override
  $AccountsTable createAlias(String alias) {
    return $AccountsTable(attachedDatabase, alias);
  }
}

class AccountRow extends DataClass implements Insertable<AccountRow> {
  final String id;
  final String userId;
  final String username;
  final String domain;
  final String apiBase;
  final int lastSeq;
  const AccountRow({
    required this.id,
    required this.userId,
    required this.username,
    required this.domain,
    required this.apiBase,
    required this.lastSeq,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['user_id'] = Variable<String>(userId);
    map['username'] = Variable<String>(username);
    map['domain'] = Variable<String>(domain);
    map['api_base'] = Variable<String>(apiBase);
    map['last_seq'] = Variable<int>(lastSeq);
    return map;
  }

  AccountsCompanion toCompanion(bool nullToAbsent) {
    return AccountsCompanion(
      id: Value(id),
      userId: Value(userId),
      username: Value(username),
      domain: Value(domain),
      apiBase: Value(apiBase),
      lastSeq: Value(lastSeq),
    );
  }

  factory AccountRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AccountRow(
      id: serializer.fromJson<String>(json['id']),
      userId: serializer.fromJson<String>(json['userId']),
      username: serializer.fromJson<String>(json['username']),
      domain: serializer.fromJson<String>(json['domain']),
      apiBase: serializer.fromJson<String>(json['apiBase']),
      lastSeq: serializer.fromJson<int>(json['lastSeq']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'userId': serializer.toJson<String>(userId),
      'username': serializer.toJson<String>(username),
      'domain': serializer.toJson<String>(domain),
      'apiBase': serializer.toJson<String>(apiBase),
      'lastSeq': serializer.toJson<int>(lastSeq),
    };
  }

  AccountRow copyWith({
    String? id,
    String? userId,
    String? username,
    String? domain,
    String? apiBase,
    int? lastSeq,
  }) => AccountRow(
    id: id ?? this.id,
    userId: userId ?? this.userId,
    username: username ?? this.username,
    domain: domain ?? this.domain,
    apiBase: apiBase ?? this.apiBase,
    lastSeq: lastSeq ?? this.lastSeq,
  );
  AccountRow copyWithCompanion(AccountsCompanion data) {
    return AccountRow(
      id: data.id.present ? data.id.value : this.id,
      userId: data.userId.present ? data.userId.value : this.userId,
      username: data.username.present ? data.username.value : this.username,
      domain: data.domain.present ? data.domain.value : this.domain,
      apiBase: data.apiBase.present ? data.apiBase.value : this.apiBase,
      lastSeq: data.lastSeq.present ? data.lastSeq.value : this.lastSeq,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AccountRow(')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('username: $username, ')
          ..write('domain: $domain, ')
          ..write('apiBase: $apiBase, ')
          ..write('lastSeq: $lastSeq')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, userId, username, domain, apiBase, lastSeq);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AccountRow &&
          other.id == this.id &&
          other.userId == this.userId &&
          other.username == this.username &&
          other.domain == this.domain &&
          other.apiBase == this.apiBase &&
          other.lastSeq == this.lastSeq);
}

class AccountsCompanion extends UpdateCompanion<AccountRow> {
  final Value<String> id;
  final Value<String> userId;
  final Value<String> username;
  final Value<String> domain;
  final Value<String> apiBase;
  final Value<int> lastSeq;
  final Value<int> rowid;
  const AccountsCompanion({
    this.id = const Value.absent(),
    this.userId = const Value.absent(),
    this.username = const Value.absent(),
    this.domain = const Value.absent(),
    this.apiBase = const Value.absent(),
    this.lastSeq = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AccountsCompanion.insert({
    required String id,
    required String userId,
    required String username,
    required String domain,
    required String apiBase,
    this.lastSeq = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       userId = Value(userId),
       username = Value(username),
       domain = Value(domain),
       apiBase = Value(apiBase);
  static Insertable<AccountRow> custom({
    Expression<String>? id,
    Expression<String>? userId,
    Expression<String>? username,
    Expression<String>? domain,
    Expression<String>? apiBase,
    Expression<int>? lastSeq,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (userId != null) 'user_id': userId,
      if (username != null) 'username': username,
      if (domain != null) 'domain': domain,
      if (apiBase != null) 'api_base': apiBase,
      if (lastSeq != null) 'last_seq': lastSeq,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AccountsCompanion copyWith({
    Value<String>? id,
    Value<String>? userId,
    Value<String>? username,
    Value<String>? domain,
    Value<String>? apiBase,
    Value<int>? lastSeq,
    Value<int>? rowid,
  }) {
    return AccountsCompanion(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      username: username ?? this.username,
      domain: domain ?? this.domain,
      apiBase: apiBase ?? this.apiBase,
      lastSeq: lastSeq ?? this.lastSeq,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (domain.present) {
      map['domain'] = Variable<String>(domain.value);
    }
    if (apiBase.present) {
      map['api_base'] = Variable<String>(apiBase.value);
    }
    if (lastSeq.present) {
      map['last_seq'] = Variable<int>(lastSeq.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AccountsCompanion(')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('username: $username, ')
          ..write('domain: $domain, ')
          ..write('apiBase: $apiBase, ')
          ..write('lastSeq: $lastSeq, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ChatsTable extends Chats with TableInfo<$ChatsTable, ChatRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChatsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _peerIdMeta = const VerificationMeta('peerId');
  @override
  late final GeneratedColumn<String> peerId = GeneratedColumn<String>(
    'peer_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _peerAddressMeta = const VerificationMeta(
    'peerAddress',
  );
  @override
  late final GeneratedColumn<String> peerAddress = GeneratedColumn<String>(
    'peer_address',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _peerNameMeta = const VerificationMeta(
    'peerName',
  );
  @override
  late final GeneratedColumn<String> peerName = GeneratedColumn<String>(
    'peer_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastChatSeqMeta = const VerificationMeta(
    'lastChatSeq',
  );
  @override
  late final GeneratedColumn<int> lastChatSeq = GeneratedColumn<int>(
    'last_chat_seq',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _readUpToMeta = const VerificationMeta(
    'readUpTo',
  );
  @override
  late final GeneratedColumn<int> readUpTo = GeneratedColumn<int>(
    'read_up_to',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _peerReadUpToMeta = const VerificationMeta(
    'peerReadUpTo',
  );
  @override
  late final GeneratedColumn<int> peerReadUpTo = GeneratedColumn<int>(
    'peer_read_up_to',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _unreadMeta = const VerificationMeta('unread');
  @override
  late final GeneratedColumn<int> unread = GeneratedColumn<int>(
    'unread',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _unreadMentionsMeta = const VerificationMeta(
    'unreadMentions',
  );
  @override
  late final GeneratedColumn<int> unreadMentions = GeneratedColumn<int>(
    'unread_mentions',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pinPositionMeta = const VerificationMeta(
    'pinPosition',
  );
  @override
  late final GeneratedColumn<int> pinPosition = GeneratedColumn<int>(
    'pin_position',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pinnedMeta = const VerificationMeta('pinned');
  @override
  late final GeneratedColumn<bool> pinned = GeneratedColumn<bool>(
    'pinned',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("pinned" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('member'),
  );
  static const VerificationMeta _lastTextMeta = const VerificationMeta(
    'lastText',
  );
  @override
  late final GeneratedColumn<String> lastText = GeneratedColumn<String>(
    'last_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _lastAtMeta = const VerificationMeta('lastAt');
  @override
  late final GeneratedColumn<int> lastAt = GeneratedColumn<int>(
    'last_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _aboutMeta = const VerificationMeta('about');
  @override
  late final GeneratedColumn<String> about = GeneratedColumn<String>(
    'about',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _avatarMediaMeta = const VerificationMeta(
    'avatarMedia',
  );
  @override
  late final GeneratedColumn<String> avatarMedia = GeneratedColumn<String>(
    'avatar_media',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _peerAvatarMeta = const VerificationMeta(
    'peerAvatar',
  );
  @override
  late final GeneratedColumn<String> peerAvatar = GeneratedColumn<String>(
    'peer_avatar',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _memberCountMeta = const VerificationMeta(
    'memberCount',
  );
  @override
  late final GeneratedColumn<int> memberCount = GeneratedColumn<int>(
    'member_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _mutedUntilMeta = const VerificationMeta(
    'mutedUntil',
  );
  @override
  late final GeneratedColumn<int> mutedUntil = GeneratedColumn<int>(
    'muted_until',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _archivedMeta = const VerificationMeta(
    'archived',
  );
  @override
  late final GeneratedColumn<bool> archived = GeneratedColumn<bool>(
    'archived',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("archived" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _lastSenderIdMeta = const VerificationMeta(
    'lastSenderId',
  );
  @override
  late final GeneratedColumn<String> lastSenderId = GeneratedColumn<String>(
    'last_sender_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _myTagMeta = const VerificationMeta('myTag');
  @override
  late final GeneratedColumn<String> myTag = GeneratedColumn<String>(
    'my_tag',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _myTagColorMeta = const VerificationMeta(
    'myTagColor',
  );
  @override
  late final GeneratedColumn<String> myTagColor = GeneratedColumn<String>(
    'my_tag_color',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _myPrivilegesJsonMeta = const VerificationMeta(
    'myPrivilegesJson',
  );
  @override
  late final GeneratedColumn<String> myPrivilegesJson = GeneratedColumn<String>(
    'my_privileges_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    id,
    type,
    title,
    peerId,
    peerAddress,
    peerName,
    lastChatSeq,
    readUpTo,
    peerReadUpTo,
    unread,
    unreadMentions,
    pinPosition,
    pinned,
    role,
    lastText,
    lastAt,
    about,
    avatarMedia,
    peerAvatar,
    memberCount,
    mutedUntil,
    archived,
    lastSenderId,
    myTag,
    myTagColor,
    myPrivilegesJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chats';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChatRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    }
    if (data.containsKey('peer_id')) {
      context.handle(
        _peerIdMeta,
        peerId.isAcceptableOrUnknown(data['peer_id']!, _peerIdMeta),
      );
    }
    if (data.containsKey('peer_address')) {
      context.handle(
        _peerAddressMeta,
        peerAddress.isAcceptableOrUnknown(
          data['peer_address']!,
          _peerAddressMeta,
        ),
      );
    }
    if (data.containsKey('peer_name')) {
      context.handle(
        _peerNameMeta,
        peerName.isAcceptableOrUnknown(data['peer_name']!, _peerNameMeta),
      );
    }
    if (data.containsKey('last_chat_seq')) {
      context.handle(
        _lastChatSeqMeta,
        lastChatSeq.isAcceptableOrUnknown(
          data['last_chat_seq']!,
          _lastChatSeqMeta,
        ),
      );
    }
    if (data.containsKey('read_up_to')) {
      context.handle(
        _readUpToMeta,
        readUpTo.isAcceptableOrUnknown(data['read_up_to']!, _readUpToMeta),
      );
    }
    if (data.containsKey('peer_read_up_to')) {
      context.handle(
        _peerReadUpToMeta,
        peerReadUpTo.isAcceptableOrUnknown(
          data['peer_read_up_to']!,
          _peerReadUpToMeta,
        ),
      );
    }
    if (data.containsKey('unread')) {
      context.handle(
        _unreadMeta,
        unread.isAcceptableOrUnknown(data['unread']!, _unreadMeta),
      );
    }
    if (data.containsKey('unread_mentions')) {
      context.handle(
        _unreadMentionsMeta,
        unreadMentions.isAcceptableOrUnknown(
          data['unread_mentions']!,
          _unreadMentionsMeta,
        ),
      );
    }
    if (data.containsKey('pin_position')) {
      context.handle(
        _pinPositionMeta,
        pinPosition.isAcceptableOrUnknown(
          data['pin_position']!,
          _pinPositionMeta,
        ),
      );
    }
    if (data.containsKey('pinned')) {
      context.handle(
        _pinnedMeta,
        pinned.isAcceptableOrUnknown(data['pinned']!, _pinnedMeta),
      );
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    }
    if (data.containsKey('last_text')) {
      context.handle(
        _lastTextMeta,
        lastText.isAcceptableOrUnknown(data['last_text']!, _lastTextMeta),
      );
    }
    if (data.containsKey('last_at')) {
      context.handle(
        _lastAtMeta,
        lastAt.isAcceptableOrUnknown(data['last_at']!, _lastAtMeta),
      );
    }
    if (data.containsKey('about')) {
      context.handle(
        _aboutMeta,
        about.isAcceptableOrUnknown(data['about']!, _aboutMeta),
      );
    }
    if (data.containsKey('avatar_media')) {
      context.handle(
        _avatarMediaMeta,
        avatarMedia.isAcceptableOrUnknown(
          data['avatar_media']!,
          _avatarMediaMeta,
        ),
      );
    }
    if (data.containsKey('peer_avatar')) {
      context.handle(
        _peerAvatarMeta,
        peerAvatar.isAcceptableOrUnknown(data['peer_avatar']!, _peerAvatarMeta),
      );
    }
    if (data.containsKey('member_count')) {
      context.handle(
        _memberCountMeta,
        memberCount.isAcceptableOrUnknown(
          data['member_count']!,
          _memberCountMeta,
        ),
      );
    }
    if (data.containsKey('muted_until')) {
      context.handle(
        _mutedUntilMeta,
        mutedUntil.isAcceptableOrUnknown(data['muted_until']!, _mutedUntilMeta),
      );
    }
    if (data.containsKey('archived')) {
      context.handle(
        _archivedMeta,
        archived.isAcceptableOrUnknown(data['archived']!, _archivedMeta),
      );
    }
    if (data.containsKey('last_sender_id')) {
      context.handle(
        _lastSenderIdMeta,
        lastSenderId.isAcceptableOrUnknown(
          data['last_sender_id']!,
          _lastSenderIdMeta,
        ),
      );
    }
    if (data.containsKey('my_tag')) {
      context.handle(
        _myTagMeta,
        myTag.isAcceptableOrUnknown(data['my_tag']!, _myTagMeta),
      );
    }
    if (data.containsKey('my_tag_color')) {
      context.handle(
        _myTagColorMeta,
        myTagColor.isAcceptableOrUnknown(
          data['my_tag_color']!,
          _myTagColorMeta,
        ),
      );
    }
    if (data.containsKey('my_privileges_json')) {
      context.handle(
        _myPrivilegesJsonMeta,
        myPrivilegesJson.isAcceptableOrUnknown(
          data['my_privileges_json']!,
          _myPrivilegesJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, id};
  @override
  ChatRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChatRow(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      peerId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_id'],
      ),
      peerAddress: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_address'],
      ),
      peerName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_name'],
      ),
      lastChatSeq: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_chat_seq'],
      )!,
      readUpTo: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}read_up_to'],
      )!,
      peerReadUpTo: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}peer_read_up_to'],
      )!,
      unread: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unread'],
      )!,
      unreadMentions: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unread_mentions'],
      )!,
      pinPosition: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}pin_position'],
      ),
      pinned: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pinned'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}role'],
      )!,
      lastText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_text'],
      )!,
      lastAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_at'],
      )!,
      about: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about'],
      )!,
      avatarMedia: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}avatar_media'],
      ),
      peerAvatar: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_avatar'],
      ),
      memberCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}member_count'],
      )!,
      mutedUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}muted_until'],
      )!,
      archived: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}archived'],
      )!,
      lastSenderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_sender_id'],
      ),
      myTag: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_tag'],
      )!,
      myTagColor: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_tag_color'],
      )!,
      myPrivilegesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_privileges_json'],
      )!,
    );
  }

  @override
  $ChatsTable createAlias(String alias) {
    return $ChatsTable(attachedDatabase, alias);
  }
}

class ChatRow extends DataClass implements Insertable<ChatRow> {
  final String accountId;
  final String id;
  final String type;
  final String title;
  final String? peerId;
  final String? peerAddress;
  final String? peerName;
  final int lastChatSeq;
  final int readUpTo;
  final int peerReadUpTo;
  final int unread;
  final int unreadMentions;
  final int? pinPosition;
  final bool pinned;
  final String role;
  final String lastText;
  final int lastAt;
  final String about;
  final String? avatarMedia;
  final String? peerAvatar;
  final int memberCount;
  final int mutedUntil;
  final bool archived;
  final String? lastSenderId;
  final String myTag;
  final String myTagColor;
  final String myPrivilegesJson;
  const ChatRow({
    required this.accountId,
    required this.id,
    required this.type,
    required this.title,
    this.peerId,
    this.peerAddress,
    this.peerName,
    required this.lastChatSeq,
    required this.readUpTo,
    required this.peerReadUpTo,
    required this.unread,
    required this.unreadMentions,
    this.pinPosition,
    required this.pinned,
    required this.role,
    required this.lastText,
    required this.lastAt,
    required this.about,
    this.avatarMedia,
    this.peerAvatar,
    required this.memberCount,
    required this.mutedUntil,
    required this.archived,
    this.lastSenderId,
    required this.myTag,
    required this.myTagColor,
    required this.myPrivilegesJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['id'] = Variable<String>(id);
    map['type'] = Variable<String>(type);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || peerId != null) {
      map['peer_id'] = Variable<String>(peerId);
    }
    if (!nullToAbsent || peerAddress != null) {
      map['peer_address'] = Variable<String>(peerAddress);
    }
    if (!nullToAbsent || peerName != null) {
      map['peer_name'] = Variable<String>(peerName);
    }
    map['last_chat_seq'] = Variable<int>(lastChatSeq);
    map['read_up_to'] = Variable<int>(readUpTo);
    map['peer_read_up_to'] = Variable<int>(peerReadUpTo);
    map['unread'] = Variable<int>(unread);
    map['unread_mentions'] = Variable<int>(unreadMentions);
    if (!nullToAbsent || pinPosition != null) {
      map['pin_position'] = Variable<int>(pinPosition);
    }
    map['pinned'] = Variable<bool>(pinned);
    map['role'] = Variable<String>(role);
    map['last_text'] = Variable<String>(lastText);
    map['last_at'] = Variable<int>(lastAt);
    map['about'] = Variable<String>(about);
    if (!nullToAbsent || avatarMedia != null) {
      map['avatar_media'] = Variable<String>(avatarMedia);
    }
    if (!nullToAbsent || peerAvatar != null) {
      map['peer_avatar'] = Variable<String>(peerAvatar);
    }
    map['member_count'] = Variable<int>(memberCount);
    map['muted_until'] = Variable<int>(mutedUntil);
    map['archived'] = Variable<bool>(archived);
    if (!nullToAbsent || lastSenderId != null) {
      map['last_sender_id'] = Variable<String>(lastSenderId);
    }
    map['my_tag'] = Variable<String>(myTag);
    map['my_tag_color'] = Variable<String>(myTagColor);
    map['my_privileges_json'] = Variable<String>(myPrivilegesJson);
    return map;
  }

  ChatsCompanion toCompanion(bool nullToAbsent) {
    return ChatsCompanion(
      accountId: Value(accountId),
      id: Value(id),
      type: Value(type),
      title: Value(title),
      peerId: peerId == null && nullToAbsent
          ? const Value.absent()
          : Value(peerId),
      peerAddress: peerAddress == null && nullToAbsent
          ? const Value.absent()
          : Value(peerAddress),
      peerName: peerName == null && nullToAbsent
          ? const Value.absent()
          : Value(peerName),
      lastChatSeq: Value(lastChatSeq),
      readUpTo: Value(readUpTo),
      peerReadUpTo: Value(peerReadUpTo),
      unread: Value(unread),
      unreadMentions: Value(unreadMentions),
      pinPosition: pinPosition == null && nullToAbsent
          ? const Value.absent()
          : Value(pinPosition),
      pinned: Value(pinned),
      role: Value(role),
      lastText: Value(lastText),
      lastAt: Value(lastAt),
      about: Value(about),
      avatarMedia: avatarMedia == null && nullToAbsent
          ? const Value.absent()
          : Value(avatarMedia),
      peerAvatar: peerAvatar == null && nullToAbsent
          ? const Value.absent()
          : Value(peerAvatar),
      memberCount: Value(memberCount),
      mutedUntil: Value(mutedUntil),
      archived: Value(archived),
      lastSenderId: lastSenderId == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSenderId),
      myTag: Value(myTag),
      myTagColor: Value(myTagColor),
      myPrivilegesJson: Value(myPrivilegesJson),
    );
  }

  factory ChatRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChatRow(
      accountId: serializer.fromJson<String>(json['accountId']),
      id: serializer.fromJson<String>(json['id']),
      type: serializer.fromJson<String>(json['type']),
      title: serializer.fromJson<String>(json['title']),
      peerId: serializer.fromJson<String?>(json['peerId']),
      peerAddress: serializer.fromJson<String?>(json['peerAddress']),
      peerName: serializer.fromJson<String?>(json['peerName']),
      lastChatSeq: serializer.fromJson<int>(json['lastChatSeq']),
      readUpTo: serializer.fromJson<int>(json['readUpTo']),
      peerReadUpTo: serializer.fromJson<int>(json['peerReadUpTo']),
      unread: serializer.fromJson<int>(json['unread']),
      unreadMentions: serializer.fromJson<int>(json['unreadMentions']),
      pinPosition: serializer.fromJson<int?>(json['pinPosition']),
      pinned: serializer.fromJson<bool>(json['pinned']),
      role: serializer.fromJson<String>(json['role']),
      lastText: serializer.fromJson<String>(json['lastText']),
      lastAt: serializer.fromJson<int>(json['lastAt']),
      about: serializer.fromJson<String>(json['about']),
      avatarMedia: serializer.fromJson<String?>(json['avatarMedia']),
      peerAvatar: serializer.fromJson<String?>(json['peerAvatar']),
      memberCount: serializer.fromJson<int>(json['memberCount']),
      mutedUntil: serializer.fromJson<int>(json['mutedUntil']),
      archived: serializer.fromJson<bool>(json['archived']),
      lastSenderId: serializer.fromJson<String?>(json['lastSenderId']),
      myTag: serializer.fromJson<String>(json['myTag']),
      myTagColor: serializer.fromJson<String>(json['myTagColor']),
      myPrivilegesJson: serializer.fromJson<String>(json['myPrivilegesJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'id': serializer.toJson<String>(id),
      'type': serializer.toJson<String>(type),
      'title': serializer.toJson<String>(title),
      'peerId': serializer.toJson<String?>(peerId),
      'peerAddress': serializer.toJson<String?>(peerAddress),
      'peerName': serializer.toJson<String?>(peerName),
      'lastChatSeq': serializer.toJson<int>(lastChatSeq),
      'readUpTo': serializer.toJson<int>(readUpTo),
      'peerReadUpTo': serializer.toJson<int>(peerReadUpTo),
      'unread': serializer.toJson<int>(unread),
      'unreadMentions': serializer.toJson<int>(unreadMentions),
      'pinPosition': serializer.toJson<int?>(pinPosition),
      'pinned': serializer.toJson<bool>(pinned),
      'role': serializer.toJson<String>(role),
      'lastText': serializer.toJson<String>(lastText),
      'lastAt': serializer.toJson<int>(lastAt),
      'about': serializer.toJson<String>(about),
      'avatarMedia': serializer.toJson<String?>(avatarMedia),
      'peerAvatar': serializer.toJson<String?>(peerAvatar),
      'memberCount': serializer.toJson<int>(memberCount),
      'mutedUntil': serializer.toJson<int>(mutedUntil),
      'archived': serializer.toJson<bool>(archived),
      'lastSenderId': serializer.toJson<String?>(lastSenderId),
      'myTag': serializer.toJson<String>(myTag),
      'myTagColor': serializer.toJson<String>(myTagColor),
      'myPrivilegesJson': serializer.toJson<String>(myPrivilegesJson),
    };
  }

  ChatRow copyWith({
    String? accountId,
    String? id,
    String? type,
    String? title,
    Value<String?> peerId = const Value.absent(),
    Value<String?> peerAddress = const Value.absent(),
    Value<String?> peerName = const Value.absent(),
    int? lastChatSeq,
    int? readUpTo,
    int? peerReadUpTo,
    int? unread,
    int? unreadMentions,
    Value<int?> pinPosition = const Value.absent(),
    bool? pinned,
    String? role,
    String? lastText,
    int? lastAt,
    String? about,
    Value<String?> avatarMedia = const Value.absent(),
    Value<String?> peerAvatar = const Value.absent(),
    int? memberCount,
    int? mutedUntil,
    bool? archived,
    Value<String?> lastSenderId = const Value.absent(),
    String? myTag,
    String? myTagColor,
    String? myPrivilegesJson,
  }) => ChatRow(
    accountId: accountId ?? this.accountId,
    id: id ?? this.id,
    type: type ?? this.type,
    title: title ?? this.title,
    peerId: peerId.present ? peerId.value : this.peerId,
    peerAddress: peerAddress.present ? peerAddress.value : this.peerAddress,
    peerName: peerName.present ? peerName.value : this.peerName,
    lastChatSeq: lastChatSeq ?? this.lastChatSeq,
    readUpTo: readUpTo ?? this.readUpTo,
    peerReadUpTo: peerReadUpTo ?? this.peerReadUpTo,
    unread: unread ?? this.unread,
    unreadMentions: unreadMentions ?? this.unreadMentions,
    pinPosition: pinPosition.present ? pinPosition.value : this.pinPosition,
    pinned: pinned ?? this.pinned,
    role: role ?? this.role,
    lastText: lastText ?? this.lastText,
    lastAt: lastAt ?? this.lastAt,
    about: about ?? this.about,
    avatarMedia: avatarMedia.present ? avatarMedia.value : this.avatarMedia,
    peerAvatar: peerAvatar.present ? peerAvatar.value : this.peerAvatar,
    memberCount: memberCount ?? this.memberCount,
    mutedUntil: mutedUntil ?? this.mutedUntil,
    archived: archived ?? this.archived,
    lastSenderId: lastSenderId.present ? lastSenderId.value : this.lastSenderId,
    myTag: myTag ?? this.myTag,
    myTagColor: myTagColor ?? this.myTagColor,
    myPrivilegesJson: myPrivilegesJson ?? this.myPrivilegesJson,
  );
  ChatRow copyWithCompanion(ChatsCompanion data) {
    return ChatRow(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      id: data.id.present ? data.id.value : this.id,
      type: data.type.present ? data.type.value : this.type,
      title: data.title.present ? data.title.value : this.title,
      peerId: data.peerId.present ? data.peerId.value : this.peerId,
      peerAddress: data.peerAddress.present
          ? data.peerAddress.value
          : this.peerAddress,
      peerName: data.peerName.present ? data.peerName.value : this.peerName,
      lastChatSeq: data.lastChatSeq.present
          ? data.lastChatSeq.value
          : this.lastChatSeq,
      readUpTo: data.readUpTo.present ? data.readUpTo.value : this.readUpTo,
      peerReadUpTo: data.peerReadUpTo.present
          ? data.peerReadUpTo.value
          : this.peerReadUpTo,
      unread: data.unread.present ? data.unread.value : this.unread,
      unreadMentions: data.unreadMentions.present
          ? data.unreadMentions.value
          : this.unreadMentions,
      pinPosition: data.pinPosition.present
          ? data.pinPosition.value
          : this.pinPosition,
      pinned: data.pinned.present ? data.pinned.value : this.pinned,
      role: data.role.present ? data.role.value : this.role,
      lastText: data.lastText.present ? data.lastText.value : this.lastText,
      lastAt: data.lastAt.present ? data.lastAt.value : this.lastAt,
      about: data.about.present ? data.about.value : this.about,
      avatarMedia: data.avatarMedia.present
          ? data.avatarMedia.value
          : this.avatarMedia,
      peerAvatar: data.peerAvatar.present
          ? data.peerAvatar.value
          : this.peerAvatar,
      memberCount: data.memberCount.present
          ? data.memberCount.value
          : this.memberCount,
      mutedUntil: data.mutedUntil.present
          ? data.mutedUntil.value
          : this.mutedUntil,
      archived: data.archived.present ? data.archived.value : this.archived,
      lastSenderId: data.lastSenderId.present
          ? data.lastSenderId.value
          : this.lastSenderId,
      myTag: data.myTag.present ? data.myTag.value : this.myTag,
      myTagColor: data.myTagColor.present
          ? data.myTagColor.value
          : this.myTagColor,
      myPrivilegesJson: data.myPrivilegesJson.present
          ? data.myPrivilegesJson.value
          : this.myPrivilegesJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChatRow(')
          ..write('accountId: $accountId, ')
          ..write('id: $id, ')
          ..write('type: $type, ')
          ..write('title: $title, ')
          ..write('peerId: $peerId, ')
          ..write('peerAddress: $peerAddress, ')
          ..write('peerName: $peerName, ')
          ..write('lastChatSeq: $lastChatSeq, ')
          ..write('readUpTo: $readUpTo, ')
          ..write('peerReadUpTo: $peerReadUpTo, ')
          ..write('unread: $unread, ')
          ..write('unreadMentions: $unreadMentions, ')
          ..write('pinPosition: $pinPosition, ')
          ..write('pinned: $pinned, ')
          ..write('role: $role, ')
          ..write('lastText: $lastText, ')
          ..write('lastAt: $lastAt, ')
          ..write('about: $about, ')
          ..write('avatarMedia: $avatarMedia, ')
          ..write('peerAvatar: $peerAvatar, ')
          ..write('memberCount: $memberCount, ')
          ..write('mutedUntil: $mutedUntil, ')
          ..write('archived: $archived, ')
          ..write('lastSenderId: $lastSenderId, ')
          ..write('myTag: $myTag, ')
          ..write('myTagColor: $myTagColor, ')
          ..write('myPrivilegesJson: $myPrivilegesJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    accountId,
    id,
    type,
    title,
    peerId,
    peerAddress,
    peerName,
    lastChatSeq,
    readUpTo,
    peerReadUpTo,
    unread,
    unreadMentions,
    pinPosition,
    pinned,
    role,
    lastText,
    lastAt,
    about,
    avatarMedia,
    peerAvatar,
    memberCount,
    mutedUntil,
    archived,
    lastSenderId,
    myTag,
    myTagColor,
    myPrivilegesJson,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChatRow &&
          other.accountId == this.accountId &&
          other.id == this.id &&
          other.type == this.type &&
          other.title == this.title &&
          other.peerId == this.peerId &&
          other.peerAddress == this.peerAddress &&
          other.peerName == this.peerName &&
          other.lastChatSeq == this.lastChatSeq &&
          other.readUpTo == this.readUpTo &&
          other.peerReadUpTo == this.peerReadUpTo &&
          other.unread == this.unread &&
          other.unreadMentions == this.unreadMentions &&
          other.pinPosition == this.pinPosition &&
          other.pinned == this.pinned &&
          other.role == this.role &&
          other.lastText == this.lastText &&
          other.lastAt == this.lastAt &&
          other.about == this.about &&
          other.avatarMedia == this.avatarMedia &&
          other.peerAvatar == this.peerAvatar &&
          other.memberCount == this.memberCount &&
          other.mutedUntil == this.mutedUntil &&
          other.archived == this.archived &&
          other.lastSenderId == this.lastSenderId &&
          other.myTag == this.myTag &&
          other.myTagColor == this.myTagColor &&
          other.myPrivilegesJson == this.myPrivilegesJson);
}

class ChatsCompanion extends UpdateCompanion<ChatRow> {
  final Value<String> accountId;
  final Value<String> id;
  final Value<String> type;
  final Value<String> title;
  final Value<String?> peerId;
  final Value<String?> peerAddress;
  final Value<String?> peerName;
  final Value<int> lastChatSeq;
  final Value<int> readUpTo;
  final Value<int> peerReadUpTo;
  final Value<int> unread;
  final Value<int> unreadMentions;
  final Value<int?> pinPosition;
  final Value<bool> pinned;
  final Value<String> role;
  final Value<String> lastText;
  final Value<int> lastAt;
  final Value<String> about;
  final Value<String?> avatarMedia;
  final Value<String?> peerAvatar;
  final Value<int> memberCount;
  final Value<int> mutedUntil;
  final Value<bool> archived;
  final Value<String?> lastSenderId;
  final Value<String> myTag;
  final Value<String> myTagColor;
  final Value<String> myPrivilegesJson;
  final Value<int> rowid;
  const ChatsCompanion({
    this.accountId = const Value.absent(),
    this.id = const Value.absent(),
    this.type = const Value.absent(),
    this.title = const Value.absent(),
    this.peerId = const Value.absent(),
    this.peerAddress = const Value.absent(),
    this.peerName = const Value.absent(),
    this.lastChatSeq = const Value.absent(),
    this.readUpTo = const Value.absent(),
    this.peerReadUpTo = const Value.absent(),
    this.unread = const Value.absent(),
    this.unreadMentions = const Value.absent(),
    this.pinPosition = const Value.absent(),
    this.pinned = const Value.absent(),
    this.role = const Value.absent(),
    this.lastText = const Value.absent(),
    this.lastAt = const Value.absent(),
    this.about = const Value.absent(),
    this.avatarMedia = const Value.absent(),
    this.peerAvatar = const Value.absent(),
    this.memberCount = const Value.absent(),
    this.mutedUntil = const Value.absent(),
    this.archived = const Value.absent(),
    this.lastSenderId = const Value.absent(),
    this.myTag = const Value.absent(),
    this.myTagColor = const Value.absent(),
    this.myPrivilegesJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChatsCompanion.insert({
    required String accountId,
    required String id,
    required String type,
    this.title = const Value.absent(),
    this.peerId = const Value.absent(),
    this.peerAddress = const Value.absent(),
    this.peerName = const Value.absent(),
    this.lastChatSeq = const Value.absent(),
    this.readUpTo = const Value.absent(),
    this.peerReadUpTo = const Value.absent(),
    this.unread = const Value.absent(),
    this.unreadMentions = const Value.absent(),
    this.pinPosition = const Value.absent(),
    this.pinned = const Value.absent(),
    this.role = const Value.absent(),
    this.lastText = const Value.absent(),
    this.lastAt = const Value.absent(),
    this.about = const Value.absent(),
    this.avatarMedia = const Value.absent(),
    this.peerAvatar = const Value.absent(),
    this.memberCount = const Value.absent(),
    this.mutedUntil = const Value.absent(),
    this.archived = const Value.absent(),
    this.lastSenderId = const Value.absent(),
    this.myTag = const Value.absent(),
    this.myTagColor = const Value.absent(),
    this.myPrivilegesJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       id = Value(id),
       type = Value(type);
  static Insertable<ChatRow> custom({
    Expression<String>? accountId,
    Expression<String>? id,
    Expression<String>? type,
    Expression<String>? title,
    Expression<String>? peerId,
    Expression<String>? peerAddress,
    Expression<String>? peerName,
    Expression<int>? lastChatSeq,
    Expression<int>? readUpTo,
    Expression<int>? peerReadUpTo,
    Expression<int>? unread,
    Expression<int>? unreadMentions,
    Expression<int>? pinPosition,
    Expression<bool>? pinned,
    Expression<String>? role,
    Expression<String>? lastText,
    Expression<int>? lastAt,
    Expression<String>? about,
    Expression<String>? avatarMedia,
    Expression<String>? peerAvatar,
    Expression<int>? memberCount,
    Expression<int>? mutedUntil,
    Expression<bool>? archived,
    Expression<String>? lastSenderId,
    Expression<String>? myTag,
    Expression<String>? myTagColor,
    Expression<String>? myPrivilegesJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (id != null) 'id': id,
      if (type != null) 'type': type,
      if (title != null) 'title': title,
      if (peerId != null) 'peer_id': peerId,
      if (peerAddress != null) 'peer_address': peerAddress,
      if (peerName != null) 'peer_name': peerName,
      if (lastChatSeq != null) 'last_chat_seq': lastChatSeq,
      if (readUpTo != null) 'read_up_to': readUpTo,
      if (peerReadUpTo != null) 'peer_read_up_to': peerReadUpTo,
      if (unread != null) 'unread': unread,
      if (unreadMentions != null) 'unread_mentions': unreadMentions,
      if (pinPosition != null) 'pin_position': pinPosition,
      if (pinned != null) 'pinned': pinned,
      if (role != null) 'role': role,
      if (lastText != null) 'last_text': lastText,
      if (lastAt != null) 'last_at': lastAt,
      if (about != null) 'about': about,
      if (avatarMedia != null) 'avatar_media': avatarMedia,
      if (peerAvatar != null) 'peer_avatar': peerAvatar,
      if (memberCount != null) 'member_count': memberCount,
      if (mutedUntil != null) 'muted_until': mutedUntil,
      if (archived != null) 'archived': archived,
      if (lastSenderId != null) 'last_sender_id': lastSenderId,
      if (myTag != null) 'my_tag': myTag,
      if (myTagColor != null) 'my_tag_color': myTagColor,
      if (myPrivilegesJson != null) 'my_privileges_json': myPrivilegesJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChatsCompanion copyWith({
    Value<String>? accountId,
    Value<String>? id,
    Value<String>? type,
    Value<String>? title,
    Value<String?>? peerId,
    Value<String?>? peerAddress,
    Value<String?>? peerName,
    Value<int>? lastChatSeq,
    Value<int>? readUpTo,
    Value<int>? peerReadUpTo,
    Value<int>? unread,
    Value<int>? unreadMentions,
    Value<int?>? pinPosition,
    Value<bool>? pinned,
    Value<String>? role,
    Value<String>? lastText,
    Value<int>? lastAt,
    Value<String>? about,
    Value<String?>? avatarMedia,
    Value<String?>? peerAvatar,
    Value<int>? memberCount,
    Value<int>? mutedUntil,
    Value<bool>? archived,
    Value<String?>? lastSenderId,
    Value<String>? myTag,
    Value<String>? myTagColor,
    Value<String>? myPrivilegesJson,
    Value<int>? rowid,
  }) {
    return ChatsCompanion(
      accountId: accountId ?? this.accountId,
      id: id ?? this.id,
      type: type ?? this.type,
      title: title ?? this.title,
      peerId: peerId ?? this.peerId,
      peerAddress: peerAddress ?? this.peerAddress,
      peerName: peerName ?? this.peerName,
      lastChatSeq: lastChatSeq ?? this.lastChatSeq,
      readUpTo: readUpTo ?? this.readUpTo,
      peerReadUpTo: peerReadUpTo ?? this.peerReadUpTo,
      unread: unread ?? this.unread,
      unreadMentions: unreadMentions ?? this.unreadMentions,
      pinPosition: pinPosition ?? this.pinPosition,
      pinned: pinned ?? this.pinned,
      role: role ?? this.role,
      lastText: lastText ?? this.lastText,
      lastAt: lastAt ?? this.lastAt,
      about: about ?? this.about,
      avatarMedia: avatarMedia ?? this.avatarMedia,
      peerAvatar: peerAvatar ?? this.peerAvatar,
      memberCount: memberCount ?? this.memberCount,
      mutedUntil: mutedUntil ?? this.mutedUntil,
      archived: archived ?? this.archived,
      lastSenderId: lastSenderId ?? this.lastSenderId,
      myTag: myTag ?? this.myTag,
      myTagColor: myTagColor ?? this.myTagColor,
      myPrivilegesJson: myPrivilegesJson ?? this.myPrivilegesJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (peerId.present) {
      map['peer_id'] = Variable<String>(peerId.value);
    }
    if (peerAddress.present) {
      map['peer_address'] = Variable<String>(peerAddress.value);
    }
    if (peerName.present) {
      map['peer_name'] = Variable<String>(peerName.value);
    }
    if (lastChatSeq.present) {
      map['last_chat_seq'] = Variable<int>(lastChatSeq.value);
    }
    if (readUpTo.present) {
      map['read_up_to'] = Variable<int>(readUpTo.value);
    }
    if (peerReadUpTo.present) {
      map['peer_read_up_to'] = Variable<int>(peerReadUpTo.value);
    }
    if (unread.present) {
      map['unread'] = Variable<int>(unread.value);
    }
    if (unreadMentions.present) {
      map['unread_mentions'] = Variable<int>(unreadMentions.value);
    }
    if (pinPosition.present) {
      map['pin_position'] = Variable<int>(pinPosition.value);
    }
    if (pinned.present) {
      map['pinned'] = Variable<bool>(pinned.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (lastText.present) {
      map['last_text'] = Variable<String>(lastText.value);
    }
    if (lastAt.present) {
      map['last_at'] = Variable<int>(lastAt.value);
    }
    if (about.present) {
      map['about'] = Variable<String>(about.value);
    }
    if (avatarMedia.present) {
      map['avatar_media'] = Variable<String>(avatarMedia.value);
    }
    if (peerAvatar.present) {
      map['peer_avatar'] = Variable<String>(peerAvatar.value);
    }
    if (memberCount.present) {
      map['member_count'] = Variable<int>(memberCount.value);
    }
    if (mutedUntil.present) {
      map['muted_until'] = Variable<int>(mutedUntil.value);
    }
    if (archived.present) {
      map['archived'] = Variable<bool>(archived.value);
    }
    if (lastSenderId.present) {
      map['last_sender_id'] = Variable<String>(lastSenderId.value);
    }
    if (myTag.present) {
      map['my_tag'] = Variable<String>(myTag.value);
    }
    if (myTagColor.present) {
      map['my_tag_color'] = Variable<String>(myTagColor.value);
    }
    if (myPrivilegesJson.present) {
      map['my_privileges_json'] = Variable<String>(myPrivilegesJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChatsCompanion(')
          ..write('accountId: $accountId, ')
          ..write('id: $id, ')
          ..write('type: $type, ')
          ..write('title: $title, ')
          ..write('peerId: $peerId, ')
          ..write('peerAddress: $peerAddress, ')
          ..write('peerName: $peerName, ')
          ..write('lastChatSeq: $lastChatSeq, ')
          ..write('readUpTo: $readUpTo, ')
          ..write('peerReadUpTo: $peerReadUpTo, ')
          ..write('unread: $unread, ')
          ..write('unreadMentions: $unreadMentions, ')
          ..write('pinPosition: $pinPosition, ')
          ..write('pinned: $pinned, ')
          ..write('role: $role, ')
          ..write('lastText: $lastText, ')
          ..write('lastAt: $lastAt, ')
          ..write('about: $about, ')
          ..write('avatarMedia: $avatarMedia, ')
          ..write('peerAvatar: $peerAvatar, ')
          ..write('memberCount: $memberCount, ')
          ..write('mutedUntil: $mutedUntil, ')
          ..write('archived: $archived, ')
          ..write('lastSenderId: $lastSenderId, ')
          ..write('myTag: $myTag, ')
          ..write('myTagColor: $myTagColor, ')
          ..write('myPrivilegesJson: $myPrivilegesJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages
    with TableInfo<$MessagesTable, MessageRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _clientMsgIdMeta = const VerificationMeta(
    'clientMsgId',
  );
  @override
  late final GeneratedColumn<String> clientMsgId = GeneratedColumn<String>(
    'client_msg_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<String> chatId = GeneratedColumn<String>(
    'chat_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chatSeqMeta = const VerificationMeta(
    'chatSeq',
  );
  @override
  late final GeneratedColumn<int> chatSeq = GeneratedColumn<int>(
    'chat_seq',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _senderIdMeta = const VerificationMeta(
    'senderId',
  );
  @override
  late final GeneratedColumn<String> senderId = GeneratedColumn<String>(
    'sender_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _senderMeta = const VerificationMeta('sender');
  @override
  late final GeneratedColumn<String> sender = GeneratedColumn<String>(
    'sender',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _editedAtMeta = const VerificationMeta(
    'editedAt',
  );
  @override
  late final GeneratedColumn<int> editedAt = GeneratedColumn<int>(
    'edited_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta(
    'deleted',
  );
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("deleted" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _reactionsMeta = const VerificationMeta(
    'reactions',
  );
  @override
  late final GeneratedColumn<String> reactions = GeneratedColumn<String>(
    'reactions',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<int> status = GeneratedColumn<int>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(MsgStatus.sent),
  );
  static const VerificationMeta _replyToMeta = const VerificationMeta(
    'replyTo',
  );
  @override
  late final GeneratedColumn<String> replyTo = GeneratedColumn<String>(
    'reply_to',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reactedByMeta = const VerificationMeta(
    'reactedBy',
  );
  @override
  late final GeneratedColumn<String> reactedBy = GeneratedColumn<String>(
    'reacted_by',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _attachmentsMeta = const VerificationMeta(
    'attachments',
  );
  @override
  late final GeneratedColumn<String> attachments = GeneratedColumn<String>(
    'attachments',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _errorMeta = const VerificationMeta('error');
  @override
  late final GeneratedColumn<String> error = GeneratedColumn<String>(
    'error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _voiceListenedMeta = const VerificationMeta(
    'voiceListened',
  );
  @override
  late final GeneratedColumn<bool> voiceListened = GeneratedColumn<bool>(
    'voice_listened',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("voice_listened" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _forwardedFromMeta = const VerificationMeta(
    'forwardedFrom',
  );
  @override
  late final GeneratedColumn<String> forwardedFrom = GeneratedColumn<String>(
    'forwarded_from',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _forwardMetaJsonMeta = const VerificationMeta(
    'forwardMetaJson',
  );
  @override
  late final GeneratedColumn<String> forwardMetaJson = GeneratedColumn<String>(
    'forward_meta_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _hideForwardSenderMeta = const VerificationMeta(
    'hideForwardSender',
  );
  @override
  late final GeneratedColumn<bool> hideForwardSender = GeneratedColumn<bool>(
    'hide_forward_sender',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("hide_forward_sender" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _anonymousForwardMeta = const VerificationMeta(
    'anonymousForward',
  );
  @override
  late final GeneratedColumn<bool> anonymousForward = GeneratedColumn<bool>(
    'anonymous_forward',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("anonymous_forward" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    clientMsgId,
    id,
    chatId,
    chatSeq,
    senderId,
    sender,
    createdAt,
    editedAt,
    revision,
    deleted,
    content,
    reactions,
    status,
    replyTo,
    reactedBy,
    attachments,
    error,
    voiceListened,
    forwardedFrom,
    forwardMetaJson,
    hideForwardSender,
    anonymousForward,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<MessageRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('client_msg_id')) {
      context.handle(
        _clientMsgIdMeta,
        clientMsgId.isAcceptableOrUnknown(
          data['client_msg_id']!,
          _clientMsgIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_clientMsgIdMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('chat_id')) {
      context.handle(
        _chatIdMeta,
        chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta),
      );
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('chat_seq')) {
      context.handle(
        _chatSeqMeta,
        chatSeq.isAcceptableOrUnknown(data['chat_seq']!, _chatSeqMeta),
      );
    }
    if (data.containsKey('sender_id')) {
      context.handle(
        _senderIdMeta,
        senderId.isAcceptableOrUnknown(data['sender_id']!, _senderIdMeta),
      );
    } else if (isInserting) {
      context.missing(_senderIdMeta);
    }
    if (data.containsKey('sender')) {
      context.handle(
        _senderMeta,
        sender.isAcceptableOrUnknown(data['sender']!, _senderMeta),
      );
    } else if (isInserting) {
      context.missing(_senderMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('edited_at')) {
      context.handle(
        _editedAtMeta,
        editedAt.isAcceptableOrUnknown(data['edited_at']!, _editedAtMeta),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('deleted')) {
      context.handle(
        _deletedMeta,
        deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta),
      );
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('reactions')) {
      context.handle(
        _reactionsMeta,
        reactions.isAcceptableOrUnknown(data['reactions']!, _reactionsMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('reply_to')) {
      context.handle(
        _replyToMeta,
        replyTo.isAcceptableOrUnknown(data['reply_to']!, _replyToMeta),
      );
    }
    if (data.containsKey('reacted_by')) {
      context.handle(
        _reactedByMeta,
        reactedBy.isAcceptableOrUnknown(data['reacted_by']!, _reactedByMeta),
      );
    }
    if (data.containsKey('attachments')) {
      context.handle(
        _attachmentsMeta,
        attachments.isAcceptableOrUnknown(
          data['attachments']!,
          _attachmentsMeta,
        ),
      );
    }
    if (data.containsKey('error')) {
      context.handle(
        _errorMeta,
        error.isAcceptableOrUnknown(data['error']!, _errorMeta),
      );
    }
    if (data.containsKey('voice_listened')) {
      context.handle(
        _voiceListenedMeta,
        voiceListened.isAcceptableOrUnknown(
          data['voice_listened']!,
          _voiceListenedMeta,
        ),
      );
    }
    if (data.containsKey('forwarded_from')) {
      context.handle(
        _forwardedFromMeta,
        forwardedFrom.isAcceptableOrUnknown(
          data['forwarded_from']!,
          _forwardedFromMeta,
        ),
      );
    }
    if (data.containsKey('forward_meta_json')) {
      context.handle(
        _forwardMetaJsonMeta,
        forwardMetaJson.isAcceptableOrUnknown(
          data['forward_meta_json']!,
          _forwardMetaJsonMeta,
        ),
      );
    }
    if (data.containsKey('hide_forward_sender')) {
      context.handle(
        _hideForwardSenderMeta,
        hideForwardSender.isAcceptableOrUnknown(
          data['hide_forward_sender']!,
          _hideForwardSenderMeta,
        ),
      );
    }
    if (data.containsKey('anonymous_forward')) {
      context.handle(
        _anonymousForwardMeta,
        anonymousForward.isAcceptableOrUnknown(
          data['anonymous_forward']!,
          _anonymousForwardMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, clientMsgId};
  @override
  MessageRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MessageRow(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      clientMsgId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}client_msg_id'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      ),
      chatId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chat_id'],
      )!,
      chatSeq: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}chat_seq'],
      ),
      senderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sender_id'],
      )!,
      sender: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sender'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      editedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}edited_at'],
      ),
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      deleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}deleted'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      reactions: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reactions'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}status'],
      )!,
      replyTo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reply_to'],
      ),
      reactedBy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reacted_by'],
      )!,
      attachments: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachments'],
      )!,
      error: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error'],
      ),
      voiceListened: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}voice_listened'],
      )!,
      forwardedFrom: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}forwarded_from'],
      ),
      forwardMetaJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}forward_meta_json'],
      ),
      hideForwardSender: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}hide_forward_sender'],
      )!,
      anonymousForward: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}anonymous_forward'],
      )!,
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class MessageRow extends DataClass implements Insertable<MessageRow> {
  final String accountId;
  final String clientMsgId;
  final String? id;
  final String chatId;
  final int? chatSeq;
  final String senderId;
  final String sender;
  final int createdAt;
  final int? editedAt;
  final int revision;
  final bool deleted;
  final String content;
  final String reactions;
  final int status;
  final String? replyTo;
  final String reactedBy;
  final String attachments;
  final String? error;
  final bool voiceListened;
  final String? forwardedFrom;
  final String? forwardMetaJson;
  final bool hideForwardSender;
  final bool anonymousForward;
  const MessageRow({
    required this.accountId,
    required this.clientMsgId,
    this.id,
    required this.chatId,
    this.chatSeq,
    required this.senderId,
    required this.sender,
    required this.createdAt,
    this.editedAt,
    required this.revision,
    required this.deleted,
    required this.content,
    required this.reactions,
    required this.status,
    this.replyTo,
    required this.reactedBy,
    required this.attachments,
    this.error,
    required this.voiceListened,
    this.forwardedFrom,
    this.forwardMetaJson,
    required this.hideForwardSender,
    required this.anonymousForward,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['client_msg_id'] = Variable<String>(clientMsgId);
    if (!nullToAbsent || id != null) {
      map['id'] = Variable<String>(id);
    }
    map['chat_id'] = Variable<String>(chatId);
    if (!nullToAbsent || chatSeq != null) {
      map['chat_seq'] = Variable<int>(chatSeq);
    }
    map['sender_id'] = Variable<String>(senderId);
    map['sender'] = Variable<String>(sender);
    map['created_at'] = Variable<int>(createdAt);
    if (!nullToAbsent || editedAt != null) {
      map['edited_at'] = Variable<int>(editedAt);
    }
    map['revision'] = Variable<int>(revision);
    map['deleted'] = Variable<bool>(deleted);
    map['content'] = Variable<String>(content);
    map['reactions'] = Variable<String>(reactions);
    map['status'] = Variable<int>(status);
    if (!nullToAbsent || replyTo != null) {
      map['reply_to'] = Variable<String>(replyTo);
    }
    map['reacted_by'] = Variable<String>(reactedBy);
    map['attachments'] = Variable<String>(attachments);
    if (!nullToAbsent || error != null) {
      map['error'] = Variable<String>(error);
    }
    map['voice_listened'] = Variable<bool>(voiceListened);
    if (!nullToAbsent || forwardedFrom != null) {
      map['forwarded_from'] = Variable<String>(forwardedFrom);
    }
    if (!nullToAbsent || forwardMetaJson != null) {
      map['forward_meta_json'] = Variable<String>(forwardMetaJson);
    }
    map['hide_forward_sender'] = Variable<bool>(hideForwardSender);
    map['anonymous_forward'] = Variable<bool>(anonymousForward);
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      accountId: Value(accountId),
      clientMsgId: Value(clientMsgId),
      id: id == null && nullToAbsent ? const Value.absent() : Value(id),
      chatId: Value(chatId),
      chatSeq: chatSeq == null && nullToAbsent
          ? const Value.absent()
          : Value(chatSeq),
      senderId: Value(senderId),
      sender: Value(sender),
      createdAt: Value(createdAt),
      editedAt: editedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(editedAt),
      revision: Value(revision),
      deleted: Value(deleted),
      content: Value(content),
      reactions: Value(reactions),
      status: Value(status),
      replyTo: replyTo == null && nullToAbsent
          ? const Value.absent()
          : Value(replyTo),
      reactedBy: Value(reactedBy),
      attachments: Value(attachments),
      error: error == null && nullToAbsent
          ? const Value.absent()
          : Value(error),
      voiceListened: Value(voiceListened),
      forwardedFrom: forwardedFrom == null && nullToAbsent
          ? const Value.absent()
          : Value(forwardedFrom),
      forwardMetaJson: forwardMetaJson == null && nullToAbsent
          ? const Value.absent()
          : Value(forwardMetaJson),
      hideForwardSender: Value(hideForwardSender),
      anonymousForward: Value(anonymousForward),
    );
  }

  factory MessageRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MessageRow(
      accountId: serializer.fromJson<String>(json['accountId']),
      clientMsgId: serializer.fromJson<String>(json['clientMsgId']),
      id: serializer.fromJson<String?>(json['id']),
      chatId: serializer.fromJson<String>(json['chatId']),
      chatSeq: serializer.fromJson<int?>(json['chatSeq']),
      senderId: serializer.fromJson<String>(json['senderId']),
      sender: serializer.fromJson<String>(json['sender']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      editedAt: serializer.fromJson<int?>(json['editedAt']),
      revision: serializer.fromJson<int>(json['revision']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      content: serializer.fromJson<String>(json['content']),
      reactions: serializer.fromJson<String>(json['reactions']),
      status: serializer.fromJson<int>(json['status']),
      replyTo: serializer.fromJson<String?>(json['replyTo']),
      reactedBy: serializer.fromJson<String>(json['reactedBy']),
      attachments: serializer.fromJson<String>(json['attachments']),
      error: serializer.fromJson<String?>(json['error']),
      voiceListened: serializer.fromJson<bool>(json['voiceListened']),
      forwardedFrom: serializer.fromJson<String?>(json['forwardedFrom']),
      forwardMetaJson: serializer.fromJson<String?>(json['forwardMetaJson']),
      hideForwardSender: serializer.fromJson<bool>(json['hideForwardSender']),
      anonymousForward: serializer.fromJson<bool>(json['anonymousForward']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'clientMsgId': serializer.toJson<String>(clientMsgId),
      'id': serializer.toJson<String?>(id),
      'chatId': serializer.toJson<String>(chatId),
      'chatSeq': serializer.toJson<int?>(chatSeq),
      'senderId': serializer.toJson<String>(senderId),
      'sender': serializer.toJson<String>(sender),
      'createdAt': serializer.toJson<int>(createdAt),
      'editedAt': serializer.toJson<int?>(editedAt),
      'revision': serializer.toJson<int>(revision),
      'deleted': serializer.toJson<bool>(deleted),
      'content': serializer.toJson<String>(content),
      'reactions': serializer.toJson<String>(reactions),
      'status': serializer.toJson<int>(status),
      'replyTo': serializer.toJson<String?>(replyTo),
      'reactedBy': serializer.toJson<String>(reactedBy),
      'attachments': serializer.toJson<String>(attachments),
      'error': serializer.toJson<String?>(error),
      'voiceListened': serializer.toJson<bool>(voiceListened),
      'forwardedFrom': serializer.toJson<String?>(forwardedFrom),
      'forwardMetaJson': serializer.toJson<String?>(forwardMetaJson),
      'hideForwardSender': serializer.toJson<bool>(hideForwardSender),
      'anonymousForward': serializer.toJson<bool>(anonymousForward),
    };
  }

  MessageRow copyWith({
    String? accountId,
    String? clientMsgId,
    Value<String?> id = const Value.absent(),
    String? chatId,
    Value<int?> chatSeq = const Value.absent(),
    String? senderId,
    String? sender,
    int? createdAt,
    Value<int?> editedAt = const Value.absent(),
    int? revision,
    bool? deleted,
    String? content,
    String? reactions,
    int? status,
    Value<String?> replyTo = const Value.absent(),
    String? reactedBy,
    String? attachments,
    Value<String?> error = const Value.absent(),
    bool? voiceListened,
    Value<String?> forwardedFrom = const Value.absent(),
    Value<String?> forwardMetaJson = const Value.absent(),
    bool? hideForwardSender,
    bool? anonymousForward,
  }) => MessageRow(
    accountId: accountId ?? this.accountId,
    clientMsgId: clientMsgId ?? this.clientMsgId,
    id: id.present ? id.value : this.id,
    chatId: chatId ?? this.chatId,
    chatSeq: chatSeq.present ? chatSeq.value : this.chatSeq,
    senderId: senderId ?? this.senderId,
    sender: sender ?? this.sender,
    createdAt: createdAt ?? this.createdAt,
    editedAt: editedAt.present ? editedAt.value : this.editedAt,
    revision: revision ?? this.revision,
    deleted: deleted ?? this.deleted,
    content: content ?? this.content,
    reactions: reactions ?? this.reactions,
    status: status ?? this.status,
    replyTo: replyTo.present ? replyTo.value : this.replyTo,
    reactedBy: reactedBy ?? this.reactedBy,
    attachments: attachments ?? this.attachments,
    error: error.present ? error.value : this.error,
    voiceListened: voiceListened ?? this.voiceListened,
    forwardedFrom: forwardedFrom.present
        ? forwardedFrom.value
        : this.forwardedFrom,
    forwardMetaJson: forwardMetaJson.present
        ? forwardMetaJson.value
        : this.forwardMetaJson,
    hideForwardSender: hideForwardSender ?? this.hideForwardSender,
    anonymousForward: anonymousForward ?? this.anonymousForward,
  );
  MessageRow copyWithCompanion(MessagesCompanion data) {
    return MessageRow(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      clientMsgId: data.clientMsgId.present
          ? data.clientMsgId.value
          : this.clientMsgId,
      id: data.id.present ? data.id.value : this.id,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      chatSeq: data.chatSeq.present ? data.chatSeq.value : this.chatSeq,
      senderId: data.senderId.present ? data.senderId.value : this.senderId,
      sender: data.sender.present ? data.sender.value : this.sender,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      editedAt: data.editedAt.present ? data.editedAt.value : this.editedAt,
      revision: data.revision.present ? data.revision.value : this.revision,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      content: data.content.present ? data.content.value : this.content,
      reactions: data.reactions.present ? data.reactions.value : this.reactions,
      status: data.status.present ? data.status.value : this.status,
      replyTo: data.replyTo.present ? data.replyTo.value : this.replyTo,
      reactedBy: data.reactedBy.present ? data.reactedBy.value : this.reactedBy,
      attachments: data.attachments.present
          ? data.attachments.value
          : this.attachments,
      error: data.error.present ? data.error.value : this.error,
      voiceListened: data.voiceListened.present
          ? data.voiceListened.value
          : this.voiceListened,
      forwardedFrom: data.forwardedFrom.present
          ? data.forwardedFrom.value
          : this.forwardedFrom,
      forwardMetaJson: data.forwardMetaJson.present
          ? data.forwardMetaJson.value
          : this.forwardMetaJson,
      hideForwardSender: data.hideForwardSender.present
          ? data.hideForwardSender.value
          : this.hideForwardSender,
      anonymousForward: data.anonymousForward.present
          ? data.anonymousForward.value
          : this.anonymousForward,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MessageRow(')
          ..write('accountId: $accountId, ')
          ..write('clientMsgId: $clientMsgId, ')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('chatSeq: $chatSeq, ')
          ..write('senderId: $senderId, ')
          ..write('sender: $sender, ')
          ..write('createdAt: $createdAt, ')
          ..write('editedAt: $editedAt, ')
          ..write('revision: $revision, ')
          ..write('deleted: $deleted, ')
          ..write('content: $content, ')
          ..write('reactions: $reactions, ')
          ..write('status: $status, ')
          ..write('replyTo: $replyTo, ')
          ..write('reactedBy: $reactedBy, ')
          ..write('attachments: $attachments, ')
          ..write('error: $error, ')
          ..write('voiceListened: $voiceListened, ')
          ..write('forwardedFrom: $forwardedFrom, ')
          ..write('forwardMetaJson: $forwardMetaJson, ')
          ..write('hideForwardSender: $hideForwardSender, ')
          ..write('anonymousForward: $anonymousForward')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    accountId,
    clientMsgId,
    id,
    chatId,
    chatSeq,
    senderId,
    sender,
    createdAt,
    editedAt,
    revision,
    deleted,
    content,
    reactions,
    status,
    replyTo,
    reactedBy,
    attachments,
    error,
    voiceListened,
    forwardedFrom,
    forwardMetaJson,
    hideForwardSender,
    anonymousForward,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MessageRow &&
          other.accountId == this.accountId &&
          other.clientMsgId == this.clientMsgId &&
          other.id == this.id &&
          other.chatId == this.chatId &&
          other.chatSeq == this.chatSeq &&
          other.senderId == this.senderId &&
          other.sender == this.sender &&
          other.createdAt == this.createdAt &&
          other.editedAt == this.editedAt &&
          other.revision == this.revision &&
          other.deleted == this.deleted &&
          other.content == this.content &&
          other.reactions == this.reactions &&
          other.status == this.status &&
          other.replyTo == this.replyTo &&
          other.reactedBy == this.reactedBy &&
          other.attachments == this.attachments &&
          other.error == this.error &&
          other.voiceListened == this.voiceListened &&
          other.forwardedFrom == this.forwardedFrom &&
          other.forwardMetaJson == this.forwardMetaJson &&
          other.hideForwardSender == this.hideForwardSender &&
          other.anonymousForward == this.anonymousForward);
}

class MessagesCompanion extends UpdateCompanion<MessageRow> {
  final Value<String> accountId;
  final Value<String> clientMsgId;
  final Value<String?> id;
  final Value<String> chatId;
  final Value<int?> chatSeq;
  final Value<String> senderId;
  final Value<String> sender;
  final Value<int> createdAt;
  final Value<int?> editedAt;
  final Value<int> revision;
  final Value<bool> deleted;
  final Value<String> content;
  final Value<String> reactions;
  final Value<int> status;
  final Value<String?> replyTo;
  final Value<String> reactedBy;
  final Value<String> attachments;
  final Value<String?> error;
  final Value<bool> voiceListened;
  final Value<String?> forwardedFrom;
  final Value<String?> forwardMetaJson;
  final Value<bool> hideForwardSender;
  final Value<bool> anonymousForward;
  final Value<int> rowid;
  const MessagesCompanion({
    this.accountId = const Value.absent(),
    this.clientMsgId = const Value.absent(),
    this.id = const Value.absent(),
    this.chatId = const Value.absent(),
    this.chatSeq = const Value.absent(),
    this.senderId = const Value.absent(),
    this.sender = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.editedAt = const Value.absent(),
    this.revision = const Value.absent(),
    this.deleted = const Value.absent(),
    this.content = const Value.absent(),
    this.reactions = const Value.absent(),
    this.status = const Value.absent(),
    this.replyTo = const Value.absent(),
    this.reactedBy = const Value.absent(),
    this.attachments = const Value.absent(),
    this.error = const Value.absent(),
    this.voiceListened = const Value.absent(),
    this.forwardedFrom = const Value.absent(),
    this.forwardMetaJson = const Value.absent(),
    this.hideForwardSender = const Value.absent(),
    this.anonymousForward = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MessagesCompanion.insert({
    required String accountId,
    required String clientMsgId,
    this.id = const Value.absent(),
    required String chatId,
    this.chatSeq = const Value.absent(),
    required String senderId,
    required String sender,
    required int createdAt,
    this.editedAt = const Value.absent(),
    this.revision = const Value.absent(),
    this.deleted = const Value.absent(),
    required String content,
    this.reactions = const Value.absent(),
    this.status = const Value.absent(),
    this.replyTo = const Value.absent(),
    this.reactedBy = const Value.absent(),
    this.attachments = const Value.absent(),
    this.error = const Value.absent(),
    this.voiceListened = const Value.absent(),
    this.forwardedFrom = const Value.absent(),
    this.forwardMetaJson = const Value.absent(),
    this.hideForwardSender = const Value.absent(),
    this.anonymousForward = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       clientMsgId = Value(clientMsgId),
       chatId = Value(chatId),
       senderId = Value(senderId),
       sender = Value(sender),
       createdAt = Value(createdAt),
       content = Value(content);
  static Insertable<MessageRow> custom({
    Expression<String>? accountId,
    Expression<String>? clientMsgId,
    Expression<String>? id,
    Expression<String>? chatId,
    Expression<int>? chatSeq,
    Expression<String>? senderId,
    Expression<String>? sender,
    Expression<int>? createdAt,
    Expression<int>? editedAt,
    Expression<int>? revision,
    Expression<bool>? deleted,
    Expression<String>? content,
    Expression<String>? reactions,
    Expression<int>? status,
    Expression<String>? replyTo,
    Expression<String>? reactedBy,
    Expression<String>? attachments,
    Expression<String>? error,
    Expression<bool>? voiceListened,
    Expression<String>? forwardedFrom,
    Expression<String>? forwardMetaJson,
    Expression<bool>? hideForwardSender,
    Expression<bool>? anonymousForward,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (clientMsgId != null) 'client_msg_id': clientMsgId,
      if (id != null) 'id': id,
      if (chatId != null) 'chat_id': chatId,
      if (chatSeq != null) 'chat_seq': chatSeq,
      if (senderId != null) 'sender_id': senderId,
      if (sender != null) 'sender': sender,
      if (createdAt != null) 'created_at': createdAt,
      if (editedAt != null) 'edited_at': editedAt,
      if (revision != null) 'revision': revision,
      if (deleted != null) 'deleted': deleted,
      if (content != null) 'content': content,
      if (reactions != null) 'reactions': reactions,
      if (status != null) 'status': status,
      if (replyTo != null) 'reply_to': replyTo,
      if (reactedBy != null) 'reacted_by': reactedBy,
      if (attachments != null) 'attachments': attachments,
      if (error != null) 'error': error,
      if (voiceListened != null) 'voice_listened': voiceListened,
      if (forwardedFrom != null) 'forwarded_from': forwardedFrom,
      if (forwardMetaJson != null) 'forward_meta_json': forwardMetaJson,
      if (hideForwardSender != null) 'hide_forward_sender': hideForwardSender,
      if (anonymousForward != null) 'anonymous_forward': anonymousForward,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MessagesCompanion copyWith({
    Value<String>? accountId,
    Value<String>? clientMsgId,
    Value<String?>? id,
    Value<String>? chatId,
    Value<int?>? chatSeq,
    Value<String>? senderId,
    Value<String>? sender,
    Value<int>? createdAt,
    Value<int?>? editedAt,
    Value<int>? revision,
    Value<bool>? deleted,
    Value<String>? content,
    Value<String>? reactions,
    Value<int>? status,
    Value<String?>? replyTo,
    Value<String>? reactedBy,
    Value<String>? attachments,
    Value<String?>? error,
    Value<bool>? voiceListened,
    Value<String?>? forwardedFrom,
    Value<String?>? forwardMetaJson,
    Value<bool>? hideForwardSender,
    Value<bool>? anonymousForward,
    Value<int>? rowid,
  }) {
    return MessagesCompanion(
      accountId: accountId ?? this.accountId,
      clientMsgId: clientMsgId ?? this.clientMsgId,
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      chatSeq: chatSeq ?? this.chatSeq,
      senderId: senderId ?? this.senderId,
      sender: sender ?? this.sender,
      createdAt: createdAt ?? this.createdAt,
      editedAt: editedAt ?? this.editedAt,
      revision: revision ?? this.revision,
      deleted: deleted ?? this.deleted,
      content: content ?? this.content,
      reactions: reactions ?? this.reactions,
      status: status ?? this.status,
      replyTo: replyTo ?? this.replyTo,
      reactedBy: reactedBy ?? this.reactedBy,
      attachments: attachments ?? this.attachments,
      error: error ?? this.error,
      voiceListened: voiceListened ?? this.voiceListened,
      forwardedFrom: forwardedFrom ?? this.forwardedFrom,
      forwardMetaJson: forwardMetaJson ?? this.forwardMetaJson,
      hideForwardSender: hideForwardSender ?? this.hideForwardSender,
      anonymousForward: anonymousForward ?? this.anonymousForward,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (clientMsgId.present) {
      map['client_msg_id'] = Variable<String>(clientMsgId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<String>(chatId.value);
    }
    if (chatSeq.present) {
      map['chat_seq'] = Variable<int>(chatSeq.value);
    }
    if (senderId.present) {
      map['sender_id'] = Variable<String>(senderId.value);
    }
    if (sender.present) {
      map['sender'] = Variable<String>(sender.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (editedAt.present) {
      map['edited_at'] = Variable<int>(editedAt.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (reactions.present) {
      map['reactions'] = Variable<String>(reactions.value);
    }
    if (status.present) {
      map['status'] = Variable<int>(status.value);
    }
    if (replyTo.present) {
      map['reply_to'] = Variable<String>(replyTo.value);
    }
    if (reactedBy.present) {
      map['reacted_by'] = Variable<String>(reactedBy.value);
    }
    if (attachments.present) {
      map['attachments'] = Variable<String>(attachments.value);
    }
    if (error.present) {
      map['error'] = Variable<String>(error.value);
    }
    if (voiceListened.present) {
      map['voice_listened'] = Variable<bool>(voiceListened.value);
    }
    if (forwardedFrom.present) {
      map['forwarded_from'] = Variable<String>(forwardedFrom.value);
    }
    if (forwardMetaJson.present) {
      map['forward_meta_json'] = Variable<String>(forwardMetaJson.value);
    }
    if (hideForwardSender.present) {
      map['hide_forward_sender'] = Variable<bool>(hideForwardSender.value);
    }
    if (anonymousForward.present) {
      map['anonymous_forward'] = Variable<bool>(anonymousForward.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('accountId: $accountId, ')
          ..write('clientMsgId: $clientMsgId, ')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('chatSeq: $chatSeq, ')
          ..write('senderId: $senderId, ')
          ..write('sender: $sender, ')
          ..write('createdAt: $createdAt, ')
          ..write('editedAt: $editedAt, ')
          ..write('revision: $revision, ')
          ..write('deleted: $deleted, ')
          ..write('content: $content, ')
          ..write('reactions: $reactions, ')
          ..write('status: $status, ')
          ..write('replyTo: $replyTo, ')
          ..write('reactedBy: $reactedBy, ')
          ..write('attachments: $attachments, ')
          ..write('error: $error, ')
          ..write('voiceListened: $voiceListened, ')
          ..write('forwardedFrom: $forwardedFrom, ')
          ..write('forwardMetaJson: $forwardMetaJson, ')
          ..write('hideForwardSender: $hideForwardSender, ')
          ..write('anonymousForward: $anonymousForward, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OutboxTable extends Outbox with TableInfo<$OutboxTable, OutboxRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OutboxTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _clientMsgIdMeta = const VerificationMeta(
    'clientMsgId',
  );
  @override
  late final GeneratedColumn<String> clientMsgId = GeneratedColumn<String>(
    'client_msg_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<String> chatId = GeneratedColumn<String>(
    'chat_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _replyToMeta = const VerificationMeta(
    'replyTo',
  );
  @override
  late final GeneratedColumn<String> replyTo = GeneratedColumn<String>(
    'reply_to',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nextAttemptAtMeta = const VerificationMeta(
    'nextAttemptAt',
  );
  @override
  late final GeneratedColumn<int> nextAttemptAt = GeneratedColumn<int>(
    'next_attempt_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _forwardedFromMeta = const VerificationMeta(
    'forwardedFrom',
  );
  @override
  late final GeneratedColumn<String> forwardedFrom = GeneratedColumn<String>(
    'forwarded_from',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _hideForwardSenderMeta = const VerificationMeta(
    'hideForwardSender',
  );
  @override
  late final GeneratedColumn<bool> hideForwardSender = GeneratedColumn<bool>(
    'hide_forward_sender',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("hide_forward_sender" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _anonymousForwardMeta = const VerificationMeta(
    'anonymousForward',
  );
  @override
  late final GeneratedColumn<bool> anonymousForward = GeneratedColumn<bool>(
    'anonymous_forward',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("anonymous_forward" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    clientMsgId,
    chatId,
    content,
    replyTo,
    attempts,
    nextAttemptAt,
    forwardedFrom,
    hideForwardSender,
    anonymousForward,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbox';
  @override
  VerificationContext validateIntegrity(
    Insertable<OutboxRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('client_msg_id')) {
      context.handle(
        _clientMsgIdMeta,
        clientMsgId.isAcceptableOrUnknown(
          data['client_msg_id']!,
          _clientMsgIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_clientMsgIdMeta);
    }
    if (data.containsKey('chat_id')) {
      context.handle(
        _chatIdMeta,
        chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta),
      );
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('reply_to')) {
      context.handle(
        _replyToMeta,
        replyTo.isAcceptableOrUnknown(data['reply_to']!, _replyToMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('next_attempt_at')) {
      context.handle(
        _nextAttemptAtMeta,
        nextAttemptAt.isAcceptableOrUnknown(
          data['next_attempt_at']!,
          _nextAttemptAtMeta,
        ),
      );
    }
    if (data.containsKey('forwarded_from')) {
      context.handle(
        _forwardedFromMeta,
        forwardedFrom.isAcceptableOrUnknown(
          data['forwarded_from']!,
          _forwardedFromMeta,
        ),
      );
    }
    if (data.containsKey('hide_forward_sender')) {
      context.handle(
        _hideForwardSenderMeta,
        hideForwardSender.isAcceptableOrUnknown(
          data['hide_forward_sender']!,
          _hideForwardSenderMeta,
        ),
      );
    }
    if (data.containsKey('anonymous_forward')) {
      context.handle(
        _anonymousForwardMeta,
        anonymousForward.isAcceptableOrUnknown(
          data['anonymous_forward']!,
          _anonymousForwardMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, clientMsgId};
  @override
  OutboxRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboxRow(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      clientMsgId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}client_msg_id'],
      )!,
      chatId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chat_id'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      replyTo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reply_to'],
      ),
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      nextAttemptAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}next_attempt_at'],
      )!,
      forwardedFrom: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}forwarded_from'],
      ),
      hideForwardSender: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}hide_forward_sender'],
      )!,
      anonymousForward: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}anonymous_forward'],
      )!,
    );
  }

  @override
  $OutboxTable createAlias(String alias) {
    return $OutboxTable(attachedDatabase, alias);
  }
}

class OutboxRow extends DataClass implements Insertable<OutboxRow> {
  final String accountId;
  final String clientMsgId;
  final String chatId;
  final String content;
  final String? replyTo;
  final int attempts;
  final int nextAttemptAt;
  final String? forwardedFrom;
  final bool hideForwardSender;
  final bool anonymousForward;
  const OutboxRow({
    required this.accountId,
    required this.clientMsgId,
    required this.chatId,
    required this.content,
    this.replyTo,
    required this.attempts,
    required this.nextAttemptAt,
    this.forwardedFrom,
    required this.hideForwardSender,
    required this.anonymousForward,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['client_msg_id'] = Variable<String>(clientMsgId);
    map['chat_id'] = Variable<String>(chatId);
    map['content'] = Variable<String>(content);
    if (!nullToAbsent || replyTo != null) {
      map['reply_to'] = Variable<String>(replyTo);
    }
    map['attempts'] = Variable<int>(attempts);
    map['next_attempt_at'] = Variable<int>(nextAttemptAt);
    if (!nullToAbsent || forwardedFrom != null) {
      map['forwarded_from'] = Variable<String>(forwardedFrom);
    }
    map['hide_forward_sender'] = Variable<bool>(hideForwardSender);
    map['anonymous_forward'] = Variable<bool>(anonymousForward);
    return map;
  }

  OutboxCompanion toCompanion(bool nullToAbsent) {
    return OutboxCompanion(
      accountId: Value(accountId),
      clientMsgId: Value(clientMsgId),
      chatId: Value(chatId),
      content: Value(content),
      replyTo: replyTo == null && nullToAbsent
          ? const Value.absent()
          : Value(replyTo),
      attempts: Value(attempts),
      nextAttemptAt: Value(nextAttemptAt),
      forwardedFrom: forwardedFrom == null && nullToAbsent
          ? const Value.absent()
          : Value(forwardedFrom),
      hideForwardSender: Value(hideForwardSender),
      anonymousForward: Value(anonymousForward),
    );
  }

  factory OutboxRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboxRow(
      accountId: serializer.fromJson<String>(json['accountId']),
      clientMsgId: serializer.fromJson<String>(json['clientMsgId']),
      chatId: serializer.fromJson<String>(json['chatId']),
      content: serializer.fromJson<String>(json['content']),
      replyTo: serializer.fromJson<String?>(json['replyTo']),
      attempts: serializer.fromJson<int>(json['attempts']),
      nextAttemptAt: serializer.fromJson<int>(json['nextAttemptAt']),
      forwardedFrom: serializer.fromJson<String?>(json['forwardedFrom']),
      hideForwardSender: serializer.fromJson<bool>(json['hideForwardSender']),
      anonymousForward: serializer.fromJson<bool>(json['anonymousForward']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'clientMsgId': serializer.toJson<String>(clientMsgId),
      'chatId': serializer.toJson<String>(chatId),
      'content': serializer.toJson<String>(content),
      'replyTo': serializer.toJson<String?>(replyTo),
      'attempts': serializer.toJson<int>(attempts),
      'nextAttemptAt': serializer.toJson<int>(nextAttemptAt),
      'forwardedFrom': serializer.toJson<String?>(forwardedFrom),
      'hideForwardSender': serializer.toJson<bool>(hideForwardSender),
      'anonymousForward': serializer.toJson<bool>(anonymousForward),
    };
  }

  OutboxRow copyWith({
    String? accountId,
    String? clientMsgId,
    String? chatId,
    String? content,
    Value<String?> replyTo = const Value.absent(),
    int? attempts,
    int? nextAttemptAt,
    Value<String?> forwardedFrom = const Value.absent(),
    bool? hideForwardSender,
    bool? anonymousForward,
  }) => OutboxRow(
    accountId: accountId ?? this.accountId,
    clientMsgId: clientMsgId ?? this.clientMsgId,
    chatId: chatId ?? this.chatId,
    content: content ?? this.content,
    replyTo: replyTo.present ? replyTo.value : this.replyTo,
    attempts: attempts ?? this.attempts,
    nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
    forwardedFrom: forwardedFrom.present
        ? forwardedFrom.value
        : this.forwardedFrom,
    hideForwardSender: hideForwardSender ?? this.hideForwardSender,
    anonymousForward: anonymousForward ?? this.anonymousForward,
  );
  OutboxRow copyWithCompanion(OutboxCompanion data) {
    return OutboxRow(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      clientMsgId: data.clientMsgId.present
          ? data.clientMsgId.value
          : this.clientMsgId,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      content: data.content.present ? data.content.value : this.content,
      replyTo: data.replyTo.present ? data.replyTo.value : this.replyTo,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      nextAttemptAt: data.nextAttemptAt.present
          ? data.nextAttemptAt.value
          : this.nextAttemptAt,
      forwardedFrom: data.forwardedFrom.present
          ? data.forwardedFrom.value
          : this.forwardedFrom,
      hideForwardSender: data.hideForwardSender.present
          ? data.hideForwardSender.value
          : this.hideForwardSender,
      anonymousForward: data.anonymousForward.present
          ? data.anonymousForward.value
          : this.anonymousForward,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboxRow(')
          ..write('accountId: $accountId, ')
          ..write('clientMsgId: $clientMsgId, ')
          ..write('chatId: $chatId, ')
          ..write('content: $content, ')
          ..write('replyTo: $replyTo, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('forwardedFrom: $forwardedFrom, ')
          ..write('hideForwardSender: $hideForwardSender, ')
          ..write('anonymousForward: $anonymousForward')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    clientMsgId,
    chatId,
    content,
    replyTo,
    attempts,
    nextAttemptAt,
    forwardedFrom,
    hideForwardSender,
    anonymousForward,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboxRow &&
          other.accountId == this.accountId &&
          other.clientMsgId == this.clientMsgId &&
          other.chatId == this.chatId &&
          other.content == this.content &&
          other.replyTo == this.replyTo &&
          other.attempts == this.attempts &&
          other.nextAttemptAt == this.nextAttemptAt &&
          other.forwardedFrom == this.forwardedFrom &&
          other.hideForwardSender == this.hideForwardSender &&
          other.anonymousForward == this.anonymousForward);
}

class OutboxCompanion extends UpdateCompanion<OutboxRow> {
  final Value<String> accountId;
  final Value<String> clientMsgId;
  final Value<String> chatId;
  final Value<String> content;
  final Value<String?> replyTo;
  final Value<int> attempts;
  final Value<int> nextAttemptAt;
  final Value<String?> forwardedFrom;
  final Value<bool> hideForwardSender;
  final Value<bool> anonymousForward;
  final Value<int> rowid;
  const OutboxCompanion({
    this.accountId = const Value.absent(),
    this.clientMsgId = const Value.absent(),
    this.chatId = const Value.absent(),
    this.content = const Value.absent(),
    this.replyTo = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.forwardedFrom = const Value.absent(),
    this.hideForwardSender = const Value.absent(),
    this.anonymousForward = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OutboxCompanion.insert({
    required String accountId,
    required String clientMsgId,
    required String chatId,
    required String content,
    this.replyTo = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.forwardedFrom = const Value.absent(),
    this.hideForwardSender = const Value.absent(),
    this.anonymousForward = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       clientMsgId = Value(clientMsgId),
       chatId = Value(chatId),
       content = Value(content);
  static Insertable<OutboxRow> custom({
    Expression<String>? accountId,
    Expression<String>? clientMsgId,
    Expression<String>? chatId,
    Expression<String>? content,
    Expression<String>? replyTo,
    Expression<int>? attempts,
    Expression<int>? nextAttemptAt,
    Expression<String>? forwardedFrom,
    Expression<bool>? hideForwardSender,
    Expression<bool>? anonymousForward,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (clientMsgId != null) 'client_msg_id': clientMsgId,
      if (chatId != null) 'chat_id': chatId,
      if (content != null) 'content': content,
      if (replyTo != null) 'reply_to': replyTo,
      if (attempts != null) 'attempts': attempts,
      if (nextAttemptAt != null) 'next_attempt_at': nextAttemptAt,
      if (forwardedFrom != null) 'forwarded_from': forwardedFrom,
      if (hideForwardSender != null) 'hide_forward_sender': hideForwardSender,
      if (anonymousForward != null) 'anonymous_forward': anonymousForward,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OutboxCompanion copyWith({
    Value<String>? accountId,
    Value<String>? clientMsgId,
    Value<String>? chatId,
    Value<String>? content,
    Value<String?>? replyTo,
    Value<int>? attempts,
    Value<int>? nextAttemptAt,
    Value<String?>? forwardedFrom,
    Value<bool>? hideForwardSender,
    Value<bool>? anonymousForward,
    Value<int>? rowid,
  }) {
    return OutboxCompanion(
      accountId: accountId ?? this.accountId,
      clientMsgId: clientMsgId ?? this.clientMsgId,
      chatId: chatId ?? this.chatId,
      content: content ?? this.content,
      replyTo: replyTo ?? this.replyTo,
      attempts: attempts ?? this.attempts,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      forwardedFrom: forwardedFrom ?? this.forwardedFrom,
      hideForwardSender: hideForwardSender ?? this.hideForwardSender,
      anonymousForward: anonymousForward ?? this.anonymousForward,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (clientMsgId.present) {
      map['client_msg_id'] = Variable<String>(clientMsgId.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<String>(chatId.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (replyTo.present) {
      map['reply_to'] = Variable<String>(replyTo.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (nextAttemptAt.present) {
      map['next_attempt_at'] = Variable<int>(nextAttemptAt.value);
    }
    if (forwardedFrom.present) {
      map['forwarded_from'] = Variable<String>(forwardedFrom.value);
    }
    if (hideForwardSender.present) {
      map['hide_forward_sender'] = Variable<bool>(hideForwardSender.value);
    }
    if (anonymousForward.present) {
      map['anonymous_forward'] = Variable<bool>(anonymousForward.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OutboxCompanion(')
          ..write('accountId: $accountId, ')
          ..write('clientMsgId: $clientMsgId, ')
          ..write('chatId: $chatId, ')
          ..write('content: $content, ')
          ..write('replyTo: $replyTo, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('forwardedFrom: $forwardedFrom, ')
          ..write('hideForwardSender: $hideForwardSender, ')
          ..write('anonymousForward: $anonymousForward, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DraftsTable extends Drafts with TableInfo<$DraftsTable, Draft> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DraftsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<String> chatId = GeneratedColumn<String>(
    'chat_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [accountId, chatId, body, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'drafts';
  @override
  VerificationContext validateIntegrity(
    Insertable<Draft> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('chat_id')) {
      context.handle(
        _chatIdMeta,
        chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta),
      );
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, chatId};
  @override
  Draft map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Draft(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      chatId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chat_id'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $DraftsTable createAlias(String alias) {
    return $DraftsTable(attachedDatabase, alias);
  }
}

class Draft extends DataClass implements Insertable<Draft> {
  final String accountId;
  final String chatId;
  final String body;
  final int updatedAt;
  const Draft({
    required this.accountId,
    required this.chatId,
    required this.body,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['chat_id'] = Variable<String>(chatId);
    map['body'] = Variable<String>(body);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  DraftsCompanion toCompanion(bool nullToAbsent) {
    return DraftsCompanion(
      accountId: Value(accountId),
      chatId: Value(chatId),
      body: Value(body),
      updatedAt: Value(updatedAt),
    );
  }

  factory Draft.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Draft(
      accountId: serializer.fromJson<String>(json['accountId']),
      chatId: serializer.fromJson<String>(json['chatId']),
      body: serializer.fromJson<String>(json['body']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'chatId': serializer.toJson<String>(chatId),
      'body': serializer.toJson<String>(body),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  Draft copyWith({
    String? accountId,
    String? chatId,
    String? body,
    int? updatedAt,
  }) => Draft(
    accountId: accountId ?? this.accountId,
    chatId: chatId ?? this.chatId,
    body: body ?? this.body,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Draft copyWithCompanion(DraftsCompanion data) {
    return Draft(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      body: data.body.present ? data.body.value : this.body,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Draft(')
          ..write('accountId: $accountId, ')
          ..write('chatId: $chatId, ')
          ..write('body: $body, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(accountId, chatId, body, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Draft &&
          other.accountId == this.accountId &&
          other.chatId == this.chatId &&
          other.body == this.body &&
          other.updatedAt == this.updatedAt);
}

class DraftsCompanion extends UpdateCompanion<Draft> {
  final Value<String> accountId;
  final Value<String> chatId;
  final Value<String> body;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const DraftsCompanion({
    this.accountId = const Value.absent(),
    this.chatId = const Value.absent(),
    this.body = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DraftsCompanion.insert({
    required String accountId,
    required String chatId,
    required String body,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       chatId = Value(chatId),
       body = Value(body),
       updatedAt = Value(updatedAt);
  static Insertable<Draft> custom({
    Expression<String>? accountId,
    Expression<String>? chatId,
    Expression<String>? body,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (chatId != null) 'chat_id': chatId,
      if (body != null) 'body': body,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DraftsCompanion copyWith({
    Value<String>? accountId,
    Value<String>? chatId,
    Value<String>? body,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return DraftsCompanion(
      accountId: accountId ?? this.accountId,
      chatId: chatId ?? this.chatId,
      body: body ?? this.body,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<String>(chatId.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DraftsCompanion(')
          ..write('accountId: $accountId, ')
          ..write('chatId: $chatId, ')
          ..write('body: $body, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $KnownUsersTable extends KnownUsers
    with TableInfo<$KnownUsersTable, KnownUserRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $KnownUsersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addressMeta = const VerificationMeta(
    'address',
  );
  @override
  late final GeneratedColumn<String> address = GeneratedColumn<String>(
    'address',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _usernameMeta = const VerificationMeta(
    'username',
  );
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
    'username',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<String> data = GeneratedColumn<String>(
    'data',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    id,
    address,
    username,
    data,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'known_users';
  @override
  VerificationContext validateIntegrity(
    Insertable<KnownUserRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('address')) {
      context.handle(
        _addressMeta,
        address.isAcceptableOrUnknown(data['address']!, _addressMeta),
      );
    } else if (isInserting) {
      context.missing(_addressMeta);
    }
    if (data.containsKey('username')) {
      context.handle(
        _usernameMeta,
        username.isAcceptableOrUnknown(data['username']!, _usernameMeta),
      );
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
        _dataMeta,
        this.data.isAcceptableOrUnknown(data['data']!, _dataMeta),
      );
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, id};
  @override
  KnownUserRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return KnownUserRow(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      address: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}address'],
      )!,
      username: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}username'],
      )!,
      data: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}data'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $KnownUsersTable createAlias(String alias) {
    return $KnownUsersTable(attachedDatabase, alias);
  }
}

class KnownUserRow extends DataClass implements Insertable<KnownUserRow> {
  final String accountId;
  final String id;
  final String address;
  final String username;
  final String data;
  final int updatedAt;
  const KnownUserRow({
    required this.accountId,
    required this.id,
    required this.address,
    required this.username,
    required this.data,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['id'] = Variable<String>(id);
    map['address'] = Variable<String>(address);
    map['username'] = Variable<String>(username);
    map['data'] = Variable<String>(data);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  KnownUsersCompanion toCompanion(bool nullToAbsent) {
    return KnownUsersCompanion(
      accountId: Value(accountId),
      id: Value(id),
      address: Value(address),
      username: Value(username),
      data: Value(data),
      updatedAt: Value(updatedAt),
    );
  }

  factory KnownUserRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return KnownUserRow(
      accountId: serializer.fromJson<String>(json['accountId']),
      id: serializer.fromJson<String>(json['id']),
      address: serializer.fromJson<String>(json['address']),
      username: serializer.fromJson<String>(json['username']),
      data: serializer.fromJson<String>(json['data']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'id': serializer.toJson<String>(id),
      'address': serializer.toJson<String>(address),
      'username': serializer.toJson<String>(username),
      'data': serializer.toJson<String>(data),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  KnownUserRow copyWith({
    String? accountId,
    String? id,
    String? address,
    String? username,
    String? data,
    int? updatedAt,
  }) => KnownUserRow(
    accountId: accountId ?? this.accountId,
    id: id ?? this.id,
    address: address ?? this.address,
    username: username ?? this.username,
    data: data ?? this.data,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  KnownUserRow copyWithCompanion(KnownUsersCompanion data) {
    return KnownUserRow(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      id: data.id.present ? data.id.value : this.id,
      address: data.address.present ? data.address.value : this.address,
      username: data.username.present ? data.username.value : this.username,
      data: data.data.present ? data.data.value : this.data,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('KnownUserRow(')
          ..write('accountId: $accountId, ')
          ..write('id: $id, ')
          ..write('address: $address, ')
          ..write('username: $username, ')
          ..write('data: $data, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(accountId, id, address, username, data, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is KnownUserRow &&
          other.accountId == this.accountId &&
          other.id == this.id &&
          other.address == this.address &&
          other.username == this.username &&
          other.data == this.data &&
          other.updatedAt == this.updatedAt);
}

class KnownUsersCompanion extends UpdateCompanion<KnownUserRow> {
  final Value<String> accountId;
  final Value<String> id;
  final Value<String> address;
  final Value<String> username;
  final Value<String> data;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const KnownUsersCompanion({
    this.accountId = const Value.absent(),
    this.id = const Value.absent(),
    this.address = const Value.absent(),
    this.username = const Value.absent(),
    this.data = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  KnownUsersCompanion.insert({
    required String accountId,
    required String id,
    required String address,
    required String username,
    required String data,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       id = Value(id),
       address = Value(address),
       username = Value(username),
       data = Value(data),
       updatedAt = Value(updatedAt);
  static Insertable<KnownUserRow> custom({
    Expression<String>? accountId,
    Expression<String>? id,
    Expression<String>? address,
    Expression<String>? username,
    Expression<String>? data,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (id != null) 'id': id,
      if (address != null) 'address': address,
      if (username != null) 'username': username,
      if (data != null) 'data': data,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  KnownUsersCompanion copyWith({
    Value<String>? accountId,
    Value<String>? id,
    Value<String>? address,
    Value<String>? username,
    Value<String>? data,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return KnownUsersCompanion(
      accountId: accountId ?? this.accountId,
      id: id ?? this.id,
      address: address ?? this.address,
      username: username ?? this.username,
      data: data ?? this.data,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (address.present) {
      map['address'] = Variable<String>(address.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (data.present) {
      map['data'] = Variable<String>(data.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('KnownUsersCompanion(')
          ..write('accountId: $accountId, ')
          ..write('id: $id, ')
          ..write('address: $address, ')
          ..write('username: $username, ')
          ..write('data: $data, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ChatMembersTable extends ChatMembers
    with TableInfo<$ChatMembersTable, ChatMemberRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChatMembersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<String> chatId = GeneratedColumn<String>(
    'chat_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('member'),
  );
  static const VerificationMeta _tagMeta = const VerificationMeta('tag');
  @override
  late final GeneratedColumn<String> tag = GeneratedColumn<String>(
    'tag',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _tagColorMeta = const VerificationMeta(
    'tagColor',
  );
  @override
  late final GeneratedColumn<String> tagColor = GeneratedColumn<String>(
    'tag_color',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _privilegesJsonMeta = const VerificationMeta(
    'privilegesJson',
  );
  @override
  late final GeneratedColumn<String> privilegesJson = GeneratedColumn<String>(
    'privileges_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    chatId,
    userId,
    role,
    tag,
    tagColor,
    privilegesJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chat_members';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChatMemberRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('chat_id')) {
      context.handle(
        _chatIdMeta,
        chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta),
      );
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    }
    if (data.containsKey('tag')) {
      context.handle(
        _tagMeta,
        tag.isAcceptableOrUnknown(data['tag']!, _tagMeta),
      );
    }
    if (data.containsKey('tag_color')) {
      context.handle(
        _tagColorMeta,
        tagColor.isAcceptableOrUnknown(data['tag_color']!, _tagColorMeta),
      );
    }
    if (data.containsKey('privileges_json')) {
      context.handle(
        _privilegesJsonMeta,
        privilegesJson.isAcceptableOrUnknown(
          data['privileges_json']!,
          _privilegesJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, chatId, userId};
  @override
  ChatMemberRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChatMemberRow(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      chatId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chat_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}role'],
      )!,
      tag: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tag'],
      )!,
      tagColor: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tag_color'],
      )!,
      privilegesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}privileges_json'],
      )!,
    );
  }

  @override
  $ChatMembersTable createAlias(String alias) {
    return $ChatMembersTable(attachedDatabase, alias);
  }
}

class ChatMemberRow extends DataClass implements Insertable<ChatMemberRow> {
  final String accountId;
  final String chatId;
  final String userId;
  final String role;
  final String tag;
  final String tagColor;
  final String privilegesJson;
  const ChatMemberRow({
    required this.accountId,
    required this.chatId,
    required this.userId,
    required this.role,
    required this.tag,
    required this.tagColor,
    required this.privilegesJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['chat_id'] = Variable<String>(chatId);
    map['user_id'] = Variable<String>(userId);
    map['role'] = Variable<String>(role);
    map['tag'] = Variable<String>(tag);
    map['tag_color'] = Variable<String>(tagColor);
    map['privileges_json'] = Variable<String>(privilegesJson);
    return map;
  }

  ChatMembersCompanion toCompanion(bool nullToAbsent) {
    return ChatMembersCompanion(
      accountId: Value(accountId),
      chatId: Value(chatId),
      userId: Value(userId),
      role: Value(role),
      tag: Value(tag),
      tagColor: Value(tagColor),
      privilegesJson: Value(privilegesJson),
    );
  }

  factory ChatMemberRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChatMemberRow(
      accountId: serializer.fromJson<String>(json['accountId']),
      chatId: serializer.fromJson<String>(json['chatId']),
      userId: serializer.fromJson<String>(json['userId']),
      role: serializer.fromJson<String>(json['role']),
      tag: serializer.fromJson<String>(json['tag']),
      tagColor: serializer.fromJson<String>(json['tagColor']),
      privilegesJson: serializer.fromJson<String>(json['privilegesJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'chatId': serializer.toJson<String>(chatId),
      'userId': serializer.toJson<String>(userId),
      'role': serializer.toJson<String>(role),
      'tag': serializer.toJson<String>(tag),
      'tagColor': serializer.toJson<String>(tagColor),
      'privilegesJson': serializer.toJson<String>(privilegesJson),
    };
  }

  ChatMemberRow copyWith({
    String? accountId,
    String? chatId,
    String? userId,
    String? role,
    String? tag,
    String? tagColor,
    String? privilegesJson,
  }) => ChatMemberRow(
    accountId: accountId ?? this.accountId,
    chatId: chatId ?? this.chatId,
    userId: userId ?? this.userId,
    role: role ?? this.role,
    tag: tag ?? this.tag,
    tagColor: tagColor ?? this.tagColor,
    privilegesJson: privilegesJson ?? this.privilegesJson,
  );
  ChatMemberRow copyWithCompanion(ChatMembersCompanion data) {
    return ChatMemberRow(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      userId: data.userId.present ? data.userId.value : this.userId,
      role: data.role.present ? data.role.value : this.role,
      tag: data.tag.present ? data.tag.value : this.tag,
      tagColor: data.tagColor.present ? data.tagColor.value : this.tagColor,
      privilegesJson: data.privilegesJson.present
          ? data.privilegesJson.value
          : this.privilegesJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChatMemberRow(')
          ..write('accountId: $accountId, ')
          ..write('chatId: $chatId, ')
          ..write('userId: $userId, ')
          ..write('role: $role, ')
          ..write('tag: $tag, ')
          ..write('tagColor: $tagColor, ')
          ..write('privilegesJson: $privilegesJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    chatId,
    userId,
    role,
    tag,
    tagColor,
    privilegesJson,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChatMemberRow &&
          other.accountId == this.accountId &&
          other.chatId == this.chatId &&
          other.userId == this.userId &&
          other.role == this.role &&
          other.tag == this.tag &&
          other.tagColor == this.tagColor &&
          other.privilegesJson == this.privilegesJson);
}

class ChatMembersCompanion extends UpdateCompanion<ChatMemberRow> {
  final Value<String> accountId;
  final Value<String> chatId;
  final Value<String> userId;
  final Value<String> role;
  final Value<String> tag;
  final Value<String> tagColor;
  final Value<String> privilegesJson;
  final Value<int> rowid;
  const ChatMembersCompanion({
    this.accountId = const Value.absent(),
    this.chatId = const Value.absent(),
    this.userId = const Value.absent(),
    this.role = const Value.absent(),
    this.tag = const Value.absent(),
    this.tagColor = const Value.absent(),
    this.privilegesJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChatMembersCompanion.insert({
    required String accountId,
    required String chatId,
    required String userId,
    this.role = const Value.absent(),
    this.tag = const Value.absent(),
    this.tagColor = const Value.absent(),
    this.privilegesJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       chatId = Value(chatId),
       userId = Value(userId);
  static Insertable<ChatMemberRow> custom({
    Expression<String>? accountId,
    Expression<String>? chatId,
    Expression<String>? userId,
    Expression<String>? role,
    Expression<String>? tag,
    Expression<String>? tagColor,
    Expression<String>? privilegesJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (chatId != null) 'chat_id': chatId,
      if (userId != null) 'user_id': userId,
      if (role != null) 'role': role,
      if (tag != null) 'tag': tag,
      if (tagColor != null) 'tag_color': tagColor,
      if (privilegesJson != null) 'privileges_json': privilegesJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChatMembersCompanion copyWith({
    Value<String>? accountId,
    Value<String>? chatId,
    Value<String>? userId,
    Value<String>? role,
    Value<String>? tag,
    Value<String>? tagColor,
    Value<String>? privilegesJson,
    Value<int>? rowid,
  }) {
    return ChatMembersCompanion(
      accountId: accountId ?? this.accountId,
      chatId: chatId ?? this.chatId,
      userId: userId ?? this.userId,
      role: role ?? this.role,
      tag: tag ?? this.tag,
      tagColor: tagColor ?? this.tagColor,
      privilegesJson: privilegesJson ?? this.privilegesJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<String>(chatId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (tag.present) {
      map['tag'] = Variable<String>(tag.value);
    }
    if (tagColor.present) {
      map['tag_color'] = Variable<String>(tagColor.value);
    }
    if (privilegesJson.present) {
      map['privileges_json'] = Variable<String>(privilegesJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChatMembersCompanion(')
          ..write('accountId: $accountId, ')
          ..write('chatId: $chatId, ')
          ..write('userId: $userId, ')
          ..write('role: $role, ')
          ..write('tag: $tag, ')
          ..write('tagColor: $tagColor, ')
          ..write('privilegesJson: $privilegesJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $AccountsTable accounts = $AccountsTable(this);
  late final $ChatsTable chats = $ChatsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $OutboxTable outbox = $OutboxTable(this);
  late final $DraftsTable drafts = $DraftsTable(this);
  late final $KnownUsersTable knownUsers = $KnownUsersTable(this);
  late final $ChatMembersTable chatMembers = $ChatMembersTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    accounts,
    chats,
    messages,
    outbox,
    drafts,
    knownUsers,
    chatMembers,
  ];
}

typedef $$AccountsTableCreateCompanionBuilder = AccountsCompanion Function({
  required String id,
  required String userId,
  required String username,
  required String domain,
  required String apiBase,
  Value<int> lastSeq,
  Value<int> rowid,
});
typedef $$AccountsTableUpdateCompanionBuilder = AccountsCompanion Function({
  Value<String> id,
  Value<String> userId,
  Value<String> username,
  Value<String> domain,
  Value<String> apiBase,
  Value<int> lastSeq,
  Value<int> rowid,
});

class $$AccountsTableFilterComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get domain => $composableBuilder(
    column: $table.domain,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get apiBase => $composableBuilder(
    column: $table.apiBase,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastSeq => $composableBuilder(
    column: $table.lastSeq,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AccountsTableOrderingComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get domain => $composableBuilder(
    column: $table.domain,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get apiBase => $composableBuilder(
    column: $table.apiBase,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastSeq => $composableBuilder(
    column: $table.lastSeq,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AccountsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get domain =>
      $composableBuilder(column: $table.domain, builder: (column) => column);

  GeneratedColumn<String> get apiBase =>
      $composableBuilder(column: $table.apiBase, builder: (column) => column);

  GeneratedColumn<int> get lastSeq =>
      $composableBuilder(column: $table.lastSeq, builder: (column) => column);
}

class $$AccountsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AccountsTable,
          AccountRow,
          $$AccountsTableFilterComposer,
          $$AccountsTableOrderingComposer,
          $$AccountsTableAnnotationComposer,
          $$AccountsTableCreateCompanionBuilder,
          $$AccountsTableUpdateCompanionBuilder,
          (
            AccountRow,
            BaseReferences<_$AppDatabase, $AccountsTable, AccountRow>,
          ),
          AccountRow,
          PrefetchHooks Function()
        > {
  $$AccountsTableTableManager(_$AppDatabase db, $AccountsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AccountsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AccountsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AccountsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> username = const Value.absent(),
                Value<String> domain = const Value.absent(),
                Value<String> apiBase = const Value.absent(),
                Value<int> lastSeq = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AccountsCompanion(
                id: id,
                userId: userId,
                username: username,
                domain: domain,
                apiBase: apiBase,
                lastSeq: lastSeq,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String userId,
                required String username,
                required String domain,
                required String apiBase,
                Value<int> lastSeq = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AccountsCompanion.insert(
                id: id,
                userId: userId,
                username: username,
                domain: domain,
                apiBase: apiBase,
                lastSeq: lastSeq,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AccountsTable, AccountRow>(table),
                  BaseReferences<_$AppDatabase, $AccountsTable, AccountRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AccountsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AccountsTable,
      AccountRow,
      $$AccountsTableFilterComposer,
      $$AccountsTableOrderingComposer,
      $$AccountsTableAnnotationComposer,
      $$AccountsTableCreateCompanionBuilder,
      $$AccountsTableUpdateCompanionBuilder,
      (AccountRow, BaseReferences<_$AppDatabase, $AccountsTable, AccountRow>),
      AccountRow,
      PrefetchHooks Function()
    >;
typedef $$ChatsTableCreateCompanionBuilder = ChatsCompanion Function({
  required String accountId,
  required String id,
  required String type,
  Value<String> title,
  Value<String?> peerId,
  Value<String?> peerAddress,
  Value<String?> peerName,
  Value<int> lastChatSeq,
  Value<int> readUpTo,
  Value<int> peerReadUpTo,
  Value<int> unread,
  Value<int> unreadMentions,
  Value<int?> pinPosition,
  Value<bool> pinned,
  Value<String> role,
  Value<String> lastText,
  Value<int> lastAt,
  Value<String> about,
  Value<String?> avatarMedia,
  Value<String?> peerAvatar,
  Value<int> memberCount,
  Value<int> mutedUntil,
  Value<bool> archived,
  Value<String?> lastSenderId,
  Value<String> myTag,
  Value<String> myTagColor,
  Value<String> myPrivilegesJson,
  Value<int> rowid,
});
typedef $$ChatsTableUpdateCompanionBuilder = ChatsCompanion Function({
  Value<String> accountId,
  Value<String> id,
  Value<String> type,
  Value<String> title,
  Value<String?> peerId,
  Value<String?> peerAddress,
  Value<String?> peerName,
  Value<int> lastChatSeq,
  Value<int> readUpTo,
  Value<int> peerReadUpTo,
  Value<int> unread,
  Value<int> unreadMentions,
  Value<int?> pinPosition,
  Value<bool> pinned,
  Value<String> role,
  Value<String> lastText,
  Value<int> lastAt,
  Value<String> about,
  Value<String?> avatarMedia,
  Value<String?> peerAvatar,
  Value<int> memberCount,
  Value<int> mutedUntil,
  Value<bool> archived,
  Value<String?> lastSenderId,
  Value<String> myTag,
  Value<String> myTagColor,
  Value<String> myPrivilegesJson,
  Value<int> rowid,
});

class $$ChatsTableFilterComposer extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get peerId => $composableBuilder(
    column: $table.peerId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get peerAddress => $composableBuilder(
    column: $table.peerAddress,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get peerName => $composableBuilder(
    column: $table.peerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastChatSeq => $composableBuilder(
    column: $table.lastChatSeq,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get readUpTo => $composableBuilder(
    column: $table.readUpTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get peerReadUpTo => $composableBuilder(
    column: $table.peerReadUpTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unread => $composableBuilder(
    column: $table.unread,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unreadMentions => $composableBuilder(
    column: $table.unreadMentions,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pinPosition => $composableBuilder(
    column: $table.pinPosition,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pinned => $composableBuilder(
    column: $table.pinned,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastText => $composableBuilder(
    column: $table.lastText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get avatarMedia => $composableBuilder(
    column: $table.avatarMedia,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get peerAvatar => $composableBuilder(
    column: $table.peerAvatar,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get memberCount => $composableBuilder(
    column: $table.memberCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get mutedUntil => $composableBuilder(
    column: $table.mutedUntil,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastSenderId => $composableBuilder(
    column: $table.lastSenderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get myTag => $composableBuilder(
    column: $table.myTag,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get myTagColor => $composableBuilder(
    column: $table.myTagColor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get myPrivilegesJson => $composableBuilder(
    column: $table.myPrivilegesJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChatsTableOrderingComposer
    extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get peerId => $composableBuilder(
    column: $table.peerId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get peerAddress => $composableBuilder(
    column: $table.peerAddress,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get peerName => $composableBuilder(
    column: $table.peerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastChatSeq => $composableBuilder(
    column: $table.lastChatSeq,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get readUpTo => $composableBuilder(
    column: $table.readUpTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get peerReadUpTo => $composableBuilder(
    column: $table.peerReadUpTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unread => $composableBuilder(
    column: $table.unread,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unreadMentions => $composableBuilder(
    column: $table.unreadMentions,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pinPosition => $composableBuilder(
    column: $table.pinPosition,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pinned => $composableBuilder(
    column: $table.pinned,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastText => $composableBuilder(
    column: $table.lastText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get avatarMedia => $composableBuilder(
    column: $table.avatarMedia,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get peerAvatar => $composableBuilder(
    column: $table.peerAvatar,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get memberCount => $composableBuilder(
    column: $table.memberCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get mutedUntil => $composableBuilder(
    column: $table.mutedUntil,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastSenderId => $composableBuilder(
    column: $table.lastSenderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get myTag => $composableBuilder(
    column: $table.myTag,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get myTagColor => $composableBuilder(
    column: $table.myTagColor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get myPrivilegesJson => $composableBuilder(
    column: $table.myPrivilegesJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChatsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChatsTable> {
  $$ChatsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get peerId =>
      $composableBuilder(column: $table.peerId, builder: (column) => column);

  GeneratedColumn<String> get peerAddress => $composableBuilder(
    column: $table.peerAddress,
    builder: (column) => column,
  );

  GeneratedColumn<String> get peerName =>
      $composableBuilder(column: $table.peerName, builder: (column) => column);

  GeneratedColumn<int> get lastChatSeq => $composableBuilder(
    column: $table.lastChatSeq,
    builder: (column) => column,
  );

  GeneratedColumn<int> get readUpTo =>
      $composableBuilder(column: $table.readUpTo, builder: (column) => column);

  GeneratedColumn<int> get peerReadUpTo => $composableBuilder(
    column: $table.peerReadUpTo,
    builder: (column) => column,
  );

  GeneratedColumn<int> get unread =>
      $composableBuilder(column: $table.unread, builder: (column) => column);

  GeneratedColumn<int> get unreadMentions => $composableBuilder(
    column: $table.unreadMentions,
    builder: (column) => column,
  );

  GeneratedColumn<int> get pinPosition => $composableBuilder(
    column: $table.pinPosition,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get pinned =>
      $composableBuilder(column: $table.pinned, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get lastText =>
      $composableBuilder(column: $table.lastText, builder: (column) => column);

  GeneratedColumn<int> get lastAt =>
      $composableBuilder(column: $table.lastAt, builder: (column) => column);

  GeneratedColumn<String> get about =>
      $composableBuilder(column: $table.about, builder: (column) => column);

  GeneratedColumn<String> get avatarMedia => $composableBuilder(
    column: $table.avatarMedia,
    builder: (column) => column,
  );

  GeneratedColumn<String> get peerAvatar => $composableBuilder(
    column: $table.peerAvatar,
    builder: (column) => column,
  );

  GeneratedColumn<int> get memberCount => $composableBuilder(
    column: $table.memberCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get mutedUntil => $composableBuilder(
    column: $table.mutedUntil,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get archived =>
      $composableBuilder(column: $table.archived, builder: (column) => column);

  GeneratedColumn<String> get lastSenderId => $composableBuilder(
    column: $table.lastSenderId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get myTag =>
      $composableBuilder(column: $table.myTag, builder: (column) => column);

  GeneratedColumn<String> get myTagColor => $composableBuilder(
    column: $table.myTagColor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get myPrivilegesJson => $composableBuilder(
    column: $table.myPrivilegesJson,
    builder: (column) => column,
  );
}

class $$ChatsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChatsTable,
          ChatRow,
          $$ChatsTableFilterComposer,
          $$ChatsTableOrderingComposer,
          $$ChatsTableAnnotationComposer,
          $$ChatsTableCreateCompanionBuilder,
          $$ChatsTableUpdateCompanionBuilder,
          (ChatRow, BaseReferences<_$AppDatabase, $ChatsTable, ChatRow>),
          ChatRow,
          PrefetchHooks Function()
        > {
  $$ChatsTableTableManager(_$AppDatabase db, $ChatsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChatsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChatsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChatsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> peerId = const Value.absent(),
                Value<String?> peerAddress = const Value.absent(),
                Value<String?> peerName = const Value.absent(),
                Value<int> lastChatSeq = const Value.absent(),
                Value<int> readUpTo = const Value.absent(),
                Value<int> peerReadUpTo = const Value.absent(),
                Value<int> unread = const Value.absent(),
                Value<int> unreadMentions = const Value.absent(),
                Value<int?> pinPosition = const Value.absent(),
                Value<bool> pinned = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> lastText = const Value.absent(),
                Value<int> lastAt = const Value.absent(),
                Value<String> about = const Value.absent(),
                Value<String?> avatarMedia = const Value.absent(),
                Value<String?> peerAvatar = const Value.absent(),
                Value<int> memberCount = const Value.absent(),
                Value<int> mutedUntil = const Value.absent(),
                Value<bool> archived = const Value.absent(),
                Value<String?> lastSenderId = const Value.absent(),
                Value<String> myTag = const Value.absent(),
                Value<String> myTagColor = const Value.absent(),
                Value<String> myPrivilegesJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatsCompanion(
                accountId: accountId,
                id: id,
                type: type,
                title: title,
                peerId: peerId,
                peerAddress: peerAddress,
                peerName: peerName,
                lastChatSeq: lastChatSeq,
                readUpTo: readUpTo,
                peerReadUpTo: peerReadUpTo,
                unread: unread,
                unreadMentions: unreadMentions,
                pinPosition: pinPosition,
                pinned: pinned,
                role: role,
                lastText: lastText,
                lastAt: lastAt,
                about: about,
                avatarMedia: avatarMedia,
                peerAvatar: peerAvatar,
                memberCount: memberCount,
                mutedUntil: mutedUntil,
                archived: archived,
                lastSenderId: lastSenderId,
                myTag: myTag,
                myTagColor: myTagColor,
                myPrivilegesJson: myPrivilegesJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String id,
                required String type,
                Value<String> title = const Value.absent(),
                Value<String?> peerId = const Value.absent(),
                Value<String?> peerAddress = const Value.absent(),
                Value<String?> peerName = const Value.absent(),
                Value<int> lastChatSeq = const Value.absent(),
                Value<int> readUpTo = const Value.absent(),
                Value<int> peerReadUpTo = const Value.absent(),
                Value<int> unread = const Value.absent(),
                Value<int> unreadMentions = const Value.absent(),
                Value<int?> pinPosition = const Value.absent(),
                Value<bool> pinned = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> lastText = const Value.absent(),
                Value<int> lastAt = const Value.absent(),
                Value<String> about = const Value.absent(),
                Value<String?> avatarMedia = const Value.absent(),
                Value<String?> peerAvatar = const Value.absent(),
                Value<int> memberCount = const Value.absent(),
                Value<int> mutedUntil = const Value.absent(),
                Value<bool> archived = const Value.absent(),
                Value<String?> lastSenderId = const Value.absent(),
                Value<String> myTag = const Value.absent(),
                Value<String> myTagColor = const Value.absent(),
                Value<String> myPrivilegesJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatsCompanion.insert(
                accountId: accountId,
                id: id,
                type: type,
                title: title,
                peerId: peerId,
                peerAddress: peerAddress,
                peerName: peerName,
                lastChatSeq: lastChatSeq,
                readUpTo: readUpTo,
                peerReadUpTo: peerReadUpTo,
                unread: unread,
                unreadMentions: unreadMentions,
                pinPosition: pinPosition,
                pinned: pinned,
                role: role,
                lastText: lastText,
                lastAt: lastAt,
                about: about,
                avatarMedia: avatarMedia,
                peerAvatar: peerAvatar,
                memberCount: memberCount,
                mutedUntil: mutedUntil,
                archived: archived,
                lastSenderId: lastSenderId,
                myTag: myTag,
                myTagColor: myTagColor,
                myPrivilegesJson: myPrivilegesJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ChatsTable, ChatRow>(table),
                  BaseReferences<_$AppDatabase, $ChatsTable, ChatRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChatsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChatsTable,
      ChatRow,
      $$ChatsTableFilterComposer,
      $$ChatsTableOrderingComposer,
      $$ChatsTableAnnotationComposer,
      $$ChatsTableCreateCompanionBuilder,
      $$ChatsTableUpdateCompanionBuilder,
      (ChatRow, BaseReferences<_$AppDatabase, $ChatsTable, ChatRow>),
      ChatRow,
      PrefetchHooks Function()
    >;
typedef $$MessagesTableCreateCompanionBuilder = MessagesCompanion Function({
  required String accountId,
  required String clientMsgId,
  Value<String?> id,
  required String chatId,
  Value<int?> chatSeq,
  required String senderId,
  required String sender,
  required int createdAt,
  Value<int?> editedAt,
  Value<int> revision,
  Value<bool> deleted,
  required String content,
  Value<String> reactions,
  Value<int> status,
  Value<String?> replyTo,
  Value<String> reactedBy,
  Value<String> attachments,
  Value<String?> error,
  Value<bool> voiceListened,
  Value<String?> forwardedFrom,
  Value<String?> forwardMetaJson,
  Value<bool> hideForwardSender,
  Value<bool> anonymousForward,
  Value<int> rowid,
});
typedef $$MessagesTableUpdateCompanionBuilder = MessagesCompanion Function({
  Value<String> accountId,
  Value<String> clientMsgId,
  Value<String?> id,
  Value<String> chatId,
  Value<int?> chatSeq,
  Value<String> senderId,
  Value<String> sender,
  Value<int> createdAt,
  Value<int?> editedAt,
  Value<int> revision,
  Value<bool> deleted,
  Value<String> content,
  Value<String> reactions,
  Value<int> status,
  Value<String?> replyTo,
  Value<String> reactedBy,
  Value<String> attachments,
  Value<String?> error,
  Value<bool> voiceListened,
  Value<String?> forwardedFrom,
  Value<String?> forwardMetaJson,
  Value<bool> hideForwardSender,
  Value<bool> anonymousForward,
  Value<int> rowid,
});

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get chatSeq => $composableBuilder(
    column: $table.chatSeq,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get senderId => $composableBuilder(
    column: $table.senderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sender => $composableBuilder(
    column: $table.sender,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get editedAt => $composableBuilder(
    column: $table.editedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get deleted => $composableBuilder(
    column: $table.deleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reactions => $composableBuilder(
    column: $table.reactions,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reactedBy => $composableBuilder(
    column: $table.reactedBy,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get attachments => $composableBuilder(
    column: $table.attachments,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get voiceListened => $composableBuilder(
    column: $table.voiceListened,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get forwardMetaJson => $composableBuilder(
    column: $table.forwardMetaJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get chatSeq => $composableBuilder(
    column: $table.chatSeq,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get senderId => $composableBuilder(
    column: $table.senderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sender => $composableBuilder(
    column: $table.sender,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get editedAt => $composableBuilder(
    column: $table.editedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get deleted => $composableBuilder(
    column: $table.deleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reactions => $composableBuilder(
    column: $table.reactions,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reactedBy => $composableBuilder(
    column: $table.reactedBy,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get attachments => $composableBuilder(
    column: $table.attachments,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get voiceListened => $composableBuilder(
    column: $table.voiceListened,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get forwardMetaJson => $composableBuilder(
    column: $table.forwardMetaJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<int> get chatSeq =>
      $composableBuilder(column: $table.chatSeq, builder: (column) => column);

  GeneratedColumn<String> get senderId =>
      $composableBuilder(column: $table.senderId, builder: (column) => column);

  GeneratedColumn<String> get sender =>
      $composableBuilder(column: $table.sender, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get editedAt =>
      $composableBuilder(column: $table.editedAt, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get reactions =>
      $composableBuilder(column: $table.reactions, builder: (column) => column);

  GeneratedColumn<int> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get replyTo =>
      $composableBuilder(column: $table.replyTo, builder: (column) => column);

  GeneratedColumn<String> get reactedBy =>
      $composableBuilder(column: $table.reactedBy, builder: (column) => column);

  GeneratedColumn<String> get attachments => $composableBuilder(
    column: $table.attachments,
    builder: (column) => column,
  );

  GeneratedColumn<String> get error =>
      $composableBuilder(column: $table.error, builder: (column) => column);

  GeneratedColumn<bool> get voiceListened => $composableBuilder(
    column: $table.voiceListened,
    builder: (column) => column,
  );

  GeneratedColumn<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => column,
  );

  GeneratedColumn<String> get forwardMetaJson => $composableBuilder(
    column: $table.forwardMetaJson,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => column,
  );
}

class $$MessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessagesTable,
          MessageRow,
          $$MessagesTableFilterComposer,
          $$MessagesTableOrderingComposer,
          $$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (
            MessageRow,
            BaseReferences<_$AppDatabase, $MessagesTable, MessageRow>,
          ),
          MessageRow,
          PrefetchHooks Function()
        > {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> clientMsgId = const Value.absent(),
                Value<String?> id = const Value.absent(),
                Value<String> chatId = const Value.absent(),
                Value<int?> chatSeq = const Value.absent(),
                Value<String> senderId = const Value.absent(),
                Value<String> sender = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int?> editedAt = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<String> reactions = const Value.absent(),
                Value<int> status = const Value.absent(),
                Value<String?> replyTo = const Value.absent(),
                Value<String> reactedBy = const Value.absent(),
                Value<String> attachments = const Value.absent(),
                Value<String?> error = const Value.absent(),
                Value<bool> voiceListened = const Value.absent(),
                Value<String?> forwardedFrom = const Value.absent(),
                Value<String?> forwardMetaJson = const Value.absent(),
                Value<bool> hideForwardSender = const Value.absent(),
                Value<bool> anonymousForward = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessagesCompanion(
                accountId: accountId,
                clientMsgId: clientMsgId,
                id: id,
                chatId: chatId,
                chatSeq: chatSeq,
                senderId: senderId,
                sender: sender,
                createdAt: createdAt,
                editedAt: editedAt,
                revision: revision,
                deleted: deleted,
                content: content,
                reactions: reactions,
                status: status,
                replyTo: replyTo,
                reactedBy: reactedBy,
                attachments: attachments,
                error: error,
                voiceListened: voiceListened,
                forwardedFrom: forwardedFrom,
                forwardMetaJson: forwardMetaJson,
                hideForwardSender: hideForwardSender,
                anonymousForward: anonymousForward,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String clientMsgId,
                Value<String?> id = const Value.absent(),
                required String chatId,
                Value<int?> chatSeq = const Value.absent(),
                required String senderId,
                required String sender,
                required int createdAt,
                Value<int?> editedAt = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                required String content,
                Value<String> reactions = const Value.absent(),
                Value<int> status = const Value.absent(),
                Value<String?> replyTo = const Value.absent(),
                Value<String> reactedBy = const Value.absent(),
                Value<String> attachments = const Value.absent(),
                Value<String?> error = const Value.absent(),
                Value<bool> voiceListened = const Value.absent(),
                Value<String?> forwardedFrom = const Value.absent(),
                Value<String?> forwardMetaJson = const Value.absent(),
                Value<bool> hideForwardSender = const Value.absent(),
                Value<bool> anonymousForward = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessagesCompanion.insert(
                accountId: accountId,
                clientMsgId: clientMsgId,
                id: id,
                chatId: chatId,
                chatSeq: chatSeq,
                senderId: senderId,
                sender: sender,
                createdAt: createdAt,
                editedAt: editedAt,
                revision: revision,
                deleted: deleted,
                content: content,
                reactions: reactions,
                status: status,
                replyTo: replyTo,
                reactedBy: reactedBy,
                attachments: attachments,
                error: error,
                voiceListened: voiceListened,
                forwardedFrom: forwardedFrom,
                forwardMetaJson: forwardMetaJson,
                hideForwardSender: hideForwardSender,
                anonymousForward: anonymousForward,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MessagesTable, MessageRow>(table),
                  BaseReferences<_$AppDatabase, $MessagesTable, MessageRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessagesTable,
      MessageRow,
      $$MessagesTableFilterComposer,
      $$MessagesTableOrderingComposer,
      $$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (MessageRow, BaseReferences<_$AppDatabase, $MessagesTable, MessageRow>),
      MessageRow,
      PrefetchHooks Function()
    >;
typedef $$OutboxTableCreateCompanionBuilder = OutboxCompanion Function({
  required String accountId,
  required String clientMsgId,
  required String chatId,
  required String content,
  Value<String?> replyTo,
  Value<int> attempts,
  Value<int> nextAttemptAt,
  Value<String?> forwardedFrom,
  Value<bool> hideForwardSender,
  Value<bool> anonymousForward,
  Value<int> rowid,
});
typedef $$OutboxTableUpdateCompanionBuilder = OutboxCompanion Function({
  Value<String> accountId,
  Value<String> clientMsgId,
  Value<String> chatId,
  Value<String> content,
  Value<String?> replyTo,
  Value<int> attempts,
  Value<int> nextAttemptAt,
  Value<String?> forwardedFrom,
  Value<bool> hideForwardSender,
  Value<bool> anonymousForward,
  Value<int> rowid,
});

class $$OutboxTableFilterComposer
    extends Composer<_$AppDatabase, $OutboxTable> {
  $$OutboxTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OutboxTableOrderingComposer
    extends Composer<_$AppDatabase, $OutboxTable> {
  $$OutboxTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OutboxTableAnnotationComposer
    extends Composer<_$AppDatabase, $OutboxTable> {
  $$OutboxTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get clientMsgId => $composableBuilder(
    column: $table.clientMsgId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get replyTo =>
      $composableBuilder(column: $table.replyTo, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<int> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get forwardedFrom => $composableBuilder(
    column: $table.forwardedFrom,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get hideForwardSender => $composableBuilder(
    column: $table.hideForwardSender,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get anonymousForward => $composableBuilder(
    column: $table.anonymousForward,
    builder: (column) => column,
  );
}

class $$OutboxTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OutboxTable,
          OutboxRow,
          $$OutboxTableFilterComposer,
          $$OutboxTableOrderingComposer,
          $$OutboxTableAnnotationComposer,
          $$OutboxTableCreateCompanionBuilder,
          $$OutboxTableUpdateCompanionBuilder,
          (OutboxRow, BaseReferences<_$AppDatabase, $OutboxTable, OutboxRow>),
          OutboxRow,
          PrefetchHooks Function()
        > {
  $$OutboxTableTableManager(_$AppDatabase db, $OutboxTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OutboxTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OutboxTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OutboxTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> clientMsgId = const Value.absent(),
                Value<String> chatId = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<String?> replyTo = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<int> nextAttemptAt = const Value.absent(),
                Value<String?> forwardedFrom = const Value.absent(),
                Value<bool> hideForwardSender = const Value.absent(),
                Value<bool> anonymousForward = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxCompanion(
                accountId: accountId,
                clientMsgId: clientMsgId,
                chatId: chatId,
                content: content,
                replyTo: replyTo,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                forwardedFrom: forwardedFrom,
                hideForwardSender: hideForwardSender,
                anonymousForward: anonymousForward,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String clientMsgId,
                required String chatId,
                required String content,
                Value<String?> replyTo = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<int> nextAttemptAt = const Value.absent(),
                Value<String?> forwardedFrom = const Value.absent(),
                Value<bool> hideForwardSender = const Value.absent(),
                Value<bool> anonymousForward = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxCompanion.insert(
                accountId: accountId,
                clientMsgId: clientMsgId,
                chatId: chatId,
                content: content,
                replyTo: replyTo,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                forwardedFrom: forwardedFrom,
                hideForwardSender: hideForwardSender,
                anonymousForward: anonymousForward,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OutboxTable, OutboxRow>(table),
                  BaseReferences<_$AppDatabase, $OutboxTable, OutboxRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OutboxTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OutboxTable,
      OutboxRow,
      $$OutboxTableFilterComposer,
      $$OutboxTableOrderingComposer,
      $$OutboxTableAnnotationComposer,
      $$OutboxTableCreateCompanionBuilder,
      $$OutboxTableUpdateCompanionBuilder,
      (OutboxRow, BaseReferences<_$AppDatabase, $OutboxTable, OutboxRow>),
      OutboxRow,
      PrefetchHooks Function()
    >;
typedef $$DraftsTableCreateCompanionBuilder = DraftsCompanion Function({
  required String accountId,
  required String chatId,
  required String body,
  required int updatedAt,
  Value<int> rowid,
});
typedef $$DraftsTableUpdateCompanionBuilder = DraftsCompanion Function({
  Value<String> accountId,
  Value<String> chatId,
  Value<String> body,
  Value<int> updatedAt,
  Value<int> rowid,
});

class $$DraftsTableFilterComposer
    extends Composer<_$AppDatabase, $DraftsTable> {
  $$DraftsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DraftsTableOrderingComposer
    extends Composer<_$AppDatabase, $DraftsTable> {
  $$DraftsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DraftsTableAnnotationComposer
    extends Composer<_$AppDatabase, $DraftsTable> {
  $$DraftsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$DraftsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DraftsTable,
          Draft,
          $$DraftsTableFilterComposer,
          $$DraftsTableOrderingComposer,
          $$DraftsTableAnnotationComposer,
          $$DraftsTableCreateCompanionBuilder,
          $$DraftsTableUpdateCompanionBuilder,
          (Draft, BaseReferences<_$AppDatabase, $DraftsTable, Draft>),
          Draft,
          PrefetchHooks Function()
        > {
  $$DraftsTableTableManager(_$AppDatabase db, $DraftsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DraftsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DraftsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DraftsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> chatId = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DraftsCompanion(
                accountId: accountId,
                chatId: chatId,
                body: body,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String chatId,
                required String body,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => DraftsCompanion.insert(
                accountId: accountId,
                chatId: chatId,
                body: body,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DraftsTable, Draft>(table),
                  BaseReferences<_$AppDatabase, $DraftsTable, Draft>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DraftsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DraftsTable,
      Draft,
      $$DraftsTableFilterComposer,
      $$DraftsTableOrderingComposer,
      $$DraftsTableAnnotationComposer,
      $$DraftsTableCreateCompanionBuilder,
      $$DraftsTableUpdateCompanionBuilder,
      (Draft, BaseReferences<_$AppDatabase, $DraftsTable, Draft>),
      Draft,
      PrefetchHooks Function()
    >;
typedef $$KnownUsersTableCreateCompanionBuilder = KnownUsersCompanion Function({
  required String accountId,
  required String id,
  required String address,
  required String username,
  required String data,
  required int updatedAt,
  Value<int> rowid,
});
typedef $$KnownUsersTableUpdateCompanionBuilder = KnownUsersCompanion Function({
  Value<String> accountId,
  Value<String> id,
  Value<String> address,
  Value<String> username,
  Value<String> data,
  Value<int> updatedAt,
  Value<int> rowid,
});

class $$KnownUsersTableFilterComposer
    extends Composer<_$AppDatabase, $KnownUsersTable> {
  $$KnownUsersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$KnownUsersTableOrderingComposer
    extends Composer<_$AppDatabase, $KnownUsersTable> {
  $$KnownUsersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$KnownUsersTableAnnotationComposer
    extends Composer<_$AppDatabase, $KnownUsersTable> {
  $$KnownUsersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get address =>
      $composableBuilder(column: $table.address, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$KnownUsersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $KnownUsersTable,
          KnownUserRow,
          $$KnownUsersTableFilterComposer,
          $$KnownUsersTableOrderingComposer,
          $$KnownUsersTableAnnotationComposer,
          $$KnownUsersTableCreateCompanionBuilder,
          $$KnownUsersTableUpdateCompanionBuilder,
          (
            KnownUserRow,
            BaseReferences<_$AppDatabase, $KnownUsersTable, KnownUserRow>,
          ),
          KnownUserRow,
          PrefetchHooks Function()
        > {
  $$KnownUsersTableTableManager(_$AppDatabase db, $KnownUsersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$KnownUsersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$KnownUsersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$KnownUsersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<String> address = const Value.absent(),
                Value<String> username = const Value.absent(),
                Value<String> data = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => KnownUsersCompanion(
                accountId: accountId,
                id: id,
                address: address,
                username: username,
                data: data,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String id,
                required String address,
                required String username,
                required String data,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => KnownUsersCompanion.insert(
                accountId: accountId,
                id: id,
                address: address,
                username: username,
                data: data,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$KnownUsersTable, KnownUserRow>(table),
                  BaseReferences<_$AppDatabase, $KnownUsersTable, KnownUserRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$KnownUsersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $KnownUsersTable,
      KnownUserRow,
      $$KnownUsersTableFilterComposer,
      $$KnownUsersTableOrderingComposer,
      $$KnownUsersTableAnnotationComposer,
      $$KnownUsersTableCreateCompanionBuilder,
      $$KnownUsersTableUpdateCompanionBuilder,
      (
        KnownUserRow,
        BaseReferences<_$AppDatabase, $KnownUsersTable, KnownUserRow>,
      ),
      KnownUserRow,
      PrefetchHooks Function()
    >;
typedef $$ChatMembersTableCreateCompanionBuilder =
    ChatMembersCompanion Function({
      required String accountId,
      required String chatId,
      required String userId,
      Value<String> role,
      Value<String> tag,
      Value<String> tagColor,
      Value<String> privilegesJson,
      Value<int> rowid,
    });
typedef $$ChatMembersTableUpdateCompanionBuilder =
    ChatMembersCompanion Function({
      Value<String> accountId,
      Value<String> chatId,
      Value<String> userId,
      Value<String> role,
      Value<String> tag,
      Value<String> tagColor,
      Value<String> privilegesJson,
      Value<int> rowid,
    });

class $$ChatMembersTableFilterComposer
    extends Composer<_$AppDatabase, $ChatMembersTable> {
  $$ChatMembersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tagColor => $composableBuilder(
    column: $table.tagColor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get privilegesJson => $composableBuilder(
    column: $table.privilegesJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChatMembersTableOrderingComposer
    extends Composer<_$AppDatabase, $ChatMembersTable> {
  $$ChatMembersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tagColor => $composableBuilder(
    column: $table.tagColor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get privilegesJson => $composableBuilder(
    column: $table.privilegesJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChatMembersTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChatMembersTable> {
  $$ChatMembersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get tag =>
      $composableBuilder(column: $table.tag, builder: (column) => column);

  GeneratedColumn<String> get tagColor =>
      $composableBuilder(column: $table.tagColor, builder: (column) => column);

  GeneratedColumn<String> get privilegesJson => $composableBuilder(
    column: $table.privilegesJson,
    builder: (column) => column,
  );
}

class $$ChatMembersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChatMembersTable,
          ChatMemberRow,
          $$ChatMembersTableFilterComposer,
          $$ChatMembersTableOrderingComposer,
          $$ChatMembersTableAnnotationComposer,
          $$ChatMembersTableCreateCompanionBuilder,
          $$ChatMembersTableUpdateCompanionBuilder,
          (
            ChatMemberRow,
            BaseReferences<_$AppDatabase, $ChatMembersTable, ChatMemberRow>,
          ),
          ChatMemberRow,
          PrefetchHooks Function()
        > {
  $$ChatMembersTableTableManager(_$AppDatabase db, $ChatMembersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChatMembersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChatMembersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChatMembersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> chatId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> tag = const Value.absent(),
                Value<String> tagColor = const Value.absent(),
                Value<String> privilegesJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatMembersCompanion(
                accountId: accountId,
                chatId: chatId,
                userId: userId,
                role: role,
                tag: tag,
                tagColor: tagColor,
                privilegesJson: privilegesJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String chatId,
                required String userId,
                Value<String> role = const Value.absent(),
                Value<String> tag = const Value.absent(),
                Value<String> tagColor = const Value.absent(),
                Value<String> privilegesJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatMembersCompanion.insert(
                accountId: accountId,
                chatId: chatId,
                userId: userId,
                role: role,
                tag: tag,
                tagColor: tagColor,
                privilegesJson: privilegesJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ChatMembersTable, ChatMemberRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ChatMembersTable,
                    ChatMemberRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChatMembersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChatMembersTable,
      ChatMemberRow,
      $$ChatMembersTableFilterComposer,
      $$ChatMembersTableOrderingComposer,
      $$ChatMembersTableAnnotationComposer,
      $$ChatMembersTableCreateCompanionBuilder,
      $$ChatMembersTableUpdateCompanionBuilder,
      (
        ChatMemberRow,
        BaseReferences<_$AppDatabase, $ChatMembersTable, ChatMemberRow>,
      ),
      ChatMemberRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$AccountsTableTableManager get accounts =>
      $$AccountsTableTableManager(_db, _db.accounts);
  $$ChatsTableTableManager get chats =>
      $$ChatsTableTableManager(_db, _db.chats);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$OutboxTableTableManager get outbox =>
      $$OutboxTableTableManager(_db, _db.outbox);
  $$DraftsTableTableManager get drafts =>
      $$DraftsTableTableManager(_db, _db.drafts);
  $$KnownUsersTableTableManager get knownUsers =>
      $$KnownUsersTableTableManager(_db, _db.knownUsers);
  $$ChatMembersTableTableManager get chatMembers =>
      $$ChatMembersTableTableManager(_db, _db.chatMembers);
}
