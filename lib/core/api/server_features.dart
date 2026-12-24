/// Возможности сервера: список `features` из `GET /.well-known/burrow`.
///
/// Сервер строго отвергает незнакомые поля JSON (`400 bad_json`), поэтому новое поле
/// клиент шлёт и новый раздел показывает, только если сервер назвал возможность.
/// Не узнали (нет сети, старый сервер) — возможностей нет; неудача не запоминается,
/// следующий вызов спросит сервер снова.
library;

import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

class ServerFeatures {
  const ServerFeatures([
    this.names = const {},
    this.minClientVersion,
    this.latestClientVersion,
    this.downloadUrl,
    this.directUpdates = true,
  ]);

  /// Ответ `/.well-known/burrow` (JSON-объект или его текст). Чужое — пустой список.
  factory ServerFeatures.fromWellKnown(Object? json) {
    var j = json;
    if (j is String) {
      try {
        j = jsonDecode(j);
      } on FormatException {
        return none;
      }
    }
    final list = j is Map ? j['features'] : null;
    final client = j is Map && j['client'] is Map ? j['client'] as Map : const {};
    String? str(String k) => client[k] is String && (client[k] as String).isNotEmpty ? client[k] as String : null;
    return ServerFeatures(
      {if (list is List) ...list.whereType<String>()},
      str('min_version'),
      str('latest_version'),
      str('download_url'),
      client['direct_updates'] != false,
    );
  }

  /// Поле `content.preview` у сообщений.
  static const linkPreview = 'link_preview';

  /// Публичные имена групп и каналов, пригласительные ссылки, заявки.
  static const chatLinks = 'chat_links';

  /// Двухфакторная защита и вход в два шага.
  static const qrLogin = "qr_login";
  static const twoFactor = 'two_factor';

  /// Поле `links` (соцсети) в профиле.
  static const profileLinks = 'profile_links';

  /// Соединение «в фоне» (`away`).
  static const presenceAway = 'presence_away';

  /// Открытый сейчас чат в presence (для подавления лишних пушей).
  static const presenceChat = 'presence_chat';

  /// Статус прослушивания голосовых сообщений.
  static const voiceListened = 'voice_listened';

  static const groupActivity = 'group_activity';
  static const warnings = 'moderation_warnings';
  static const voiceMix = 'voice_mix';
  static const voiceRooms = 'voice_rooms';

  /// Баны в группах и каналах: `?ban=1` при исключении, `/chats/{id}/bans`.
  static const chatBans = 'chat_bans';

  /// Поиск публичных групп и каналов: `GET /public/chats?q=`.
  static const chatSearch = 'chat_search';

  static const messageSearch = 'message_search';

  /// Подсказки людей и обзор публичных каналов без запроса.
  static const personalPrivacy = 'personal_privacy';
  static const publicSearch = 'public_search';

  /// Удаление группы или канала целиком (создатель, админ сервера) и модерация сообщений админом сервера.
  static const chatHistory = 'chat_history';
  static const chatDelete = 'chat_delete';

  /// Пересылка сообщений с атрибуцией (`forwarded_from`, `hide_forward_sender`, `forward_info`).
  static const messageForward = 'message_forward';

  /// Пересылка с плашкой «Переслано» без имени исходного автора (`anonymous_forward`).
  static const messageForwardAnonymous = 'message_forward_anonymous';

  /// Видеосообщения-кружки (`content.type == "video_note"`, `thumbnail`, `POST /messages/{id}/listened`).
  static const videoNotes = 'video_notes';

  /// Размеры, длительность и обложка вложения от отправителя (`content.media_meta`).
  static const mediaMeta = 'media_meta';

  /// Серверная генерация миниатюр видео и изображений (`GET /media/{id}/thumb`).
  static const mediaThumb = 'media_thumb';

  /// Привилегии и теги по пригласительным ссылкам и вручную (`PUT /chats/{id}/members/{user}/tag`, `PATCH /chats/{id}/links/{code}`).
  static const linkPrivileges = 'link_privileges';

  /// Проверка существования соцсетей и сайтов профиля (`POST /me/links/verify`).
  static const profileLinksVerify = 'profile_links_verify';

  /// Список прочитавших сообщение (`GET /messages/{id}/reads`).
  static const messageReads = 'message_reads';

  /// Система жалоб и модерация (`POST /reports`, `/admin/v1/reports`).
  static const reports = 'reports';

  /// Ничего нового сервер не умеет (или мы этого пока не знаем).
  static const none = ServerFeatures();

  final Set<String> names;

  /// Раздел `client` из того же ответа: порог версии, свежая версия, где скачать.
  final String? minClientVersion;
  final String? latestClientVersion;
  final String? downloadUrl;
  final bool directUpdates;

  bool has(String feature) => names.contains(feature);

  @override
  String toString() => 'ServerFeatures($names)';

  // ───────────── кеш по серверу ─────────────

  /// Сколько верим узнанному списку: он меняется только с обновлением сервера.
  static const ttl = Duration(minutes: 30);

  static final _cache = <String, ({DateTime at, Future<ServerFeatures> value})>{};
  static final _known = <String, ServerFeatures>{};

  static String _key(String origin) => origin.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');

  /// Возможности сервера с сайтом [origin] (`https://example.com`, `http://127.0.0.1:8080`).
  /// Один запрос на сервер за [ttl]; одновременные вызовы ждут один запрос. Никогда не бросает:
  /// не узнали — [none]. [dio] — клиент аккаунта (таймауты, прокси, подмена в тестах).
  static Future<ServerFeatures> of(String origin, {Dio? dio}) {
    final key = _key(origin);
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < ttl) return hit.value;
    late final Future<ServerFeatures> f;
    f = _fetch(key, dio)
        .then((v) {
          _known[key] = v;
          return v;
        })
        .catchError((Object _) {
          if (identical(_cache[key]?.value, f)) _cache.remove(key);
          return _known[key] ?? none; // прежний список лучше, чем ничего
        });
    _cache[key] = (at: DateTime.now(), value: f);
    return f;
  }

  /// Уже узнанный список без запроса; null — ещё не спрашивали или не получилось.
  static ServerFeatures? known(String origin) => _known[_key(origin)];

  /// Забыть список сервера (или всех): следующий [of] спросит заново.
  static void forget([String? origin]) {
    if (origin == null) {
      _cache.clear();
      _known.clear();
    } else {
      _cache.remove(_key(origin));
      _known.remove(_key(origin));
    }
  }

  /// Подставить список для тестов; null — убрать.
  static void debugSet(String origin, ServerFeatures? features) {
    final key = _key(origin);
    if (features == null) {
      forget(key);
    } else {
      _known[key] = features;
      _cache[key] = (at: DateTime.now(), value: Future.value(features));
    }
  }

  static Future<ServerFeatures> _fetch(String origin, Dio? dio) async {
    final d =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: false,
          ),
        );
    final r = await d.getUri<Object?>(Uri.parse('$origin/.well-known/burrow'));
    final data = r.data;
    if (data is! Map && data is! String) throw const FormatException('not burrow');
    return ServerFeatures.fromWellKnown(data);
  }
}
