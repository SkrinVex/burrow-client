import 'dart:convert' show jsonDecode;
import 'dart:io' show File, InternetAddress, InternetAddressType;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;

import '../app_version.dart';
import '../auth/qr_login.dart';
import 'models.dart';
import 'server_features.dart';
import '../text/links.dart' show containsWholeLink;

/// То, что нужно SyncEngine от сервера. Отдельный интерфейс — чтобы в тестах
/// подменить сервер и проверить правила против дублей без сети.
abstract interface class BurrowApi {
  Future<SyncPage> sync(int since);
  Future<List<Chat>> chats();
  Future<List<Message>> history(String chatId, {int? before, int limit});
  Future<List<Message>> historyAround(String chatId, String id);
  Future<Message> send(
    String chatId,
    String clientMsgId,
    Content content, {
    String? replyTo,
    String? forwardedFrom,
    bool hideForwardSender = false,
    bool anonymousForward = false,
  });
  Future<void> markRead(String chatId, int upTo);
  Future<Message> edit(String messageId, String text, {LinkPreview? preview});
  Future<void> deleteMessage(String messageId, {required bool forAll});
  Future<Message> react(String messageId, String emoji, {required bool on});
  Future<void> markVoiceListened(String messageId);
  Future<bool> supports(String feature);
}

