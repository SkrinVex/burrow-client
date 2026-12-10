import 'package:dio/dio.dart';

import 'models.dart';

/// То, что нужно SyncEngine от сервера. Отдельный интерфейс — чтобы в тестах
/// подменить сервер и проверить правила против дублей без сети.
abstract interface class BurrowApi {
  Future<SyncPage> sync(int since);
  Future<List<Chat>> chats();
  Future<List<Message>> history(String chatId, {int? before, int limit});
  Future<Message> send(String chatId, String clientMsgId, Content content);
  Future<void> markRead(String chatId, int upTo);
}

class ApiClient implements BurrowApi {
  ApiClient({required String apiBase, String? token, Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: apiBase,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
              headers: {if (token != null) 'Authorization': 'Bearer $token'},
            ),
          );

  final Dio _dio;

  /// Находит API по домену: `GET https://{domain}/.well-known/burrow`.
  /// Пользователь вводит только домен. Для локальной разработки — http://host:port.
  static Future<ServerInfo> discover(String input, {Dio? dio}) async {
    var s = input.trim();
    if (s.isEmpty) throw ApiException(0, 'empty_domain', 'Введите адрес сервера');
    if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'https://$s';
    final uri = Uri.parse(s);
    final d = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)));
    try {
      final r = await d.getUri<Map<String, dynamic>>(uri.replace(path: '/.well-known/burrow'));
      final info = ServerInfo.fromJson(r.data!);
      // Локальный сервер без TLS сообщает https-адрес по умолчанию — подстраиваемся.
      if (uri.scheme == 'http') {
        final api = Uri.parse(info.api);
        return ServerInfo(
          server: info.server,
          api: api.replace(scheme: 'http', host: uri.host, port: uri.port).toString(),
          version: info.version,
          registration: info.registration,
          maxFileMb: info.maxFileMb,
        );
      }
      return info;
    } on DioException catch (e) {
      throw _wrap(e, fallback: 'Не удалось найти сервер Burrow по этому адресу');
    }
  }

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  static ApiException _wrap(DioException e, {String? fallback}) {
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      return ApiException(
        e.response!.statusCode ?? 0,
        err['code'] as String? ?? 'error',
        err['message'] as String? ?? '',
      );
    }
    return ApiException(e.response?.statusCode ?? 0, 'network', fallback ?? 'Нет связи с сервером');
  }

  Future<LoginResult> login(String username, String password, {String device = 'Burrow', String platform = ''}) =>
      _call(() async {
        final r = await _dio.post<Map<String, dynamic>>(
          '/auth/login',
          data: {'username': username, 'password': password, 'device_name': device, 'platform': platform},
        );
        return LoginResult.fromJson(r.data!);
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
    return LoginResult.fromJson(r.data!);
  });

  Future<void> logout() => _call(() => _dio.post<void>('/auth/logout'));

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

  Future<Chat> createGroup(String title, List<String> members, {bool channel = false}) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/chats',
      data: {'type': channel ? 'channel' : 'group', 'title': title, 'members': members},
    );
    return Chat.fromJson(r.data!);
  });

  /// Подсказки после «@имя:»: серверы, с которыми есть федерация; сначала те, что уже звучали в чате.
  Future<List<String>> servers(String chatId, {String query = ''}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/chats/$chatId/servers', queryParameters: {'q': query});
    return [for (final s in r.data!['servers'] as List) (s as Map<String, dynamic>)['domain'] as String];
  });

  /// Подсказки при вводе «@»: участники чата, сначала совпадения по username.
  Future<List<User>> members(String chatId, {String query = '', int limit = 20}) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/chats/$chatId/members',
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
      '/chats/$chatId/messages',
      queryParameters: {'limit': limit, 'before': ?before},
    );
    return [for (final m in r.data!['messages'] as List) Message.fromJson(m as Map<String, dynamic>)];
  });

  @override
  Future<Message> send(String chatId, String clientMsgId, Content content) => _call(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/chats/$chatId/messages',
      data: {'client_msg_id': clientMsgId, 'content': content.toJson()},
    );
    return Message.fromJson(r.data!);
  });

  @override
  Future<void> markRead(String chatId, int upTo) =>
      _call(() => _dio.post<void>('/chats/$chatId/read', data: {'up_to': upTo}));

  @override
  Future<SyncPage> sync(int since) => _call(() async {
    final r = await _dio.get<Map<String, dynamic>>('/sync', queryParameters: {'since': since});
    return SyncPage.fromJson(r.data!);
  });
}
