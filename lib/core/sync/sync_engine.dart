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
import 'dart:io' show File, FileSystemException;
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/api_client.dart';
import '../app_version.dart';
import '../api/models.dart';
import '../api/server_features.dart';
import '../db/database.dart';
import '../media/media_cache.dart';

/// DISCONNECTED → CONNECTING → SYNCING → LIVE (машина состояний из docs/10).
enum ConnState { disconnected, connecting, syncing, live }

/// Код закрытия WebSocket: сеанс этого устройства завершён — нужен вход заново.
const closeSessionRevoked = 4001;

/// «В сети» собеседника: из событий presence (в базу не пишется).
class PresenceInfo {
  const PresenceInfo({required this.online, required this.at});
  final bool online;
  final int at; // мс
}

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

/// Во время /sync удерживаем только последнее сообщение каждого чата,
/// даже если пропущенные события растянулись на много страниц.
typedef MissedChat = ({Message latest, int count, int mentionSeq});

class SyncEngine {
  SyncEngine({
    required this.db,
    required this.api,
    required this.account,
    MediaCache? recordingCache,
    WsConnect? connect,
    Random? random,
    this.onSessionRevoked,
    this.onPersonalUpdated,
  }) : _recordingCache = recordingCache ?? (api is ApiClient ? MediaCache(api, account.id) : null),
       _connect = connect ?? _defaultConnect,
       _random = random ?? Random();

  final MediaCache? _recordingCache;
  final AppDatabase db;
  final BurrowApi api;
  final AccountInfo account;
  final WsConnect _connect;
  final Random _random;
  final void Function()? onSessionRevoked, onPersonalUpdated;

  final _lock = Lock();
  // Не даём ответу истории, запрошенной до очистки, вернуть старые сообщения.
  final _historyVersion = <String, int>{};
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

  final _missed = StreamController<List<MissedChat>>.broadcast();
  Stream<List<MissedChat>> get missed => _missed.stream;

  /// Чаты, в которых все сообщения отмечены прочитанными (для снятия уведомлений).
  Stream<String> get readChats => _readChats.stream;
  final _readChats = StreamController<String>.broadcast();
  Stream<SyncEvent> get ephemeral => _ephemeral.stream;

  bool _running = false;
  // Поколение цикла: stop() и быстрый start() не должны запустить второй цикл,
  // пока первый ещё ждёт сеть.
  int _gen = 0;
  WebSocketChannel? _ws;
  List<Message>? _txIncoming;
  Set<String>? _txReadChats;

  /// Кто в сети: user_id → статус. Обновляется событиями presence.
  final presence = <String, PresenceInfo>{};
  final _presenceChanges = StreamController<String>.broadcast();
  Stream<String> get presenceChanges => _presenceChanges.stream;

  /// Состав чата изменился (кто-то пришёл, ушёл, сменил роль).
  final _memberChanges = StreamController<String>.broadcast();
  Stream<String> get memberChanges => _memberChanges.stream;

  // ── Заявки на вступление ──
  // Ждущие решения заявки по чатам (chat_id → user_id), только в памяти: значок в
  // информации о группе. Пустого чата нет в карте — значит, не знаем, а не «ноль».
  final _requests = <String, Set<String>>{};
  final _requestChanges = StreamController<String>.broadcast();
  final _joinEvents = StreamController<JoinEvent>.broadcast();

  /// Число заявок изменилось (id чата).
  Stream<String> get requestChanges => _requestChanges.stream;

  /// Новая заявка (мне как админу) или отказ (мне как заявителю) — для уведомлений.
  Stream<JoinEvent> get joinEvents => _joinEvents.stream;

  /// Сколько заявок ждёт в чате; null — ещё не знаем (список не загружали, событий не было).
  int? pendingRequests(String chatId) => _requests[chatId]?.length;

  /// Список заявок загрузили с сервера — он и есть правда.
  /// Сообщает об изменении, только если состав заявок другой: экран заявок перечитывает
  /// список по этому сигналу, и пустой сигнал гонял бы его по кругу.
  void setPendingRequests(String chatId, Iterable<String> userIds) {
    final next = userIds.toSet();
    final old = _requests[chatId];
    _requests[chatId] = next;
    if (old != null && old.length == next.length && old.containsAll(next)) return;
    if (!_requestChanges.isClosed) _requestChanges.add(chatId);
  }

  // ── Безопасность аккаунта ──
  final _securityEvents = StreamController<SecurityEvent>.broadcast();

  /// Кто-то ввёл пароль, но не прошёл проверку кодом; администратор выключил 2FA.
  Stream<SecurityEvent> get securityEvents => _securityEvents.stream;

  // ── Жалобы (только для администраторов сервера) ──
  final _reportEvents = StreamController<ReportEvent>.broadcast();
  final _reportCounts = StreamController<int>.broadcast();
  int? _openReportsCount;

  /// Новые жалобы и смена статусов для счётчика и пуш-уведомлений.
  Stream<ReportEvent> get reportEvents => _reportEvents.stream;

  /// Прямые обновления счётчика открытых жалоб (например, из админ-списка).
  Stream<int> get reportCountChanges => _reportCounts.stream;

  /// Последнее известное число открытых жалоб; null — ещё не запрашивали.
  int? get openReportsCount => _openReportsCount;

  void setOpenReportsCount(int count) {
    if (_openReportsCount == count) return;
    _openReportsCount = count;
    if (!_reportCounts.isClosed) {
      _reportCounts.add(count);
    }
  }

  /// Журнал читается с нуля (первый вход на устройстве): старые заявки, жалобы и тревоги
  /// уже неактуальны — не уведомляем о них.
  bool _replaying = false;

  void _reportEvent(SyncEvent e) {
    final id = e.data['id'];
    if (id is! String) return;
    final rawCount = e.data['open_count'];
    final openCount = rawCount is num ? rawCount.toInt() : null;
    if (openCount != null) _openReportsCount = openCount;
    if (_reportEvents.isClosed) return;
    String str(String k, int max) {
      final v = e.data[k] is String ? cleanName(e.data[k] as String) : '';
      return v.length > max ? '${v.substring(0, max)}…' : v;
    }

    _reportEvents.add(
      ReportEvent(
        kind: e.type == 'admin.report_new' ? ReportEventKind.added : ReportEventKind.updated,
        reportId: id,
        openCount: openCount ?? (_openReportsCount ?? 0),
        live: !_replaying,
        targetType: str('target_type', 16),
        targetId: str('target_id', 64),
        reason: str('reason', 32),
        title: str('title', 128),
        reporterName: str('reporter_name', 64),
        status: str('status', 16),
      ),
    );
  }