class ApiClient implements BurrowApi {
  ApiClient({required String apiBase, String? token, Dio? dio})
    : _apiBase = apiBase,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: apiBase,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
              headers: {clientHeaderName: clientHeader, if (token != null) 'Authorization': 'Bearer $token'},
            ),
          );

  final String _apiBase;
  final Dio _dio;

  /// Находит API по домену: `GET https://{domain}/.well-known/burrow`.
  /// Пользователь вводит только домен. Для локальной разработки — http://host:port
  /// (в релизной сборке http разрешён только для своего компьютера и локальной сети).
  ///
  /// Ответу сервера верим не во всём: введённый адрес и API должны быть его доменом
  /// или поддоменами этого домена, API — только по https.
  /// Иначе подменённый ответ увёл бы пароль на чужой хост.
  static Future<ServerInfo> discover(String input, {Dio? dio, @visibleForTesting AppVersion? mine}) async {
    var s = input.trim();
    if (s.isEmpty) throw ApiException(0, 'empty_domain', 'Введите адрес сервера');
    final explicitHttp = s.startsWith('http://');
    if (!explicitHttp && !s.startsWith('https://')) s = 'https://$s';
    final Uri uri;
    try {
      uri = Uri.parse(s);
    } on FormatException {
      throw ApiException(0, 'bad_address', 'Некорректный адрес сервера');
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty || uri.userInfo.isNotEmpty) {
      throw ApiException(0, 'bad_address', 'Некорректный адрес сервера');
    }
    if (explicitHttp && kReleaseMode && !isLocalHost(host)) {
      throw ApiException(0, 'insecure', 'Без https можно подключаться только к серверу в локальной сети');
    }
    final d =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: false,
          ),
        );
    final ServerInfo info;
    try {
      final r = await d.getUri<Object?>(
        Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: '/.well-known/burrow'),
      );
      final data = r.data;
      info = ServerInfo.fromJson(
        data is String ? jsonDecode(data) as Map<String, dynamic> : data! as Map<String, dynamic>,
      );
    } on DioException catch (e) {
      throw _wrap(e, fallback: 'Не удалось найти сервер Burrow по этому адресу');
    } catch (_) {
      // Ответ есть, но это не Burrow (HTML, чужой JSON, пустое тело).
      throw ApiException(0, 'not_burrow', 'По этому адресу не сервер Burrow');
    }
    // Локальный сервер без TLS сообщает https-адрес по умолчанию — подстраиваемся.
    if (explicitHttp) {
      final api = Uri.parse(info.api);
      return ServerInfo(
        server: info.server,
        api: api.replace(scheme: 'http', host: uri.host, port: uri.port).toString(),
        version: info.version,
        registration: info.registration,
        maxFileMb: info.maxFileMb,
        minClientVersion: info.minClientVersion,
        latestClientVersion: info.latestClientVersion,
        downloadUrl: info.downloadUrl,
        directUpdates: info.directUpdates,
      )._checkClient(mine);
    }
    // Домен адресов может быть короче адреса сервера: адреса @имя:example.com,
    // а сервер живёт на burrow.example.com. Поэтому введённый хост и хост API
    // должны быть этим доменом или его поддоменами — но не чужим доменом.
    final domain = info.server.toLowerCase();
    bool within(String h) => h == domain || h.endsWith('.$domain');
    final api = Uri.tryParse(info.api);
    final apiHost = api?.host.toLowerCase() ?? '';
    if (!domain.contains('.') ||
        !within(host) ||
        api == null ||
        api.scheme != 'https' ||
        api.userInfo.isNotEmpty ||
        !within(apiHost)) {
      throw ApiException(0, 'server_mismatch', 'Сервер по адресу $host представился иначе — подключение отменено');
    }
    return info._checkClient(mine);
  }

  /// Свой компьютер или локальная сеть: localhost, 127/8, 10/8, 172.16/12, 192.168/16, ::1, *.local.
  static bool isLocalHost(String host) {
    if (host == 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return true;
    final h = host.startsWith('[') ? host.substring(1, host.length - 1) : host;
    final ip = InternetAddress.tryParse(h);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168);
    }
    return (b[0] & 0xfe) == 0xfc; // fc00::/7
  }

  /// Сегмент пути экранируется: id из ответа сервера не превратится в «../».
  static String _seg(String id) => Uri.encodeComponent(id);

  /// [versioned] — сервер проверяет версию приложения на этом пути. Выход, `/about`,
  /// `/.well-known` и удаление пуш-регистрации открыты всем версиям: их успех не значит,
  /// что порог сняли.
  Future<T> _call<T>(Future<T> Function() f, {bool versioned = true}) async {
    try {
      final r = await f();
      // Сервер снова пускает (порог сняли) — экран обновления больше не нужен.
      if (versioned && ClientOutdated.of(_apiBase) != null) ClientOutdated.clear(_apiBase);
      return r;
    } on DioException catch (e) {
      final err = e.response?.data is Map ? (e.response!.data as Map)['error'] : null;
      if (e.response?.statusCode == 426 && err is Map && err['code'] == 'client_outdated') {
        ClientOutdated.report(_apiBase, OutdatedInfo.fromError(err));
      }
      throw _wrap(e);
    }
  }

  static ApiException _wrap(DioException e, {String? fallback}) {
    final data = e.response?.data;
    final status = e.response?.statusCode ?? 0;
    Duration? retry;
    final header = int.tryParse(e.response?.headers.value('retry-after') ?? '');
    if (header != null) retry = Duration(seconds: header);
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      final after = (err['retry_after'] as num?)?.toInt();
      if (after != null) retry = Duration(seconds: after);
      return ApiException(
        status,
        err['code'] as String? ?? 'error',
        err['message'] as String? ?? '',
        retryAfter: retry,
      );
    }
    if (status == 429) {
      return ApiException(status, 'rate_limited', 'Слишком много запросов, подождите', retryAfter: retry);
    }
    if (status == 401) return ApiException(status, 'unauthorized', 'Нужно войти');
    return ApiException(e.response?.statusCode ?? 0, 'network', fallback ?? 'Нет связи с сервером');
  }

  // Данные входа ни при каких перенаправлениях не покидают выбранный сервер.
  Future<Map<String, dynamic>?> _qrPost(String path, Map<String, String> data) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(path, data: data, options: Options(followRedirects: false));
    return res.data;
  });
  Future<LoginChallenge> startQR(String platform) async =>
      LoginChallenge.fromJson((await _qrPost('/auth/qr/start', {'platform': platform}))!);
  Future<LoginResult?> pollQR(LoginChallenge qr) async {
    final json = await _qrPost('/auth/qr/poll', qr.proof());
    return json == null ? null : LoginResult.parse(json);
  }

  Future<void> cancelQR(LoginChallenge qr) async {
    await _qrPost('/auth/qr/cancel', qr.proof());
  }

  Future<LoginPreview> inspectQR(String scan) async =>
      LoginPreview.fromJson((await _qrPost('/me/qr/inspect', {'scan': scan}))!);
  Future<void> approveQR(String scan, String check) async {
    await _qrPost('/me/qr/approve', {'scan': scan, 'check': check});
  }

  Future<LoginResult> login(String username, String password, {String device = 'Burrow', String platform = ''}) =>
      _call(() async {
        final r = await _dio.post<Map<String, dynamic>>(
          '/auth/login',
          data: {'username': username, 'password': password, 'device_name': device, 'platform': platform},
        );
        return LoginResult.parse(r.data!);
      });

  Future<LoginResult> register({
    required String username,
    required String password,
    String? displayName,
    String? invite,
    String device = 'Burrow',
    String platform = '',
  }) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/auth/register',
      data: {
        'username': username,
        'password': password,
        if (displayName != null && displayName.isNotEmpty) 'display_name': displayName,
        if (invite != null && invite.isNotEmpty) 'invite_code': invite,
        'device_name': device,
        'platform': platform,
      },
    );
    return LoginResult.parse(r.data!);
  });

  /// Новый пароль по одноразовому коду от администратора сервера.
  Future<LoginResult> resetPassword({
    required String username,
    required String code,
    required String password,
    String device = 'Burrow',
    String platform = '',
  }) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/auth/reset',
      data: {'username': username, 'code': code, 'password': password, 'device_name': device, 'platform': platform},
    );
    return LoginResult.parse(r.data!);
  });

  /// Смена своего пароля; остальные устройства выходят.
  Future<void> changePassword(String oldPassword, String newPassword) =>
      _call(() => _dio.put<void>('/me/password', data: {'old_password': oldPassword, 'new_password': newPassword}));

  Future<void> logout() => _call(() => _dio.post<void>('/auth/logout'), versioned: false);

  Future<User> me() => _call(() async => User.fromJson((await _dio.get<Map<String, dynamic>>('/me')).data!));

  Future<User> user(String address) => _call(
    () async => User.fromJson((await _dio.get<Map<String, dynamic>>('/users/${Uri.encodeComponent(address)}')).data!),
  );

  @override
  Future<List<Chat>> chats() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/chats');
    return [for (final c in r.data!['chats'] as List) Chat.fromJson(c as Map<String, dynamic>)];
  });

  Future<Chat> openDirect(String peer) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>('/chats', data: {'type': 'direct', 'peer': peer});
    return Chat.fromJson(r.data!);
  });

  Future<Chat> createGroup(String title, List<String> members, {bool channel = false, String about = ''}) =>
      _call(() async {
        final r = await _dio.post<Map<String, dynamic>>(
          '/chats',
          data: {'type': channel ? 'channel' : 'group', 'title': title, 'about': about, 'members': members},
        );
        return Chat.fromJson(r.data!);
      });

  Future<Chat> chat(String chatId) =>
      _call(() async => Chat.fromJson((await _dio.get<Map<String, dynamic>>('/chats/${_seg(chatId)}')).data!));

  /// Участники чата с ролями (для экрана группы).
  Future<List<Member>> memberList(String chatId, {int limit = 200}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/chats/${_seg(chatId)}/members', queryParameters: {'limit': limit});
    return [for (final m in r.data!['members'] as List) Member.fromJson(m as Map<String, dynamic>)];
  });

  Future<List<Map<String, dynamic>>> groupActivity(String id) => _call(
    () async => (await _dio.get<List<dynamic>>('/chats/${_seg(id)}/activity')).data!.cast<Map<String, dynamic>>(),
  );

  Future<Map<String, int>> activeVoiceRooms() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/voice/active')).data!;
    return {
      for (final entry in data.entries)
        if (entry.value is int && entry.value > 0 && entry.value <= 8) entry.key: entry.value as int,
    };
  });

  Future<Map<String, dynamic>> voiceRoomState(String chatId) =>
      _call(() async => (await _dio.get<Map<String, dynamic>>('/chats/${_seg(chatId)}/voice/state')).data!);

  Future<Chat> addMembers(String chatId, List<String> usernames) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>('/chats/${_seg(chatId)}/members', data: {'usernames': usernames});
    return Chat.fromJson(r.data!);
  });

  /// Исключить участника; без [userId] — выйти самому.
  Future<void> removeMember(String chatId, [String? userId]) =>
      _call(() => _dio.delete<void>('/chats/${_seg(chatId)}/members/${_seg(userId ?? 'me')}'));

  Future<void> changeHistory(String id, {required bool remove, required bool both}) => _call(() async {
    await _dio.post<void>(
      '/chats/${_seg(id)}/history',
      data: {'action': remove ? 'remove' : 'clear', 'scope': both ? 'both' : 'self'},
    );
  });

  /// Удалить группу или канал у всех. [moderator] — от имени администратора сервера (любой чат).
  Future<void> deleteChat(String chatId, {bool moderator = false}) =>
      _call(() => _dio.delete<void>(moderator ? '$_admin/chats/${_seg(chatId)}' : '/chats/${_seg(chatId)}'));

  Future<void> setRole(String chatId, String userId, String role) =>
      _call(() => _dio.put<void>('/chats/${_seg(chatId)}/members/${_seg(userId)}/role', data: {'role': role}));

  /// Назначить тег, цвет (#RRGGBB) и права участника (признак link_privileges).
  Future<Member> updateMemberTag(
    String chatId,
    String userId, {
    String? tag,
    String? tagColor,
    List<String>? privileges,
  }) => _call(() async {
    if (!await supports(ServerFeatures.linkPrivileges)) {
      throw ApiException(0, 'unsupported', 'Сервер пока не поддерживает теги и права по ссылкам');
    }
    final r = await _dio.put<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/members/${_seg(userId)}/tag',
      data: {'tag': ?tag, 'tag_color': ?tagColor, 'privileges': ?privileges},
    );
    return Member.fromJson(r.data!);
  });

  Future<Chat> updateChat(String chatId, {String? title, String? about, String? avatarMedia}) => _call(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}',
      data: {'title': ?title, 'about': ?about, 'avatar_media': ?avatarMedia},
    );
    return Chat.fromJson(r.data!);
  });

  /// Мои настройки чата: без звука (мс; -1 — навсегда, 0 — включить), закреп, архив.
  Future<Chat> chatPrefs(String chatId, {int? mutedUntil, bool? pinned, List<String>? pinOrder, bool? archived}) =>
      _call(() async {
        final r = await _dio.patch<Map<String, dynamic>>(
          '/chats/${_seg(chatId)}/prefs',
          data: {'muted_until': ?mutedUntil, 'pinned': ?pinned, 'pin_order': ?pinOrder, 'archived': ?archived},
        );
        return Chat.fromJson(r.data!);
      });

  Future<List<PersonalUser>> personalUsers() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/me/personal');
    return [for (final row in r.data!['users'] as List) PersonalUser.fromJson(row as Map<String, dynamic>)];
  });
  Future<void> setPersonal(String id, {String? nickname, bool? blocked}) => _call(() async {
    await _dio.patch<void>('/me/personal/${_seg(id)}', data: {'nickname': ?nickname, 'blocked': ?blocked});
  });
  Future<void> setPrivacy(String key, String value) => _call(() async {
    await _dio.patch<void>(
      '/me',
      data: {
        'privacy': {key: value},
      },
    );
  });

  Future<User> updateMe({String? displayName, String? bio, String? avatarMedia, Privacy? privacy}) => _call(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/me',
      data: {
        'display_name': ?displayName,
        'bio': ?bio,
        'avatar_media': ?avatarMedia,
        if (privacy != null) 'privacy': {'groups': privacy.groups, 'last_seen': privacy.lastSeen},
      },
    );
    return User.fromJson(r.data!);
  });

  /// Инвайты на сервер (только для администратора сервера).
  Future<List<Invite>> invites() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('$_admin/invites');
    return [for (final i in r.data!['invites'] as List) Invite.fromJson(i as Map<String, dynamic>)];
  });

  Future<Invite> createInvite({int maxUses = 1, int ttlHours = 168}) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '$_admin/invites',
      data: {'max_uses': maxUses, 'ttl_hours': ttlHours},
    );
    return Invite.fromJson(r.data!);
  });

  Future<void> revokeInvite(String code) => _call(() => _dio.delete<void>('$_admin/invites/${_seg(code)}'));

  /// Админка живёт рядом с /api/v1: …/api/v1 → …/admin/v1 (абсолютный адрес, мимо baseUrl).
  Future<ServerStats> serverStats() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('$_admin/stats');
    return ServerStats.fromJson(r.data!);
  });

  Future<List<ServerSetting>> serverSettings() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('$_admin/settings');
    return ServerSetting.listFromJson(r.data!);
  });

  Future<List<ServerSetting>> setServerSettings(Map<String, Object> changes) => _call(() async {
    final r = await _dio.patch<Map<String, dynamic>>('$_admin/settings', data: changes);
    return ServerSetting.listFromJson(r.data!);
  });

  Future<List<ServerSetting>> resetServerSetting(String key) => _call(() async {
    final r = await _dio.delete<Map<String, dynamic>>('$_admin/settings/${_seg(key)}');
    return ServerSetting.listFromJson(r.data!);
  });

  /// Люди на сервере (для администратора): поиск по имени, сначала новые.
  Future<({List<Account> users, int total})> accounts({String query = '', int limit = 50, int offset = 0}) =>
      _call(() async {
        final r = await _dio.get<Map<String, dynamic>>(
          '$_admin/users',
          queryParameters: {'q': query, 'limit': limit, 'offset': offset},
        );
        return (
          users: [for (final u in r.data!['users'] as List) Account.fromJson(u as Map<String, dynamic>)],
          total: (r.data!['total'] as num?)?.toInt() ?? 0,
        );
      });

  Future<Account> account(String id) =>
      _call(() async => Account.fromJson((await _dio.get<Map<String, dynamic>>('$_admin/users/${_seg(id)}')).data!));

  Future<Account> setBlocked(String id, {required bool blocked}) => _call(() async {
    final path = '$_admin/users/${_seg(id)}/block';
    final r = blocked ? await _dio.post<Map<String, dynamic>>(path) : await _dio.delete<Map<String, dynamic>>(path);
    return Account.fromJson(r.data!);
  });

  Future<Account> setServerAdmin(String id, {required bool admin}) => _call(() async {
    final r = await _dio.put<Map<String, dynamic>>('$_admin/users/${_seg(id)}/admin', data: {'admin': admin});
    return Account.fromJson(r.data!);
  });

  Future<ResetCode> createResetCode(String id) => _call(
    () async =>
        ResetCode.fromJson((await _dio.post<Map<String, dynamic>>('$_admin/users/${_seg(id)}/reset-code')).data!),
  );

  Future<Account> deleteAccount(String id) =>
      _call(() async => Account.fromJson((await _dio.delete<Map<String, dynamic>>('$_admin/users/${_seg(id)}')).data!));

  /// Страницы и контакты администратора; работает и без входа.
  Future<ServerAbout> about() =>
      _call(() async => ServerAbout.fromJson((await _dio.get<Map<String, dynamic>>('/about')).data!), versioned: false);

  Future<List<ServerPage>> adminPages() => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('$_admin/pages');
    return [for (final p in r.data!['pages'] as List) ServerPage.fromJson(p as Map<String, dynamic>)];
  });

  Future<ServerPage> adminPage(String slug) => _call(
    () async => ServerPage.fromJson((await _dio.get<Map<String, dynamic>>('$_admin/pages/${_seg(slug)}')).data!),
  );

  Future<ServerPage> savePage(String slug, {required String title, required String body, bool visible = true}) =>
      _call(() async {
        final r = await _dio.put<Map<String, dynamic>>(
          '$_admin/pages/${_seg(slug)}',
          data: {'title': title, 'body': body, 'visible': visible},
        );
        return ServerPage.fromJson(r.data!);
      });

  /// Своя страница удаляется, встроенной возвращается шаблон.
  Future<void> deletePage(String slug) => _call(() => _dio.delete<void>('$_admin/pages/${_seg(slug)}'));

  Future<List<ServerContact>> setContacts(List<ServerContact> contacts) => _call(() async {
    final r = await _dio.put<Map<String, dynamic>>(
      '$_admin/contacts',
      data: {
        'contacts': [for (final c in contacts) c.toJson()],
      },
    );
    return [for (final c in r.data!['contacts'] as List) ServerContact.fromJson(c as Map<String, dynamic>)];
  });

  /// Адрес сайта сервера: …/api/v1 → корень.
  String get origin => _dio.options.baseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '');

  String get _admin => _dio.options.baseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '/admin/v1');

  /// Подсказки после «@имя:»: серверы, с которыми есть федерация; сначала те, что уже звучали в чате.
  Future<List<String>> servers(String chatId, {String query = ''}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/chats/${_seg(chatId)}/servers', queryParameters: {'q': query});
    return [for (final s in r.data!['servers'] as List) (s as Map<String, dynamic>)['domain'] as String];
  });

  /// Подсказки при вводе «@»: участники чата, сначала совпадения по username.
  Future<List<User>> members(String chatId, {String query = '', int limit = 20}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/members',
      queryParameters: {'q': query, 'limit': limit},
    );
    return [
      for (final m in r.data!['members'] as List)
        User.fromJson((m as Map<String, dynamic>)['user'] as Map<String, dynamic>),
    ];
  });

  @override
  Future<List<Message>> history(String chatId, {int? before, int limit = 50}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/messages',
      queryParameters: {'limit': limit, 'before': ?before},
    );
    return [for (final m in r.data!['messages'] as List) Message.fromJson(m as Map<String, dynamic>)];
  });

  @override
  Future<List<Message>> historyAround(String chatId, String id) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/chats/${_seg(chatId)}/messages', queryParameters: {'around': id});
    return [for (final m in r.data!['messages'] as List) Message.fromJson(m as Map<String, dynamic>)];
  });

  Future<MessageSearchPage> searchMessages(String chatId, String query, {int? before}) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/messages/search',
      data: {'query': query, 'before': ?before},
    );
    return (
      hits: [for (final m in r.data!['hits'] as List) MessageSearchHit.fromJson(m as Map<String, dynamic>)],
      nextBefore: r.data!['next_before'] as int?,
    );
  });

  @override
  Future<Message> send(
    String chatId,
    String clientMsgId,
    Content content, {
    String? replyTo,
    String? forwardedFrom,
    bool hideForwardSender = false,
    bool anonymousForward = false,
  }) => _call(() async {
    final canForward = forwardedFrom != null && await supports(ServerFeatures.messageForward);
    final canAnon = canForward && await supports(ServerFeatures.messageForwardAnonymous);
    final hideOnOldServer = anonymousForward && !canAnon;
    final r = await _dio.post<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/messages',
      data: {
        'client_msg_id': clientMsgId,
        'content': await _gated(content.toJson()),
        'reply_to': ?replyTo,
        if (canForward) 'forwarded_from': forwardedFrom,
        if (canForward && (hideForwardSender || hideOnOldServer)) 'hide_forward_sender': true,
        if (canForward && canAnon && anonymousForward && !hideForwardSender) 'anonymous_forward': true,
      },
    );
    return Message.fromJson(r.data!);
  });

  @override
  Future<Message> edit(String messageId, String text, {LinkPreview? preview}) => _call(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/messages/${_seg(messageId)}',
      // Без type: сервер сохранит прежний (у фото правится подпись).
      // Превью передаём, только пока его ссылка есть в тексте, иначе оно пропадает.
      data: {
        'content': await _gated({'text': text, if (preview != null) 'preview': preview.toJson()}),
      },
    );
    return Message.fromJson(r.data!);
  });

  @override
  Future<void> deleteMessage(String messageId, {required bool forAll}) =>
      _call(() => _dio.delete<void>('/messages/${_seg(messageId)}', queryParameters: {if (forAll) 'for': 'all'}));

  @override
  Future<Message> react(String messageId, String emoji, {required bool on}) => _call(() async {
    final path = '/messages/${_seg(messageId)}/reactions/${_seg(emoji)}';
    final r = on ? await _dio.put<Map<String, dynamic>>(path) : await _dio.delete<Map<String, dynamic>>(path);
    return Message.fromJson(r.data!);
  });

  @override
  Future<void> markVoiceListened(String messageId) =>
      _call(() => _dio.post<void>('/messages/${_seg(messageId)}/listened'));

  /// Подписка этого устройства на Web Push / UnifiedPush.
  Future<void> setWebPush(String deviceId, {required String endpoint, required String p256dh, required String auth}) =>
      _call(
        () => _dio.put<void>(
          '/devices/${_seg(deviceId)}/push',
          data: {
            'type': 'webpush',
            'endpoint': endpoint,
            'keys': {'p256dh': p256dh, 'auth': auth},
          },
        ),
      );

  /// Пуши через шлюз FCM: сервер шлёт в шлюз сигнал, зашифрованный [pushKey].
  Future<void> setGateway(
    String deviceId, {
    required String gateway,
    required String token,
    required String appId,
    required String pushKey,
  }) => _call(
    () => _dio.put<void>(
      '/devices/${_seg(deviceId)}/push',
      data: {'type': 'gateway', 'gateway': gateway, 'token': token, 'app_id': appId, 'push_key': pushKey},
    ),
  );

  Future<void> deletePush(String deviceId) =>
      _call(() => _dio.delete<void>('/devices/${_seg(deviceId)}/push'), versioned: false);

  /// Публичный VAPID-ключ сервера для подписки на пуши (пусто — пуши выключены).
  Future<String> vapidKey() => _call(() async {
    final base = Uri.parse(_dio.options.baseUrl);
    final r = await _dio.getUri<Map<String, dynamic>>(base.replace(path: '/.well-known/burrow'));
    return (r.data?['push'] as Map<String, dynamic>?)?['vapid_public_key'] as String? ?? '';
  }, versioned: false);

  /// Загрузить файл. Тело — сам файл, тип — в Content-Type, имя — в ?name=.
  /// Ошибки лимитов приходят кодами file_too_large, quota_exceeded, server_storage_full.
  /// Лимиты загрузки для меня: размер файла, квота и сколько уже занято (байты; 0 — без лимита).
  /// Лимиты загрузки; voiceSeconds — самое длинное голосовое (0 — старый сервер).
  Future<({int maxFile, int quota, int used, int voiceSeconds})> mediaLimits() => _call(() async {
    final j = (await _dio.get<Map<String, dynamic>>('/media/limits')).data!;
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return (
      maxFile: n('max_file_bytes'),
      quota: n('quota_bytes'),
      used: n('used_bytes'),
      voiceSeconds: n('max_voice_seconds'),
    );
  });

  Future<Attachment> upload(
    File file, {
    required String name,
    required String mime,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancel,
  }) => _call(() async {
    final size = await file.length();
    final r = await _dio.post<Map<String, dynamic>>(
      '/media',
      data: file.openRead(),
      queryParameters: {'name': name},
      cancelToken: cancel,
      onSendProgress: onProgress,
      options: Options(
        contentType: mime,
        headers: {Headers.contentLengthHeader: size},
        // Большой файл по медленной сети грузится долго.
        sendTimeout: const Duration(hours: 2),
        receiveTimeout: const Duration(minutes: 2),
      ),
    );
    return Attachment.fromJson(r.data!);
  });

  /// Скачать файл в [path] (сначала во временный файл рядом, чтобы недокачанный
  /// не выглядел целым).
  Future<void> download(
    String mediaId,
    String path, {
    void Function(int got, int total)? onProgress,
    CancelToken? cancel,
  }) => _call(() async {
    final tmp = '$path.part';
    await _dio.download(
      '/media/${_seg(mediaId)}',
      tmp,
      onReceiveProgress: onProgress,
      cancelToken: cancel,
      options: Options(receiveTimeout: const Duration(hours: 2)),
    );
    // На Windows rename не заменяет существующий файл.
    final dst = File(path);
    if (await dst.exists()) await dst.delete();
    await File(tmp).rename(path);
  });

  /// Скачать серверную миниатюру видео/фото в [path] (признак media_thumb).
  Future<bool> downloadThumb(String mediaId, String path, {CancelToken? cancel}) => _call(() async {
    if (!await supports(ServerFeatures.mediaThumb)) return false;
    final tmp = '$path.part';
    try {
      await _dio.download(
        '/media/${_seg(mediaId)}/thumb',
        tmp,
        cancelToken: cancel,
        options: Options(receiveTimeout: const Duration(minutes: 1)),
      );
      final dst = File(path);
      if (await dst.exists()) await dst.delete();
      await File(tmp).rename(path);
      return true;
    } catch (_) {
      final part = File(tmp);
      if (await part.exists()) await part.delete();
      rethrow;
    }
  });

  @override
  Future<void> markRead(String chatId, int upTo) =>
      _call(() => _dio.post<void>('/chats/${_seg(chatId)}/read', data: {'up_to': upTo}));

  // ───────────── возможности сервера, ссылки на чаты и профили ─────────────

  /// Возможности сервера из /.well-known/burrow (см. [ServerFeatures]). Не узнали — пусто.
  Future<ServerFeatures> features() => ServerFeatures.of(origin, dio: _dio);

  /// Сервер умеет [feature] ([ServerFeatures.linkPreview], [ServerFeatures.profileLinks], …).
  @override
  Future<bool> supports(String feature) async => (await features()).has(feature);

  /// Новые поля контента уходят, только если сервер их понимает: старый ответил бы 400.
  Future<Map<String, dynamic>> _gated(Map<String, dynamic> content) async {
    Map<String, dynamic>? copy;
    Map<String, dynamic> ensure() => copy ??= {...content};

    final p = content['preview'];
    if (p != null) {
      final url = p is Map ? p['url'] : null;
      final whole = url is String && containsWholeLink(content['text'] as String? ?? '', url);
      if (!whole || !await supports(ServerFeatures.linkPreview)) ensure().remove('preview');
    }
    if (content.containsKey('thumbnail') && !await supports(ServerFeatures.videoNotes)) {
      ensure().remove('thumbnail');
    }
    if (content.containsKey('media_meta') && !await supports(ServerFeatures.mediaMeta)) {
      ensure().remove('media_meta');
    }
    return copy ?? content;
  }

  /// Публичная группа или канал по имени (/c/{name}).
  Future<LinkChatPreview> publicChat(String name) => _call(
    () async => LinkChatPreview.fromJson((await _dio.get<Map<String, dynamic>>('/public/chats/${_seg(name)}')).data!),
  );

  Future<List<User>> searchUsers(String query) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/public/users', queryParameters: {'q': query});
    return [for (final u in r.data!['users'] as List) User.fromJson(u as Map<String, dynamic>)];
  });

  /// Пустой запрос — обзор каналов на серверах с public_search.
  Future<List<LinkChatPreview>> searchPublicChats(String query) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/public/chats',
      queryParameters: query.isEmpty ? {'discover': '1'} : {'q': query},
    );
    return [
      for (final e in (r.data!['chats'] as List? ?? const [])) LinkChatPreview.fromJson(e as Map<String, dynamic>),
    ];
  });

  Future<JoinOutcome> joinPublic(String name) => _call(
    () async => JoinOutcome.fromJson((await _dio.post<Map<String, dynamic>>('/public/chats/${_seg(name)}/join')).data!),
  );

  /// Чат по пригласительной ссылке (/join/{code}); недействительная — 404 link_invalid.
  Future<LinkChatPreview> linkInfo(String code) =>
      _call(() async => LinkChatPreview.fromJson((await _dio.get<Map<String, dynamic>>('/links/${_seg(code)}')).data!));

  Future<JoinOutcome> joinLink(String code) => _call(
    () async => JoinOutcome.fromJson((await _dio.post<Map<String, dynamic>>('/links/${_seg(code)}/join')).data!),
  );

  /// Отозвать свою заявку на вступление.
  Future<void> cancelMyJoinRequest(String chatId) =>
      _call(() => _dio.delete<void>('/chats/${_seg(chatId)}/requests/me'));

  /// Соцсети в профиле: весь список целиком ([] — очистить). Сервер без profile_links
  /// ответил бы 400 на незнакомое поле — такому не отправляем.
  Future<User> setProfileLinks(List<ProfileLink> links) => _call(() async {
    if (!await supports(ServerFeatures.profileLinks)) {
      throw ApiException(0, 'unsupported', 'Сервер пока не умеет соцсети в профиле');
    }
    final r = await _dio.patch<Map<String, dynamic>>(
      '/me',
      data: {
        'links': [for (final l in links) l.toJson()],
      },
    );
    return User.fromJson(r.data!);
  });

  /// Предпроверка существования аккаунтов/сайтов в ссылках профиля (признак profile_links_verify).
  Future<List<LinkVerifyResult>> verifyProfileLinks(List<ProfileLink> links) => _call(() async {
    if (links.isEmpty) return const [];
    if (!await supports(ServerFeatures.profileLinksVerify)) {
      return [
        for (final l in links) LinkVerifyResult(kind: l.kind, value: l.value, status: 'unverifiable', reason: ''),
      ];
    }
    final r = await _dio.post<Map<String, dynamic>>(
      '/me/links/verify',
      data: {
        'links': [for (final l in links) l.toJson()],
      },
    );
    return [
      for (final item in (r.data!['results'] as List? ?? const []))
        if (item is Map<String, dynamic>) LinkVerifyResult.fromJson(item),
    ];
  });

  @override
  Future<SyncPage> sync(int since) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/sync', queryParameters: {'since': since});
    return SyncPage.fromJson(r.data!);
  });

  // ───────────── Двухфакторная защита, ссылки в чаты, заявки ─────────────

  /// Второй шаг входа: билет из /auth/login и код (TOTP или код восстановления).
  Future<LoginResult> loginTwoFactor(String ticket, String code) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>('/auth/login/2fa', data: {'ticket': ticket, 'code': code});
    return LoginResult.parse(r.data!);
  });

  /// Новый секрет для приложения-аутентификатора; защита включится после [enableTwoFactor].
  Future<TwoFactorSetup> setupTwoFactor() =>
      _call(() async => TwoFactorSetup.fromJson((await _dio.post<Map<String, dynamic>>('/me/2fa/setup')).data!));

  /// Включить 2FA кодом из приложения (и паролем). [logoutOthers] — заодно отключить
  /// остальные устройства. Ответ — 10 одноразовых кодов восстановления.
  Future<List<String>> enableTwoFactor(String code, {required String password, bool logoutOthers = true}) =>
      _call(() async {
        Future<List<String>> post(Map<String, Object> data) async {
          final r = await _dio.post<Map<String, dynamic>>('/me/2fa/enable', data: data);
          return [for (final c in r.data!['recovery_codes'] as List) c as String];
        }

        try {
          return await post({'code': code, 'password': password, 'logout_others': logoutOthers});
        } on DioException catch (e) {
          // Сервер до проверки пароля при включении не знает этих полей и отвечает bad_json.
          final err = e.response?.data is Map ? (e.response!.data as Map)['error'] : null;
          if (e.response?.statusCode != 400 || err is! Map || err['code'] != 'bad_json') rethrow;
          return post({'code': code});
        }
      });

  Future<void> disableTwoFactor({required String password, required String code}) =>
      _call(() => _dio.post<void>('/me/2fa/disable', data: {'password': password, 'code': code}));

  /// Тип чата: публичное имя (null — закрытый) и кто может вступить (invite | open | request).
  Future<Chat> setChatAccess(String chatId, {required String? publicName, required String joinMode}) => _call(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}',
      data: {'public_name': publicName, 'join_mode': joinMode},
    );
    return Chat.fromJson(r.data!);
  });

  /// Список из ответа: голый массив или объект с массивом (постраничные ответы).
  static List<Map<String, dynamic>> _items(Object? data, String key) {
    final list = data is List ? data : (data is Map ? (data[key] ?? data['items']) : null);
    return [for (final e in list is List ? list : const []) ?(e is Map<String, dynamic> ? e : null)];
  }

  /// Сколько просить за страницу в списках ссылок и заявок (больше сервер не отдаёт).
  static const _pageMax = 500;

  /// Все ссылки чата (новые сверху): страницы по курсору (created_at, code).
  Future<List<ChatLink>> chatLinks(String chatId) => _call(() async {
    final all = <ChatLink>[];
    for (var page = 0; page < 10; page++) {
      final last = all.isEmpty ? null : all.last;
      final r = await _dio.get<Object?>(
        '/chats/${_seg(chatId)}/links',
        queryParameters: {
          'limit': _pageMax,
          if (last != null) ...{'before': last.createdAt, 'before_code': last.code},
        },
      );
      final items = [for (final l in _items(r.data, 'links')) ChatLink.fromJson(l)];
      all.addAll(items);
      if (items.length < _pageMax) break;
    }
    return all;
  });

  /// [expiresIn] и [maxUses] не заданы — ссылка бессрочная и без лимита.
  Future<ChatLink> createChatLink(
    String chatId, {
    Duration? expiresIn,
    int? maxUses,
    bool approval = false,
    String title = '',
    String? grantRole,
    String? tag,
    String? tagColor,
    List<String>? privileges,
  }) => _call(() async {
    final canPriv = await supports(ServerFeatures.linkPrivileges);
    final r = await _dio.post<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/links',
      data: {
        'expires_in_sec': ?expiresIn?.inSeconds,
        'max_uses': ?maxUses,
        'approval': approval,
        if (title.isNotEmpty) 'title': title,
        if (canPriv && grantRole != null && grantRole.isNotEmpty) 'grant_role': grantRole,
        if (canPriv && tag != null && tag.isNotEmpty) 'tag': tag,
        if (canPriv && tagColor != null && tagColor.isNotEmpty) 'tag_color': tagColor,
        if (canPriv && privileges != null && privileges.isNotEmpty) 'privileges': privileges,
      },
    );
    return ChatLink.fromJson(r.data!);
  });

  /// Изменить активную пригласительную ссылку (признак link_privileges).
  Future<ChatLink> updateChatLink(
    String chatId,
    String code, {
    int? expiresInSec,
    int? maxUses,
    bool? approval,
    String? title,
    String? grantRole,
    String? tag,
    String? tagColor,
    List<String>? privileges,
  }) => _call(() async {
    if (!await supports(ServerFeatures.linkPrivileges)) {
      throw ApiException(0, 'unsupported', 'Сервер пока не поддерживает редактирование ссылок');
    }
    final r = await _dio.patch<Map<String, dynamic>>(
      '/chats/${_seg(chatId)}/links/${_seg(code)}',
      data: {
        'expires_in_sec': ?expiresInSec,
        'max_uses': ?maxUses,
        'approval': ?approval,
        'title': ?title,
        'grant_role': ?grantRole,
        'tag': ?tag,
        'tag_color': ?tagColor,
        'privileges': ?privileges,
      },
    );
    return ChatLink.fromJson(r.data!);
  });

  Future<void> revokeChatLink(String chatId, String code) =>
      _call(() => _dio.delete<void>('/chats/${_seg(chatId)}/links/${_seg(code)}'));

  /// Все ждущие заявки (старые сверху): страницы по курсору (created_at, user.id).
  Future<List<JoinRequest>> joinRequests(String chatId) => _call(() async {
    final all = <JoinRequest>[];
    for (var page = 0; page < 10; page++) {
      final last = all.isEmpty ? null : all.last;
      final r = await _dio.get<Object?>(
        '/chats/${_seg(chatId)}/requests',
        queryParameters: {
          'limit': _pageMax,
          if (last != null) ...{'after': last.createdAt, 'after_user': last.user.id},
        },
      );
      final items = [for (final j in _items(r.data, 'requests')) JoinRequest.fromJson(j)];
      all.addAll(items);
      if (items.length < _pageMax) break;
    }
    return all;
  });

  /// Одобрить или отклонить заявку человека [userId].
  Future<void> decideJoinRequest(String chatId, String userId, {required bool approve}) => _call(
    () => _dio.post<void>('/chats/${_seg(chatId)}/requests/${_seg(userId)}/${approve ? 'approve' : 'decline'}'),
  );

  /// Исключить участника и запретить ему возвращаться по ссылкам и заявкам.
  Future<void> banMember(String chatId, String userId) =>
      _call(() => _dio.delete<void>('/chats/${_seg(chatId)}/members/${_seg(userId)}', queryParameters: {'ban': 1}));

  /// Заблокированные в чате (видят админы), новые сверху. Следующая страница — после
  /// последнего из предыдущей ([after]): курсор (created_at, user.id).
  Future<List<ChatBan>> chatBans(String chatId, {int limit = 50, ChatBan? after}) => _call(() async {
    final r = await _dio.get<Object?>(
      '/chats/${_seg(chatId)}/bans',
      queryParameters: {
        'limit': limit,
        if (after != null) ...{'before': after.createdAt, 'before_user': after.user.id},
      },
    );
    return [
      for (final b in _items(r.data, 'bans'))
        if (b['user'] is Map<String, dynamic>) ChatBan.fromJson(b),
    ];
  });

  Future<void> unbanMember(String chatId, String userId) =>
      _call(() => _dio.delete<void>('/chats/${_seg(chatId)}/bans/${_seg(userId)}'));

  /// Список прочитавших сообщение (только для автора в direct/group; признак message_reads).
  Future<MessageReads> messageReads(String messageId, {int limit = 100}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/messages/${_seg(messageId)}/reads',
      queryParameters: {'limit': limit},
    );
    return MessageReads.fromJson(r.data!);
  });

  /// Отправить жалобу на сообщение, группу/канал или пользователя (признак reports).
  Future<ReportCreateResult> createReport({
    required String targetType,
    required String targetId,
    required String reason,
    String details = '',
    String? linkCode,
  }) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/reports',
      data: {
        'target_type': targetType,
        'target_id': targetId,
        'reason': reason,
        'details': details,
        if (linkCode != null && linkCode.isNotEmpty) 'link_code': linkCode,
      },
    );
    return ReportCreateResult.fromJson(r.data!);
  });

  /// Список жалоб для панели администратора сервера.
  Future<ReportsPage> adminReports({
    String status = 'open',
    String targetType = 'all',
    int before = 0,
    int limit = 50,
  }) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '$_admin/reports',
      queryParameters: {'status': status, 'target_type': targetType, if (before > 0) 'before': before, 'limit': limit},
    );
    return ReportsPage.fromJson(r.data!);
  });

  Future<ReportDetail> adminReport(String id) => _call(
    () async => ReportDetail.fromJson((await _dio.get<Map<String, dynamic>>('$_admin/reports/${_seg(id)}')).data!),
  );

  Future<List<ModerationWarning>> warnings({String? userId}) => _call(() async {
    final response = await _dio.get<List<dynamic>>(
      userId == null ? '/me/warnings' : '$_admin/users/${_seg(userId)}/warnings',
    );
    return response.data!.cast<Map<String, dynamic>>().map(ModerationWarning.fromJson).toList();
  });
  Future<void> ackWarning(String id) => _call(() => _dio.post<void>('/me/warnings/${_seg(id)}/ack'));
  Future<void> warnUser(String userId, String comment) =>
      _call(() => _dio.post<void>('$_admin/users/${_seg(userId)}/warnings', data: {'comment': comment}));

  Future<ReportSummary> adminResolveReport(
    String id, {
    required String action,
    String note = '',
    String? comment,
    String? messageId,
    bool closeRelated = true,
  }) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '$_admin/reports/${_seg(id)}/resolve',
      data: {
        'action': action,
        'note': note,
        'comment': ?comment,
        if (messageId != null && messageId.isNotEmpty) 'message_id': messageId,
        'close_related': closeRelated,
      },
    );
    return ReportSummary.fromJson(r.data!);
  });

  Future<void> adminDeleteReportMessage(String reportId, String messageId) =>
      _call(() => _dio.delete<void>('$_admin/reports/${_seg(reportId)}/messages/${_seg(messageId)}'));
}

extension on ServerInfo {
  /// Сервер не пустит эту версию — говорим об этом до ввода пароля.
  ServerInfo _checkClient(AppVersion? mine) {
    if (!olderThan(minClientVersion, mine: mine)) return this;
    throw ClientOutdatedException(
      'Сервер $server работает с Burrow $minClientVersion и новее, у вас ${mine ?? appVersion}. Обновите приложение.',
      minVersion: minClientVersion!,
      directUpdates: directUpdates,
      downloadUrl: downloadUrl != null && safeDownloadUrl(downloadUrl!) ? downloadUrl! : defaultDownloadUrl,
    );
  }
}

/// Сервер не пустит эту версию приложения (узнали ещё до входа).
class ClientOutdatedException extends ApiException {
  ClientOutdatedException(String message, {required this.downloadUrl, this.minVersion = '', this.directUpdates = true})
    : super(426, 'client_outdated', message);

  final String downloadUrl;
  final String minVersion;
  final bool directUpdates;
}