  void _securityEvent(SyncEvent e) {
    final reason = e.data['reason'];
    if (reason is! String || _replaying || _securityEvents.isClosed) return;
    // Имя устройства задаёт тот, кто входил, — то есть, возможно, злоумышленник: чистим и обрезаем.
    String? str(String k, int max) {
      final v = e.data[k] is String ? cleanName(e.data[k] as String) : '';
      return v.isEmpty ? null : (v.length > max ? '${v.substring(0, max)}…' : v);
    }

    _securityEvents.add(
      SecurityEvent(
        reason: reason,
        at: (e.data['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        deviceName: str('device_name', 48),
        platform: str('platform', 16),
      ),
    );
  }

  void _joinEvent(SyncEvent e) {
    final chatId = e.data['chat_id'];
    if (chatId is! String) return;
    final userId = e.data['user_id'] is String ? e.data['user_id'] as String : null;
    switch (e.type) {
      case 'chat.join_request' when userId != null:
        // Уже известная заявка (повтор события) второй раз не уведомляет.
        if ((_requests[chatId] ??= {}).add(userId) && !_replaying) {
          final u = e.data['user'];
          final user = u is Map<String, dynamic> ? User.fromJson(u) : null;
          if (!_joinEvents.isClosed) _joinEvents.add(JoinEvent(JoinEventKind.request, chatId, user: user));
        }
      case 'chat.join_request_resolved' when userId != null:
        _requests[chatId]?.remove(userId);
      case 'chat.join_declined':
        if (!_joinEvents.isClosed && !_replaying) _joinEvents.add(JoinEvent(JoinEventKind.declined, chatId));
        return;
      default:
        return;
    }
    if (!_requestChanges.isClosed) _requestChanges.add(chatId);
  }

  // Прочтения, которые не удалось отправить: досылаются при подключении.
  final _pendingReads = <String, int>{};
  Timer? _outboxTimer;
  Completer<void>? _wakeUp;
  int _attempt = 0;
  DateTime _lastTyping = DateTime.fromMillisecondsSinceEpoch(0);

  String get _acc => account.id;

  // ───────────────────────── соединение ─────────────────────────

  void start() {
    if (_running) return;
    _running = true;
    _outdated = false;
    unawaited(_loop(++_gen));
  }

  bool _outdated = false;

  /// Остановлен, потому что сервер не пускает эту версию приложения (`426 client_outdated`).
  bool get outdated => _outdated;

  /// Снова попробовать после отказа по версии (порог на сервере могли снять).
  void retryOutdated() {
    if (_outdated) start();
  }

  Future<void> stop() async {
    _running = false;
    final stopping = ++_gen;
    _outboxTimer?.cancel();
    if (_wakeUp != null && !_wakeUp!.isCompleted) _wakeUp!.complete();
    await _ws?.sink.close();
    if (_gen == stopping) _setState(ConnState.disconnected);
  }

  /// Сеть вернулась или приложение открыли — подключаемся сразу, без паузы.
  /// [dropSocket] — сеть сменилась (Wi-Fi → мобильная): старый сокет может быть
  /// «полумёртвым», и без этого мы бы узнали об обрыве только по пингу.
  void reconnectNow({bool dropSocket = false}) {
    _attempt = 0;
    if (dropSocket && _current == ConnState.live) unawaited(_ws?.sink.close());
    if (_wakeUp != null && !_wakeUp!.isCompleted) _wakeUp!.complete();
  }

  void _setState(ConnState s) {
    _current = s;
    if (!_state.isClosed) _state.add(s);
  }

  // Старые события chat.prefs ещё не содержат позицию. После их воспроизведения
  // подгружаем позиции существующих закреплений один раз за сеанс.
  bool _pinsChecked = false;

  Future<void> _backfillPins() async {
    if (_pinsChecked) return;
    final missing =
        await (db.select(db.chats)
              ..where((c) => c.accountId.equals(_acc) & c.pinned & c.pinPosition.isNull())
              ..limit(1))
            .getSingleOrNull();
    if (missing != null) {
      final chats = await api.chats();
      await _runInTx(() async {
        for (final chat in chats) {
          if (!chat.pinned || chat.pinPosition == null) continue;
          await (db.update(db.chats)
                ..where((c) => c.accountId.equals(_acc) & c.id.equals(chat.id) & c.pinned & c.pinPosition.isNull()))
              .write(ChatsCompanion(pinPosition: Value(chat.pinPosition)));
        }
      });
    }
    _pinsChecked = true;
  }

  Future<void> _loop(int gen) async {
    while (_running && gen == _gen) {
      _setState(ConnState.connecting);
      int? closeCode;
      var unauthorized = false;
      var outdated = false;
      try {
        _setState(ConnState.syncing);
        await ensureAccount();
        // Первый вход на этом устройстве: список чатов целиком (в журнале нет,
        // например, «Избранного», созданного при регистрации), дальше — журнал с нуля.
        if (await _lastSeq() == 0) await _refreshChats();
        await catchUp();
        unawaited(
          _backfillPins().catchError((Object error) {
            debugPrint('Не удалось получить порядок закреплений: $error');
          }),
        );
        unawaited(pumpOutbox());
        unawaited(_flushReads());
        final since = await _lastSeq();
        if (gen != _gen) return;
        final uri = Uri.parse(account.apiBase.replaceFirst(RegExp('^http'), 'ws')).replace(
          path: '${Uri.parse(account.apiBase).path}/ws',
          queryParameters: {'since': '$since', if (_away) 'away': '1'},
        );
        final ws = _connect(uri, {'Authorization': 'Bearer ${account.token}', clientHeaderName: clientHeader});
        _ws = ws;
        await ws.ready;
        if (gen != _gen) {
          await ws.sink.close();
          return;
        }
        _setState(ConnState.live);
        _sendPresence();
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
      } on ApiException catch (e) {
        // 401 — сеанс отозвали, пока устройство было офлайн: сокет об этом уже не скажет.
        unauthorized = e.isUnauthorized;
        // Сервер не пускает эту версию приложения: стучаться бессмысленно до обновления
        // или до «Проверить снова» ([retryOutdated]).
        outdated = e.code == 'client_outdated';
      } catch (e) {
        // Сеть, таймаут, сервер перезапускается — просто переподключимся.
        unauthorized = '$e'.contains('status code: 401');
      }
      if (gen != _gen) return;
      _ws = null;
      _setState(ConnState.disconnected);
      _markAllOffline();
      if (closeCode == closeSessionRevoked || unauthorized) {
        _running = false;
        onSessionRevoked?.call();
        return;
      }
      if (outdated) {
        _running = false;
        _outdated = true;
        return;
      }
      if (!_running) return;
      await _sleep(backoff(_attempt++));
    }
  }

  // Без сокета мы не знаем, кто в сети: не показываем устаревшее «в сети».
  void _markAllOffline() {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in presence.entries.toList()) {
      if (e.value.online) {
        presence[e.key] = PresenceInfo(online: false, at: now);
        if (!_presenceChanges.isClosed) _presenceChanges.add(e.key);
      }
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

  bool _away = false;
  String? _activeChat;

  /// Какой чат сейчас открыт на экране (null — никакой).
  String? get activeChat => _away ? null : _activeChat;

  /// Аккаунт сейчас не открыт (на устройстве выбран другой): события идут,
  /// но собеседники не видят его «в сети». Переключается без переподключения.
  void setAway(bool away) {
    if (_away == away) return;
    _away = away;
    _sendPresence();
  }

  /// Какой чат сейчас открыт на экране в этом аккаунте (null — никакой).
  void setActiveChat(String? chatId) {
    final next = (chatId == null || chatId.isEmpty) ? null : chatId;
    if (_activeChat == next) return;
    _activeChat = next;
    _sendPresence();
  }

  void _sendPresence() {
    if (_current != ConnState.live) return;
    _ws?.sink.add(
      jsonEncode({
        'type': 'presence',
        'data': {'away': _away, 'active_chat': _away ? '' : (_activeChat ?? '')},
      }),
    );
  }

  /// «Печатает…»: не чаще раза в 3 секунды.
  /// «Печатает» ([kind] пусто), «записывает голосовое» (voice), «отправляет файл» (upload).
  void sendTyping(String chatId, {String? kind}) {
    final now = DateTime.now();
    if (_current != ConnState.live || now.difference(_lastTyping).inSeconds < 3) return;
    _lastTyping = now;
    _ws?.sink.add(
      jsonEncode({
        'type': 'typing',
        'data': {'chat_id': chatId, 'kind': ?kind},
      }),
    );
  }

  // ───────────────────────── журнал событий ─────────────────────────

  final _buffer = <int, SyncEvent>{};

  Future<int> _lastSeq() async =>
      (await (db.select(db.accounts)..where((a) => a.id.equals(_acc))).getSingleOrNull())?.lastSeq ?? 0;

  /// Догнать журнал через /sync (SYNCING). Сеть — вне замка, запись — под ним.
  Future<void> catchUp() async {
    final fromScratch = await _lastSeq() == 0;
    try {
      _replaying = fromScratch;
      final missed = <String, MissedChat>{};
      try {
        await _catchUp(missed);
      } finally {
        // При обрыве на следующей странице первые уже записаны и не придут повторно.
        if (missed.isNotEmpty && !_missed.isClosed) _missed.add(missed.values.toList());
      }
    } finally {
      if (fromScratch) _replaying = false;
    }
  }

  Future<void> _runInTx(Future<void> Function() body, {Map<String, MissedChat>? missed}) async {
    final incoming = <Message>[];
    final readChats = <String>{};
    await _lock.synchronized(() async {
      _txIncoming = incoming;
      _txReadChats = readChats;
      try {
        await db.transaction(body);
      } finally {
        _txIncoming = null;
        _txReadChats = null;
      }
      for (final cid in readChats) {
        if (!_readChats.isClosed) _readChats.add(cid);
      }
      if (incoming.isNotEmpty) {
        final chats = <String, ChatRow?>{};
        for (final m in incoming) {
          chats[m.chatId] ??= await _chat(m.chatId);
          final c = chats[m.chatId];
          if ((c == null || m.chatSeq > c.readUpTo) && !_incoming.isClosed) {
            if (missed == null) {
              _incoming.add(m);
            } else {
              final previous = missed[m.chatId];
              final mention = m.content.entities.any((e) => e.type == 'mention' && e.userId == account.userId);
              missed[m.chatId] = (
                latest: m,
                count: (previous?.count ?? 0) + 1,
                mentionSeq: mention ? m.chatSeq : previous?.mentionSeq ?? 0,
              );
            }
          }
        }
      }
    });
  }

  Future<void> _catchUp(Map<String, MissedChat> missed) async {
    while (true) {
      final page = await api.sync(await _lastSeq());
      if (page.reset) {
        await _reset(page.nextSince);
        return;
      }
      await _runInTx(() async {
        for (final e in page.events) {
          await _applyInTx(e);
        }
      }, missed: missed);
      if (!page.hasMore) break;
    }
    // Живые события, пришедшие во время догрузки, — применяем по порядку.
    await _runInTx(() async {
      final keys = _buffer.keys.toList()..sort();
      for (final k in keys) {
        await _applyInTx(_buffer.remove(k)!);
      }
    }, missed: missed);
  }

  /// Событие из WebSocket. Летучие — наружу, остальные — строго по seq.
  Future<void> handleLive(SyncEvent e) async {
    if (e.type == 'sync.reset') {
      await _reset(e.seq);
      return;
    }
    if (e.seq == 0) {
      if (e.type == 'presence' && e.data['user_id'] is String) {
        final id = e.data['user_id'] as String;
        presence[id] = PresenceInfo(
          online: e.data['online'] == true,
          at: (e.data['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        );
        if (!_presenceChanges.isClosed) _presenceChanges.add(id);
      }
      _ephemeral.add(e);
      return;
    }
    var gap = false;
    await _runInTx(() async {
      final last = await _lastSeq();
      if (e.seq <= last) return; // уже применено — пропускаем
      if (e.seq > last + 1) {
        _buffer[e.seq] = e; // дыра: что-то пропустили
        gap = true;
        return;
      }
      await _applyInTx(e);
    });
    if (gap) await catchUp();
  }

  /// Применение событий — для тестов и для /sync.
  Future<void> applyEvents(List<SyncEvent> events) => _runInTx(() async {
    for (final e in events) {
      await _applyInTx(e);
    }
  });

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
        await _upsertMessage(
          Message.fromJson(e.data),
          fromEvent: e.type == 'message.new',
          keepReactions: e.type == 'message.edited',
        );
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
      case 'message.listened':
        final mid = e.data['id'];
        if (mid is String) {
          await (db.update(db.messages)..where((m) => m.accountId.equals(_acc) & m.id.equals(mid))).write(
            const MessagesCompanion(voiceListened: Value(true)),
          );
        }
      case 'chat.new':
        await _upsertChat(Chat.fromJson(e.data));
      case 'chat.updated':
        // Общие поля чата (название, описание, аватарка, число участников).
        await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(e.data['id'] as String))).write(
          ChatsCompanion(
            title: e.data['title'] is String ? Value(cleanName(e.data['title'] as String)) : const Value.absent(),
            about: e.data['about'] is String
                ? Value(cleanName(e.data['about'] as String, multiline: true))
                : const Value.absent(),
            avatarMedia: e.data.containsKey('avatar_media')
                ? Value(e.data['avatar_media'] as String?)
                : const Value.absent(),
            memberCount: e.data['member_count'] is num
                ? Value((e.data['member_count'] as num).toInt())
                : const Value.absent(),
          ),
        );
      case 'chat.member_joined':
      case 'chat.member_left':
        final chatId = e.data['chat_id'] as String;
        if (e.type == 'chat.member_left' && e.data['user_id'] == account.userId) {
          // Меня исключили или я вышел (в том числе с другого устройства) — чата больше нет.
          await _dropChat(chatId);
        } else {
          if (e.type == 'chat.member_left' && e.data['user_id'] is String) {
            final uid = e.data['user_id'] as String;
            await (db.delete(
              db.chatMembers,
            )..where((m) => m.accountId.equals(_acc) & m.chatId.equals(chatId) & m.userId.equals(uid))).go();
          }
          if (e.type == 'chat.member_joined' && e.data['user'] is Map<String, dynamic>) {
            final u = User.fromJson(e.data['user'] as Map<String, dynamic>);
            await db.saveUsers(_acc, [u]);
            final role = e.data['role'] as String? ?? 'member';
            final tag = e.data['tag'] as String? ?? '';
            final tagColor = e.data['tag_color'] as String? ?? '';
            final privs = [
              for (final p in (e.data['privileges'] as List? ?? const []))
                if (p is String) p,
            ];
            await db.upsertMemberMeta(_acc, chatId, u.id, role: role, tag: tag, tagColor: tagColor, privileges: privs);
            if (u.id == account.userId) {
              await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
                ChatsCompanion(
                  role: Value(role),
                  myTag: Value(tag),
                  myTagColor: Value(tagColor),
                  myPrivilegesJson: Value(jsonEncode(privs)),
                ),
              );
            }
          }
          if (e.data['member_count'] is num) {
            await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
              ChatsCompanion(memberCount: Value((e.data['member_count'] as num).toInt())),
            );
          }
          // Экраны с составом перечитают его с сервера (новый участник — с профилем).
          if (!_memberChanges.isClosed) _memberChanges.add(chatId);
        }
      case 'chat.history_cleared':
        final id = e.data['chat_id'] as String;
        final through = (e.data['through'] as num).toInt();
        _historyVersion[id] = (_historyVersion[id] ?? 0) + 1;
        await (db.delete(db.messages)
              ..where((m) => m.accountId.equals(_acc) & m.chatId.equals(id) & m.chatSeq.isSmallerOrEqualValue(through)))
            .go();
        await (db.update(db.chats)
              ..where((c) => c.accountId.equals(_acc) & c.id.equals(id) & c.lastChatSeq.isSmallerOrEqualValue(through)))
            .write(
              ChatsCompanion(
                readUpTo: Value(through),
                lastChatSeq: Value(through),
                unread: const Value(0),
                unreadMentions: const Value(0),
              ),
            );
        await _refreshPreview(id);
      case 'chat.deleted':
        // Группу или канал удалили целиком (создатель или администратор сервера).
        if (e.data['chat_id'] is String) await _dropChat(e.data['chat_id'] as String);
      case 'chat.member_role':
        if (e.data['user_id'] is String && e.data['role'] is String) {
          await (db.update(db.chatMembers)..where(
                (m) =>
                    m.accountId.equals(_acc) &
                    m.chatId.equals(e.data['chat_id'] as String) &
                    m.userId.equals(e.data['user_id'] as String),
              ))
              .write(ChatMembersCompanion(role: Value(e.data['role'] as String), privilegesJson: const Value('[]')));
          if (!_memberChanges.isClosed) _memberChanges.add(e.data['chat_id'] as String);
        }
        if (e.data['user_id'] == account.userId) {
          await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(e.data['chat_id'] as String)))
              .write(ChatsCompanion(role: Value(e.data['role'] as String), myPrivilegesJson: const Value('[]')));
        }
      case 'chat.member_updated':
        final chatId = e.data['chat_id'] as String?;
        final uid = e.data['user_id'] as String?;
        if (chatId != null && uid != null) {
          final role = e.data['role'] as String?;
          final tag = e.data['tag'] as String? ?? '';
          final tagColor = e.data['tag_color'] as String? ?? '';
          final privs = [
            for (final p in (e.data['privileges'] as List? ?? const []))
              if (p is String) p,
          ];
          await db.upsertMemberMeta(_acc, chatId, uid, role: role, tag: tag, tagColor: tagColor, privileges: privs);
          if (uid == account.userId) {
            await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
              ChatsCompanion(
                role: role == null ? const Value.absent() : Value(role),
                myTag: Value(tag),
                myTagColor: Value(tagColor),
                myPrivilegesJson: Value(jsonEncode(privs)),
              ),
            );
          }
          if (!_memberChanges.isClosed) _memberChanges.add(chatId);
        }
      case 'chat.prefs':
        await (db.update(
          db.chats,
        )..where((c) => c.accountId.equals(_acc) & c.id.equals(e.data['chat_id'] as String))).write(
          ChatsCompanion(
            pinned: Value(e.data['pinned'] == true),
            pinPosition: Value(e.data['pinned'] == true ? (e.data['pin_position'] as num?)?.toInt() : null),
            archived: Value(e.data['archived'] == true),
            mutedUntil: Value((e.data['muted_until'] as num?)?.toInt() ?? 0),
          ),
        );
        final order = e.data['pin_order'];
        if (order is List) {
          for (final (index, id) in order.indexed) {
            await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(id as String) & c.pinned))
                .write(ChatsCompanion(pinPosition: Value(index + 1)));
          }
        }
      case 'chat.read':
        await _myRead(e.data['chat_id'] as String, (e.data['up_to'] as num).toInt());
      case 'chat.read_receipt':
        await _peerRead(e.data['chat_id'] as String, (e.data['up_to'] as num).toInt());
      case 'personal.updated':
        onPersonalUpdated?.call();
        break;
      case 'user.updated':
        final u = User.fromJson(e.data);
        await db.saveUsers(_acc, [u]);
        await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.peerId.equals(u.id))).write(
          ChatsCompanion(peerName: Value(u.title), peerAddress: Value(u.address), peerAvatar: Value(u.avatarMedia)),
        );
      case 'session.revoked':
        if (e.data['session_id'] == account.deviceId) onSessionRevoked?.call();
      case 'chat.join_request':
      case 'chat.join_request_resolved':
      case 'chat.join_declined':
        _joinEvent(e);
      case 'account.security':
        _securityEvent(e);
      case 'moderation.refresh':
        if (!_ephemeral.isClosed) _ephemeral.add(e);
      case 'admin.report_new':
      case 'admin.report_updated':
        _reportEvent(e);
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

  /// Журнал на сервере уже не содержит всего, что мы пропустили: правки и удаления
  /// из этой дыры не придут. Поэтому история перечитывается с сервера, а чаты,
  /// которых больше нет, убираются.
  Future<void> _reset(int seq) async {
    final chats = await api.chats();
    final ids = {for (final c in chats) c.id};
    await _lock.synchronized(
      () => db.transaction(() async {
        for (final c in chats) {
          await _upsertChat(c);
        }
        final local = await (db.select(db.chats)..where((c) => c.accountId.equals(_acc))).get();
        for (final c in local) {
          if (!ids.contains(c.id)) await _dropChat(c.id);
        }
        // Отправленные сообщения перечитаем; неотправленные (в очереди) не трогаем.
        await (db.delete(db.messages)..where((m) => m.accountId.equals(_acc) & m.chatSeq.isNotNull())).go();
        _buffer.removeWhere((k, _) => k <= seq);
        await (db.update(db.accounts)..where((a) => a.id.equals(_acc))).write(AccountsCompanion(lastSeq: Value(seq)));
      }),
    );
    unawaited(_reloadRecent(chats));
  }

  /// Последние сообщения самых свежих чатов — чтобы в списке были превью.
  Future<void> _reloadRecent(List<Chat> chats) async {
    final recent = [...chats]..sort((a, b) => b.lastChatSeq.compareTo(a.lastChatSeq));
    for (final c in recent.take(30)) {
      if (c.lastChatSeq == 0) continue;
      try {
        await loadHistory(c.id, limit: 30);
      } catch (_) {
        return; // сеть пропала — догрузится при открытии чата
      }
    }
  }

  /// Чат пропал для меня: исключили, вышел, удалён.
  Future<void> _dropChat(String chatId) async {
    _historyVersion[chatId] = (_historyVersion[chatId] ?? 0) + 1;
    final pending = await (db.select(
      db.messages,
    )..where((m) => m.accountId.equals(_acc) & m.chatId.equals(chatId) & m.status.isNotIn([MsgStatus.sent]))).get();
    for (final m in pending) {
      await _discardRecording(m);
    }
    await (db.delete(db.messages)..where((m) => m.accountId.equals(_acc) & m.chatId.equals(chatId))).go();
    await (db.delete(db.outbox)..where((o) => o.accountId.equals(_acc) & o.chatId.equals(chatId))).go();
    await (db.delete(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).go();
    await (db.delete(db.drafts)..where((d) => d.accountId.equals(_acc) & d.chatId.equals(chatId))).go();
  }

  // ───────────────────────── сообщения ─────────────────────────

  /// Главная функция: одна для ответа на POST, события и истории.
  /// [keepReactions] — правка: реакции у нас уже свежие (их несут события message.reactions),
  /// а в правке поста канала сервер не передаёт, кто их поставил, — не затираем свою отметку.
  Future<void> _upsertMessage(Message m, {bool fromEvent = false, bool keepReactions = false}) async {
    final existing = await (db.select(
      db.messages,
    )..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(m.clientMsgId))).getSingleOrNull();

    // Правило 4: опоздавшая старая версия не перетирает новую; удаление необратимо.
    final stale = existing != null && existing.chatSeq != null && existing.revision > m.revision;
    final status = max(existing?.status ?? MsgStatus.sent, MsgStatus.sent);
    final keep = keepReactions && existing != null;
    final isDeleted = (existing?.deleted ?? false) || m.deleted;

    final fwdFrom = isDeleted ? null : (stale ? existing.forwardedFrom : m.forwardedFrom);
    final fwdMetaJson = isDeleted
        ? null
        : (stale ? existing.forwardMetaJson : (m.forwardInfo == null ? null : jsonEncode(m.forwardInfo!.toJson())));
    final contentJson = isDeleted
        ? jsonEncode(Content(type: 'system').toJson())
        : (stale ? existing.content : jsonEncode(m.content.toJson()));
    final reactionsJson = isDeleted ? '{}' : (keep ? existing.reactions : jsonEncode(m.reactions));
    final reactedByJson = isDeleted ? '{}' : (keep ? existing.reactedBy : jsonEncode(m.reactedBy));
    final attachmentsJson = isDeleted
        ? '[]'
        : (stale ? existing.attachments : jsonEncode([for (final a in m.attachments) a.toJson()]));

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
            deleted: Value(isDeleted),
            content: contentJson,
            reactions: Value(reactionsJson),
            status: Value(status),
            replyTo: Value(m.replyTo),
            forwardedFrom: Value(fwdFrom),
            forwardMetaJson: Value(fwdMetaJson),
            hideForwardSender: const Value(false),
            anonymousForward: const Value(false),
            reactedBy: Value(reactedByJson),
            attachments: Value(attachmentsJson),
            voiceListened: Value((existing?.voiceListened ?? false) || m.voiceListened),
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
        !isDeleted &&
        m.senderId != account.userId &&
        m.chatSeq > chat!.lastChatSeq &&
        m.chatSeq > chat.readUpTo;
    final mentionsMe = m.content.entities.any((e) => e.type == 'mention' && e.userId == account.userId);
    final latest = m.chatSeq >= chat!.lastChatSeq;
    await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(m.chatId))).write(
      ChatsCompanion(
        lastChatSeq: Value(max(chat.lastChatSeq, m.chatSeq)),
        lastText: latest && !isDeleted ? Value(_preview(m)) : const Value.absent(),
        lastAt: latest && !isDeleted ? Value(m.createdAt) : const Value.absent(),
        lastSenderId: latest && !isDeleted ? Value(m.senderId) : const Value.absent(),
        unread: isNewForMe ? Value(chat.unread + 1) : const Value.absent(),
        unreadMentions: isNewForMe && mentionsMe ? Value(chat.unreadMentions + 1) : const Value.absent(),
      ),
    );
    if ((isDeleted && latest) || (!isDeleted && !latest && (keepReactions || chat.lastText.isEmpty))) {
      await _refreshPreview(m.chatId);
    }
    if (isNewForMe) {
      if (_txIncoming != null) {
        _txIncoming!.add(m);
      } else if (!_incoming.isClosed) {
        _incoming.add(m);
      }
    }
    // Собеседник написал = он прочитал всё до своего сообщения (сервер считает так же,
    // но отдельного chat.read_receipt не шлёт, чтобы не удваивать журнал).
    if (m.senderId != account.userId && chat.type != 'channel') await _peerRead(m.chatId, m.chatSeq - 1);
    // Своё сообщение = всё до него прочитано (так же считает сервер).
    if (m.senderId == account.userId && m.chatSeq > chat.readUpTo) await _myRead(m.chatId, m.chatSeq);
  }

  static final _xmlCtrlRe = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]');

  static String _sanitizePreview(String s) => s.replaceAll(_xmlCtrlRe, '').replaceAll('\n', ' ').trim();

  static String _preview(Message m) => m.deleted ? '' : previewOf(m.content, m.attachments);

  /// Строка для списка чатов: текст или подпись, иначе — что за вложение (безопасная для XML уведомлений).
  static String previewOf(Content c, List<Attachment> atts) {
    final text = _sanitizePreview(c.text);
    if (c.type == 'text') return text;
    if (c.type == 'voice') return 'Голосовое сообщение${c.duration > 0 ? ' · ${formatDuration(c.duration)}' : ''}';
    if (c.type == 'video_note') return 'Кружок${c.duration > 0 ? ' · ${formatDuration(c.duration)}' : ''}';
    if (c.type == 'sticker') return 'Стикер';
    final firstName = atts.isNotEmpty ? _sanitizePreview(atts.first.name) : '';
    final kind = atts.isEmpty
        ? 'Файл'
        : atts.every((a) => a.isPreviewableImage)
        ? (atts.length == 1 ? 'Фото' : 'Фото: ${atts.length}')
        : atts.every((a) => a.isVideo)
        ? 'Видео'
        : atts.every((a) => a.isAudioFile)
        ? (atts.length == 1 ? 'Аудио' : 'Аудио: ${atts.length}')
        : (atts.length == 1
              ? firstName.isEmpty
                    ? 'Файл'
                    : firstName
              : 'Файлы: ${atts.length}');
    return text.isEmpty ? kind : '$kind · $text';
  }

  Future<ChatRow?> _chat(String id) =>
      (db.select(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(id))).getSingleOrNull();

  /// Записать в базу метаданные чата (например, только что открытого «Избранного»)
  /// до вставки в него исходящих сообщений.
  Future<void> ensureChatCached(Chat c) => _lock.synchronized(() => db.transaction(() => _upsertChat(c)));

  Future<void> _deleteMessage(Map<String, dynamic> d) async {
    final where = db.messages.accountId.equals(_acc) & db.messages.id.equals(d['id'] as String);
    final row = await (db.select(db.messages)..where((_) => where)).getSingleOrNull();
    if (d['for_all'] == true) {
      await (db.update(db.messages)..where((_) => where)).write(
        MessagesCompanion(
          deleted: const Value(true),
          content: Value(jsonEncode(Content(type: 'system').toJson())),
          attachments: const Value('[]'),
          reactions: const Value('{}'),
          reactedBy: const Value('{}'),
          forwardedFrom: const Value(null),
          forwardMetaJson: const Value(null),
          hideForwardSender: const Value(false),
          anonymousForward: const Value(false),
        ),
      );
    } else {
      await (db.delete(db.messages)..where((_) => where)).go();
    }
    final chatId = (d['chat_id'] as String?) ?? row?.chatId;
    if (chatId != null) await _refreshPreview(chatId, deleted: row);
  }

  /// Превью и счётчик после удаления: текст удалённого не должен остаться в списке чатов.
  Future<void> _refreshPreview(String chatId, {MessageRow? deleted}) async {
    final chat = await _chat(chatId);
    if (chat == null) return;
    final last =
        await (db.select(db.messages)
              ..where((m) => m.accountId.equals(_acc) & m.chatId.equals(chatId) & m.deleted.not())
              ..orderBy([
                (m) => OrderingTerm(expression: m.chatSeq.isNull(), mode: OrderingMode.desc),
                (m) => OrderingTerm.desc(m.chatSeq),
                (m) => OrderingTerm.desc(m.createdAt),
              ])
              ..limit(1))
            .getSingleOrNull();
    final wasUnread =
        deleted != null &&
        deleted.senderId != account.userId &&
        (deleted.chatSeq ?? 0) > chat.readUpTo &&
        !deleted.deleted;
    var wasMentioned = false;
    if (wasUnread) {
      try {
        final c = Content.fromJson(jsonDecode(deleted.content) as Map<String, dynamic>);
        wasMentioned = c.entities.any((e) => e.type == 'mention' && e.userId == account.userId);
      } catch (_) {}
    }
    await (db.update(db.chats)..where((c) => c.accountId.equals(_acc) & c.id.equals(chatId))).write(
      ChatsCompanion(
        lastText: Value(last == null ? '' : _previewRow(last)),
        lastAt: Value(last?.createdAt ?? chat.lastAt),
        lastSenderId: Value(last?.senderId),
        unread: wasUnread ? Value(max(0, chat.unread - 1)) : const Value.absent(),
        unreadMentions: wasMentioned ? Value(max(0, chat.unreadMentions - 1)) : const Value.absent(),
      ),
    );
  }

  static String _previewRow(MessageRow r) {
    try {
      return previewOf(
        Content.fromJson(jsonDecode(r.content) as Map<String, dynamic>),
        Attachment.listFromJson(jsonDecode(r.attachments)),
      );
    } catch (_) {
      return '';
    }
  }

  Future<void> _upsertChat(Chat c) async {
    if (c.peer != null) await db.saveUsers(_acc, [c.peer!]);
    final myPrivsJson = jsonEncode(c.myPrivileges);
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
            pinPosition: Value(c.pinned ? c.pinPosition : null),
            role: Value(c.role),
            lastAt: Value(c.createdAt),
            about: Value(c.about),
            avatarMedia: Value(c.avatarMedia),
            peerAvatar: Value(c.peer?.avatarMedia),
            memberCount: Value(c.memberCount),
            mutedUntil: Value(c.mutedUntil),
            archived: Value(c.archived),
            myTag: Value(c.myTag),
            myTagColor: Value(c.myTagColor),
            myPrivilegesJson: Value(myPrivsJson),
          ),
          // Снимок чата из журнала может быть старше того, что уже есть: «прочитано»
          // и последний номер только растут; уже прочитанные локально не затираем.
          onConflict: DoUpdate(
            (old) => ChatsCompanion.custom(
              type: Constant(c.type),
              title: Constant(c.title),
              peerId: Constant(c.peer?.id),
              peerAddress: Constant(c.peer?.address),
              peerName: Constant(c.peer?.title),
              lastChatSeq: CustomExpression('max(last_chat_seq, ${c.lastChatSeq})'),
              readUpTo: CustomExpression('max(read_up_to, ${c.readUpTo})'),
              unread: CustomExpression(
                'CASE WHEN max(read_up_to, ${c.readUpTo}) >= max(last_chat_seq, ${c.lastChatSeq}) THEN 0 '
                'WHEN ${c.lastChatSeq} >= last_chat_seq AND ${c.readUpTo} >= read_up_to THEN ${c.unread} ELSE unread END',
              ),
              unreadMentions: CustomExpression(
                'CASE WHEN max(read_up_to, ${c.readUpTo}) >= max(last_chat_seq, ${c.lastChatSeq}) THEN 0 '
                'WHEN ${c.lastChatSeq} >= last_chat_seq AND ${c.readUpTo} >= read_up_to THEN ${c.unreadMentions} ELSE unread_mentions END',
              ),
              pinned: Constant(c.pinned),
              pinPosition: Constant(c.pinned ? c.pinPosition : null),
              role: Constant(c.role),
              about: Constant(c.about),
              avatarMedia: Constant(c.avatarMedia),
              peerAvatar: Constant(c.peer?.avatarMedia),
              memberCount: Constant(c.memberCount),
              mutedUntil: Constant(c.mutedUntil),
              archived: Constant(c.archived),
              myTag: Constant(c.myTag),
              myTagColor: Constant(c.myTagColor),
              myPrivilegesJson: Constant(myPrivsJson),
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
                    db.messages.deleted.equals(false) &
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
    if (left == 0) {
      if (_txReadChats != null) {
        _txReadChats!.add(chatId);
      } else if (!_readChats.isClosed) {
        _readChats.add(chatId);
      }
    }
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
  /// [preview] — превью ссылки (картинка уже на сервере или без неё); уходит через ту же очередь.
  Future<String> sendText(String chatId, String text, {String? replyTo, LinkPreview? preview}) =>
      _sendContent(chatId, Content.text(text, preview: preview), const [], replyTo: replyTo);

  /// Отправить уже загруженные на сервер файлы (см. ApiClient.upload) с подписью.
  Future<String> sendMedia(
    String chatId,
    List<Attachment> files, {
    String caption = '',
    String? replyTo,
    Map<String, MediaMeta> mediaMeta = const {},
  }) => _sendContent(
    chatId,
    Content(type: 'media', text: caption, media: [for (final f in files) f.id], mediaMeta: mediaMeta),
    files,
    replyTo: replyTo,
  );

  /// Отправить кружок (видеосообщение): видео и опциональная обложка уже загружены.
  Future<String> sendVideoNote(
    String chatId,
    Attachment video, {
    Attachment? thumbnail,
    required int durationMs,
    String? replyTo,
  }) => _sendContent(
    chatId,
    Content(type: 'video_note', media: [video.id], thumbnail: thumbnail?.id, duration: durationMs),
    [video],
    replyTo: replyTo,
  );

  /// Переслать одно или несколько сообщений (с поддержкой «Избранного», каналов и старых серверов).
  Future<void> forwardMessages({
    required String toChatId,
    required List<MessageRow> sources,
    bool hideSender = false,
    bool anonymousForward = false,
    bool hideCaption = false,
    String? comment,
    MediaCache? mediaCache,
  }) async {
    final trimmed = comment?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      await sendText(toChatId, trimmed);
    }
    final ordered = [...sources]
      ..sort((a, b) {
        final sa = a.chatSeq ?? (1 << 60);
        final sb = b.chatSeq ?? (1 << 60);
        final c = sa.compareTo(sb);
        return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
      });
    final canForward = await api.supports(ServerFeatures.messageForward);
    final anon = !hideSender && anonymousForward;
    for (final src in ordered) {
      if (src.deleted || src.id == null) continue;
      final origContent = Content.fromJson(jsonDecode(src.content) as Map<String, dynamic>);
      final origAtts = Attachment.listFromJson(jsonDecode(src.attachments));
      final stripCap = hideCaption && origContent.type == 'media' && origContent.media.isNotEmpty;
      if (canForward) {
        final content = stripCap
            ? Content(
                type: 'media',
                media: origContent.media,
                thumbnail: origContent.thumbnail,
                mediaMeta: origContent.mediaMeta,
              )
            : origContent;
        ForwardInfo? optFwd;
        if (!hideSender) {
          if (anon) {
            optFwd = ForwardInfo(date: src.createdAt);
          } else {
            if (src.forwardMetaJson != null) {
              try {
                optFwd = ForwardInfo.fromJson(jsonDecode(src.forwardMetaJson!) as Map<String, dynamic>);
              } catch (_) {}
            }
            if (optFwd == null) {
              final srcChat = await _chat(src.chatId);
              final isCh = srcChat?.type == 'channel';
              final knownSender = isCh ? null : await db.knownUser(_acc, src.senderId);
              optFwd = ForwardInfo(
                senderId: isCh ? '' : src.senderId,
                senderName: isCh ? (srcChat?.title ?? 'Канал') : (knownSender?.title ?? src.sender),
                senderAddress: isCh ? '' : src.sender,
                chatId: isCh ? src.chatId : '',
                chatTitle: isCh ? (srcChat?.title ?? '') : '',
                fromChannel: isCh,
                date: src.createdAt,
              );
            }
          }
        }
        await _sendContent(
          toChatId,
          content,
          origAtts,
          forwardedFrom: src.id,
          hideForwardSender: hideSender,
          anonymousForward: anon,
          optimisticForward: optFwd,
        );
      } else {
        // Старый сервер без message_forward: перезагружаем вложения от своего имени или шлём текстом.
        final reuploaded = <Attachment>[];
        if (origAtts.isNotEmpty && api is ApiClient && mediaCache != null) {
          final client = api as ApiClient;
          for (final a in origAtts) {
            final f = await mediaCache.get(a.id);
            reuploaded.add(await client.upload(f, name: a.name.isEmpty ? 'file' : a.name, mime: a.mime));
          }
        }
        final fallbackContent = Content(
          type: reuploaded.isNotEmpty ? origContent.type : 'text',
          text: stripCap ? '' : origContent.text,
          media: [for (final a in reuploaded) a.id],
          duration: origContent.duration,
          waveform: origContent.waveform,
        );
        if (fallbackContent.text.isNotEmpty || fallbackContent.media.isNotEmpty) {
          await _sendContent(toChatId, fallbackContent, reuploaded);
        }
      }
    }
  }

  /// Отправить голосовое (файл уже загружен): длительность в мс и уровни громкости 0..255.
  Future<String> sendVoice(
    String chatId,
    Attachment file, {
    required int durationMs,
    required List<int> waveform,
    String? replyTo,
  }) => _sendContent(
    chatId,
    Content(
      type: 'voice',
      media: [file.id],
      duration: durationMs,
      waveform: waveform.isEmpty ? '' : base64Encode(waveform),
    ),
    [file],
    replyTo: replyTo,
  );

  /// Запись принадлежит очереди аккаунта с момента локального сохранения.
  /// Временные пути и содержимое файлов в базу и на сервер не попадают.
  Future<String> queueRecording(
    String chatId,
    File file, {
    required String name,
    required String mime,
    required int durationMs,
    List<int> waveform = const [],
    File? thumbnail,
    String? replyTo,
  }) async {
    final cache = _recordingCache!;
    final key = _uuid.v7();
    final id = 'recording-$key';
    final video = mime == 'video/mp4';
    String? thumb;
    try {
      await cache.stageRecording(id, file);
      if (video && thumbnail != null && await thumbnail.exists()) {
        thumb = '$id-thumb';
        await cache.stageRecording(thumb, thumbnail);
      }
      return await _sendContent(
        chatId,
        Content(
          type: video ? 'video_note' : 'voice',
          media: [id],
          thumbnail: thumb,
          duration: durationMs,
          waveform: waveform.isEmpty ? '' : base64Encode(waveform),
        ),
        [Attachment(id: id, name: name, mime: mime, size: await file.length())],
        replyTo: replyTo,
        recordingKey: key,
      );
    } catch (_) {
      await cache.discardRecording(id);
      if (thumb != null) await cache.discardRecording(thumb);
      rethrow;
    }
  }

  /// Каждый завершённый этап фиксируем до следующего запроса. После перезапуска
  /// или ошибки POST повторяем только недостающие этапы с тем же client_msg_id.
  Future<Content?> _prepareRecording(OutboxRow row, Content content) async {
    final key = row.clientMsgId;
    final id = 'recording-$key';
    final cache = _recordingCache!;
    final message = await (db.select(
      db.messages,
    )..where((m) => m.accountId.equals(_acc) & m.clientMsgId.equals(key))).getSingleOrNull();
    if (message == null) return null;
    var attachment = Attachment.listFromJson(jsonDecode(message.attachments)).first;

    Future<bool> persist(String oldId) async {
      final data = Value(jsonEncode(content.toJson()));
      final updated = await _lock.synchronized(
        () => db.transaction(() async {
          final count = await (db.update(
            db.outbox,
          )..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(key))).write(OutboxCompanion(content: data));
          if (count == 0) return false; // отменено во время загрузки
          await (db.update(db.messages)..where((m) => m.accountId.equals(_acc) & m.clientMsgId.equals(key))).write(
            MessagesCompanion(content: data, attachments: Value(jsonEncode([attachment.toJson()]))),
          );
          return true;
        }),
      );
      await cache.discardRecording(oldId);
      return updated;
    }

    if (content.media.single == id) {
      attachment = await cache.uploadRecording(id, name: attachment.name, mime: attachment.mime);
      content = Content(
        type: content.type,
        media: [attachment.id],
        duration: content.duration,
        waveform: content.waveform,
        thumbnail: content.thumbnail,
      );
      if (!await persist(id)) return null;
    }
    if (content.thumbnail == '$id-thumb') {
      Attachment? thumb;
      try {
        thumb = await cache.uploadRecording('$id-thumb', name: 'videonote-thumb-$key.jpg', mime: 'image/jpeg');
      } on ApiException catch (e) {
        if (!e.isPermanent || e.isUnauthorized || e.code == 'client_outdated') rethrow;
        // Обложка необязательна.
      }
      content = Content(type: content.type, media: content.media, duration: content.duration, thumbnail: thumb?.id);
      if (!await persist('$id-thumb')) return null;
    }
    return content;
  }

  Future<String> _sendContent(
    String chatId,
    Content c,
    List<Attachment> files, {
    String? replyTo,
    String? forwardedFrom,
    bool hideForwardSender = false,
    bool anonymousForward = false,
    ForwardInfo? optimisticForward,
    String? recordingKey,
  }) async {
    final clientMsgId = recordingKey ?? _uuid.v7();
    final content = jsonEncode(c.toJson());
    final now = DateTime.now().millisecondsSinceEpoch;
    final fwdMetaJson = optimisticForward == null ? null : jsonEncode(optimisticForward.toJson());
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
                forwardedFrom: Value(forwardedFrom),
                forwardMetaJson: Value(hideForwardSender ? null : fwdMetaJson),
                hideForwardSender: Value(hideForwardSender),
                anonymousForward: Value(anonymousForward),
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
                forwardedFrom: Value(forwardedFrom),
                hideForwardSender: Value(hideForwardSender),
                anonymousForward: Value(anonymousForward),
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
            .write(const MessagesCompanion(status: Value(MsgStatus.sending), error: Value(null)));
        await db
            .into(db.outbox)
            .insertOnConflictUpdate(
              OutboxCompanion.insert(
                accountId: _acc,
                clientMsgId: clientMsgId,
                chatId: m.chatId,
                content: m.content,
                replyTo: Value(m.replyTo),
                forwardedFrom: Value(m.forwardedFrom),
                hideForwardSender: Value(m.hideForwardSender),
                anonymousForward: Value(m.anonymousForward),
              ),
            );
      });
    });
    unawaited(pumpOutbox());
  }

  /// Сколько раз повторять при ошибке сервера (5xx). Нет сети и «слишком часто»
  /// попытками не считаются: сообщение ждёт, сколько нужно, как в Telegram.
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

  /// Один проход: в каждом чате сообщения уходят строго по порядку. Если первое
  /// в чате ждёт повтора, следующие за ним тоже ждут — иначе они бы его обогнали.
  Future<void> _pumpOnce() async {
    final queue =
        await (db.select(db.outbox)
              ..where((o) => o.accountId.equals(_acc))
              // client_msg_id — UUIDv7: сортировка по нему = порядок отправки.
              ..orderBy([(o) => OrderingTerm.asc(o.clientMsgId)]))
            .get();
    final blocked = <String>{};
    int? wakeAt;
    for (final next in queue) {
      if (blocked.contains(next.chatId)) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (next.nextAttemptAt > now) {
        blocked.add(next.chatId);
        wakeAt = wakeAt == null ? next.nextAttemptAt : min(wakeAt!, next.nextAttemptAt);
        continue;
      }
      // Пока сообщение ждало, его могли отменить.
      final still = await (db.select(
        db.outbox,
      )..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(next.clientMsgId))).getSingleOrNull();
      if (still == null) continue;
      try {
        var content = Content.fromJson(jsonDecode(still.content) as Map<String, dynamic>);
        if ((content.type == 'voice' || content.type == 'video_note') &&
            (content.media.any(MediaCache.isPending) || MediaCache.isPending(content.thumbnail ?? ''))) {
          final ready = await _prepareRecording(still, content);
          if (ready == null) continue;
          content = ready;
        }
        final m = await api.send(
          next.chatId,
          next.clientMsgId,
          content,
          replyTo: next.replyTo,
          forwardedFrom: next.forwardedFrom,
          hideForwardSender: next.hideForwardSender,
          anonymousForward: next.anonymousForward,
        );
        await _lock.synchronized(() => db.transaction(() => _upsertMessage(m)));
      } catch (err) {
        final e = err is ApiException
            ? err
            : err is FileSystemException
            ? ApiException(400, 'recording_io', 'Не удалось сохранить запись')
            : ApiException.network();
        if (e.isUnauthorized) {
          onSessionRevoked?.call();
          return;
        }
        // Версия устарела — сообщение не ошибочное: отправится после обновления.
        if (e.code == 'client_outdated') return;
        // Нет сети и «слишком часто» — не ошибка сообщения: ждём и повторяем.
        final patient = e.status == 0 || e.status == 429;
        final attempts = patient ? next.attempts : next.attempts + 1;
        final delay = e.retryAfter ?? backoff(min(next.attempts + 1, 5));
        final failed = e.isPermanent || attempts >= maxAttempts;
        await _lock.synchronized(
          () => db.transaction(() async {
            if (failed) {
              await (db.delete(
                db.outbox,
              )..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(next.clientMsgId))).go();
              await (db.update(db.messages)..where(
                    (r) =>
                        r.accountId.equals(_acc) &
                        r.clientMsgId.equals(next.clientMsgId) &
                        r.status.equals(MsgStatus.sending),
                  ))
                  .write(
                    MessagesCompanion(
                      status: const Value(MsgStatus.failed),
                      error: Value(e.message.isEmpty ? 'Не отправлено' : e.message),
                    ),
                  );
            } else {
              final at = DateTime.now().add(delay).millisecondsSinceEpoch;
              wakeAt = wakeAt == null ? at : min(wakeAt!, at);
              await (db.update(db.outbox)
                    ..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(next.clientMsgId)))
                  .write(OutboxCompanion(attempts: Value(attempts), nextAttemptAt: Value(at)));
            }
          }),
        );
        if (!failed) blocked.add(next.chatId);
        // Нет сети — остальные чаты тоже не уйдут; проснёмся по таймеру или при подключении.
        if (e.status == 0) break;
      }
    }
    _scheduleOutbox(wakeAt);
  }

  void _scheduleOutbox(int? at) {
    _outboxTimer?.cancel();
    if (at == null || !_running) return;
    final wait = Duration(milliseconds: max(0, at - DateTime.now().millisecondsSinceEpoch) + 50);
    _outboxTimer = Timer(wait, () => unawaited(pumpOutbox()));
  }

  Future<void> _discardRecording(MessageRow m) async {
    final id = 'recording-${m.clientMsgId}';
    if (!m.content.contains(id)) return;
    await _recordingCache?.discardRecording(id);
    await _recordingCache?.discardRecording('$id-thumb');
  }

  /// Отменить неотправленное сообщение: убрать из очереди и из ленты.
  Future<void> cancel(String clientMsgId) async {
    await _lock.synchronized(
      () => db.transaction(() async {
        final m = await (db.select(
          db.messages,
        )..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(clientMsgId))).getSingleOrNull();
        if (m == null || m.status == MsgStatus.sent) return;
        await (db.delete(db.outbox)..where((o) => o.accountId.equals(_acc) & o.clientMsgId.equals(clientMsgId))).go();
        await (db.delete(db.messages)..where((r) => r.accountId.equals(_acc) & r.clientMsgId.equals(clientMsgId))).go();
        await _refreshPreview(m.chatId);
        await _discardRecording(m);
      }),
    );
  }

  /// Правка, удаление и реакции — сразу на сервер; база обновится по событию,
  /// а ответ сервера применяем тут же, чтобы не ждать WebSocket.
  /// [preview] — прежнее превью, если его ссылка осталась в тексте.
  Future<void> edit(String messageId, String text, {LinkPreview? preview}) async {
    final m = await api.edit(messageId, text, preview: preview);
    await _lock.synchronized(() => db.transaction(() => _upsertMessage(m, keepReactions: true)));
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

  /// Догрузить историю чата. При переходе по цитате запрашиваем сразу
  /// окружение оригинала, сохраняя те же проверки версии истории и правок.
  Future<int> loadHistory(String chatId, {int? before, int limit = 50, String? around}) async {
    final version = _historyVersion[chatId];
    final list = around == null
        ? await api.history(chatId, before: before, limit: limit)
        : await api.historyAround(chatId, around);
    if (list.any((m) => m.chatId != chatId)) throw const FormatException('Ошибка истории чата');
    await _lock.synchronized(
      () => db.transaction(() async {
        if (version != _historyVersion[chatId]) return;
        for (final m in list) {
          await _upsertMessage(m);
        }
        if (before == null && around == null) await _refreshPreview(chatId);
      }),
    );
    return list.length;
  }

  Future<void> markVoiceListened(String messageId) async {
    final shouldSend = await _lock.synchronized(() async {
      final row = await (db.select(
        db.messages,
      )..where((m) => m.accountId.equals(_acc) & m.id.equals(messageId))).getSingleOrNull();
      if (row == null || row.senderId == account.userId || row.voiceListened) return false;
      await (db.update(db.messages)..where((m) => m.accountId.equals(_acc) & m.id.equals(messageId))).write(
        const MessagesCompanion(voiceListened: Value(true)),
      );
      return true;
    });
    if (!shouldSend) return;
    try {
      if (await api.supports(ServerFeatures.voiceListened)) {
        await api.markVoiceListened(messageId);
      }
    } catch (_) {}
  }

  Future<void> markRead(String chatId, int upTo) async {
    await _lock.synchronized(() => db.transaction(() => _myRead(chatId, upTo)));
    try {
      await api.markRead(chatId, upTo);
      if ((_pendingReads[chatId] ?? 0) <= upTo) _pendingReads.remove(chatId);
    } on ApiException {
      // Досылаем при следующем подключении: иначе другие устройства и пуши
      // так и считали бы сообщения непрочитанными.
      _pendingReads[chatId] = max(_pendingReads[chatId] ?? 0, upTo);
    }
  }

  Future<void> _flushReads() async {
    for (final e in _pendingReads.entries.toList()) {
      try {
        await api.markRead(e.key, e.value);
        if (_pendingReads[e.key] == e.value) _pendingReads.remove(e.key);
      } on ApiException catch (err) {
        if (err.isPermanent) _pendingReads.remove(e.key);
        if (err.status == 0) return;
      }
    }
  }

  Future<void> dispose() async {
    await stop();
    await _state.close();
    await _ephemeral.close();
    await _incoming.close();
    await _missed.close();
    await _readChats.close();
    await _presenceChanges.close();
    await _memberChanges.close();
    await _requestChanges.close();
    await _joinEvents.close();
    await _securityEvents.close();
    await _reportEvents.close();
    await _reportCounts.close();
  }
}

enum JoinEventKind { request, declined }

/// Событие о заявке для уведомления: новая заявка в мой чат или отказ по моей заявке.
class JoinEvent {
  const JoinEvent(this.kind, this.chatId, {this.user});

  final JoinEventKind kind;
  final String chatId;

  /// Кто просится (только у новой заявки).
  final User? user;
}

enum ReportEventKind { added, updated }

/// Событие о жалобе для администраторов сервера: новая жалоба или смена статуса.
class ReportEvent {
  const ReportEvent({
    required this.kind,
    required this.reportId,
    required this.openCount,
    this.live = true,
    this.targetType = '',
    this.targetId = '',
    this.reason = '',
    this.title = '',
    this.reporterName = '',
    this.status = 'open',
  });

  final ReportEventKind kind;
  final String reportId;
  final int openCount;
  final bool live;
  final String targetType;
  final String targetId;
  final String reason;
  final String title;
  final String reporterName;
  final String status;
}

/// Событие `account.security`: о нём стоит сказать владельцу сразу.
class SecurityEvent {
  const SecurityEvent({required this.reason, required this.at, this.deviceName, this.platform});

  /// two_factor_failed — пароль ввели верно, а код нет; two_factor_disabled_by_admin.
  final String reason;
  final int at; // мс
  final String? deviceName;
  final String? platform;

  String get title => switch (reason) {
    'two_factor_failed' => 'Кто-то ввёл ваш пароль, но не прошёл проверку кодом',
    'two_factor_disabled_by_admin' => 'Администратор сервера выключил вам двухфакторную защиту',
    _ => 'Изменения в безопасности аккаунта',
  };

  /// Что делать — и с какого устройства была попытка, если сервер это сообщил.
  String get advice {
    final device = deviceName ?? platform;
    return switch (reason) {
      'two_factor_failed' => '${device == null ? '' : 'Устройство: «$device». '}Если это были не вы, смените пароль.',
      'two_factor_disabled_by_admin' => 'Если вы об этом не просили, смените пароль и включите защиту снова.',
      _ => 'Проверьте устройства и пароль в настройках.',
    };
  }
}
