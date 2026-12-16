import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/api/api_client.dart';
import '../core/api/server_features.dart';
import 'server_features.dart';
import 'appearance.dart';
import '../core/api/models.dart';
import '../core/app_version.dart';
import '../core/auth/session_store.dart';
import '../core/db/database.dart';
import '../core/desktop/tray.dart';
import '../core/media/media_cache.dart';
import '../core/push/chat_sound.dart';
import '../core/push/notifications.dart';
import '../core/push/push_prefs.dart';
import '../core/push/push_service.dart';
import '../core/sync/sync_engine.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final sessionStoreProvider = Provider<SessionStore>((ref) => SessionStore());

String get _platform => Platform.operatingSystem;
// Имя компьютера в сети серверу не нужно: хватает платформы.
String get _device => switch (Platform.operatingSystem) {
  'android' => 'Burrow · Android',
  'windows' => 'Burrow · Windows',
  'linux' => 'Burrow · Linux',
  'macos' => 'Burrow · macOS',
  'ios' => 'Burrow · iOS',
  final os => 'Burrow · $os',
};

class SessionNotifier extends AsyncNotifier<Sessions> {
  @override
  Future<Sessions> build() => ref.read(sessionStoreProvider).loadAll();

  Sessions get _now => state.value ?? Sessions.empty;

  /// При включённой 2FA бросает [TwoFactorRequired] — вход продолжает [loginTwoFactor].
  Future<void> login(ServerInfo server, String username, String password) async {
    final res = await ApiClient(apiBase: server.api).login(username, password, device: _device, platform: _platform);
    await _activate(server, res);
  }

  Future<void> completeQRLogin(ServerInfo server, LoginResult result) => _activate(server, result);

  /// Второй шаг входа: код из приложения-аутентификатора или код восстановления.
  Future<void> loginTwoFactor(ServerInfo server, String ticket, String code) async {
    final res = await ApiClient(apiBase: server.api).loginTwoFactor(ticket, code);
    await _activate(server, res);
  }

  Future<void> register(
    ServerInfo server, {
    required String username,
    required String password,
    String? displayName,
    String? invite,
  }) async {
    final res = await ApiClient(apiBase: server.api).register(
      username: username,
      password: password,
      displayName: displayName,
      invite: invite,
      device: _device,
      platform: _platform,
    );
    await _activate(server, res);
  }

  /// Новый пароль по коду от администратора; устройство сразу входит.
  Future<void> resetPassword(
    ServerInfo server, {
    required String username,
    required String code,
    required String password,
  }) async {
    final res = await ApiClient(apiBase: server.api)
        .resetPassword(username: username, code: code, password: password, device: _device, platform: _platform);
    await _activate(server, res);
  }

  /// Вход в ещё один аккаунт (или повторный в тот же): он добавляется и сразу открывается.
  Future<void> _activate(ServerInfo server, LoginResult res) async {
    final acc = AccountInfo(
      id: '${res.user.username}:${server.server}',
      userId: res.user.id,
      username: res.user.username,
      domain: server.server,
      apiBase: server.api,
      token: res.token,
      deviceId: res.deviceId,
    );
    final db = ref.read(databaseProvider);
    await db
        .into(db.accounts)
        .insertOnConflictUpdate(
          AccountsCompanion.insert(
            id: acc.id,
            userId: acc.userId,
            username: acc.username,
            domain: acc.domain,
            apiBase: acc.apiBase,
            lastSeq: const Value(0),
          ),
        );
    final old = _now.byId(acc.id);
    if (old != null) {
      // Тот же аккаунт заново: старый движок со старым токеном больше не нужен,
      // а старую сессию закрываем на сервере, чтобы не было двойных пушей.
      await _engines.remove(acc.id)?.stop();
      unawaited(ApiClient(apiBase: old.apiBase, token: old.token).logout().then((_) {}, onError: (_) {}));
    }
    final next = Sessions([
      for (final a in _now.all)
        if (a.id != acc.id) a,
      acc,
    ], acc.id);
    await ref.read(sessionStoreProvider).saveAll(next);
    state = AsyncData(next);
  }

  /// Открыть другой аккаунт. Его движок уже работает — переключение мгновенное.
  Future<void> switchTo(String id) async {
    final now = _now;
    if (now.byId(id) == null || now.active?.id == id) return;
    final next = Sessions(now.all, id);
    state = AsyncData(next);
    await ref.read(sessionStoreProvider).saveAll(next);
  }

  /// Выход: сообщаем серверу (если получится) и забываем токен.
  /// Без [id] — из открытого аккаунта.
  Future<void> logout([String? id]) async {
    final s = id == null ? _now.active : _now.byId(id);
    if (s == null) return;
    _cancelAccountNotifs(s.id);
    try {
      await ApiClient(apiBase: s.apiBase, token: s.token).logout();
    } catch (e) {
      // Сервер недоступен — сессия всё равно забывается локально, на сервере она истечёт.
      debugPrint('logout: $e');
    }
    await forget(s.id);
  }

  /// Сеанс завершён на сервере (код 4001) или выход: забываем токен и стираем
  /// с устройства переписку этого аккаунта. Открытым становится следующий аккаунт.
  Future<void> forget([String? id]) async {
    final now = _now;
    final s = id == null ? now.active : now.byId(id);
    if (s == null) return;
    _cancelAccountNotifs(s.id);
    await Notifications.cancelSummary(s.domain, s.userId);
    // Движок остановить до очистки базы, иначе он допишет туда свежие события,
    // и убрать из реестра, чтобы разворот приложения его не запустил.
    await _engines.remove(s.id)?.stop();
    final rest = [
      for (final a in now.all)
        if (a.id != s.id) a,
    ];
    await PushService.disable(s, rest);
    final next = Sessions(rest, now.activeId == s.id ? (rest.isEmpty ? null : rest.last.id) : now.activeId);
    await ref.read(sessionStoreProvider).saveAll(next);
    state = AsyncData(next);
    try {
      await ref.read(preferencesProvider(s.id).notifier).wipe();
    } catch (e) {
      debugPrint('wipe appearance: $e');
    } finally {
      ref.invalidate(preferencesProvider(s.id));
    }
    try {
      await ref.read(databaseProvider).wipeAccount(s.id);
      await MediaCache.wipe(s.id);
    } catch (e) {
      debugPrint('wipe: $e');
    }
  }
}

/// Все аккаунты на устройстве.
final sessionsProvider = AsyncNotifierProvider<SessionNotifier, Sessions>(SessionNotifier.new);

/// Открытый аккаунт. Добавление или выход из другого аккаунта его не меняет,
/// и зависящие от него экраны не перестраиваются.
final sessionProvider = Provider<AsyncValue<AccountInfo?>>(
  (ref) => ref.watch(sessionsProvider).whenData((s) => s.active),
);

/// Аккаунт по id: тот же объект, пока он не изменился (повторный вход даёт новый).
final accountProvider = Provider.family<AccountInfo?, String>(
  (ref, id) => ref.watch(sessionsProvider.select((s) => s.value?.byId(id))),
);

final apiForProvider = Provider.family<ApiClient?, String>((ref, id) {
  final s = ref.watch(accountProvider(id));
  if (s == null) return null;
  return ApiClient(apiBase: s.apiBase, token: s.token);
});

final apiProvider = Provider<ApiClient?>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  return id == null ? null : ref.watch(apiForProvider(id));
});

/// Скачанные вложения аккаунта.
final mediaCacheForProvider = Provider.family<MediaCache?, String>((ref, id) {
  final api = ref.watch(apiForProvider(id));
  return api == null ? null : MediaCache(api, id);
});

/// Скачанные вложения открытого аккаунта.
final mediaCacheProvider = Provider<MediaCache?>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  return id == null ? null : ref.watch(mediaCacheForProvider(id));
});

/// Свой профиль в аккаунте [id] из базы — для списка аккаунтов (без сети тоже).
final accountUserProvider = FutureProvider.autoDispose.family<User?, String>((ref, id) async {
  final s = ref.watch(accountProvider(id));
  if (s == null) return null;
  // Открытый аккаунт — живой профиль (после правки имени или аватарки).
  if (ref.watch(sessionProvider).value?.id == id) {
    final me = ref.watch(meProvider).value;
    if (me != null) return me;
  }
  return ref.watch(databaseProvider).knownUser(id, s.userId);
});

/// Запущенные движки по id аккаунта. SessionNotifier останавливает движок через
/// этот реестр: обратиться к engineProvider он не может — тот сам зависит от сессии.
final _engines = <String, SyncEngine>{};

/// Все движки — свернуть и развернуть приложение на Android.
Iterable<SyncEngine> get allEngines => _engines.values;

/// Запущенный движок конкретного аккаунта (если открыт).
SyncEngine? engineById(String id) => _engines[id];

class _PendingNotif {
  _PendingNotif(this.timer, this.latest, this.mention);

  final Timer timer;
  Message latest;
  bool mention;
}

final _pendingNotifs = <(String, String), _PendingNotif>{};

void _cancelPendingNotif(String accountId, String chatId) => _pendingNotifs.remove((accountId, chatId))?.timer.cancel();

void _cancelAccountNotifs(String accountId) {
  for (final k in _pendingNotifs.keys.where((k) => k.$1 == accountId).toList()) {
    _pendingNotifs.remove(k)?.timer.cancel();
  }
}

/// Движок аккаунта. Работают движки всех аккаунтов сразу, как в Telegram:
/// уведомления и счётчики непрочитанного есть у каждого, переключение мгновенное.
final engineForProvider = Provider.family<SyncEngine?, String>((ref, id) {
  final s = ref.watch(accountProvider(id));
  final api = ref.watch(apiForProvider(id));
  if (s == null || api == null) return null;
  final engine = SyncEngine(
    db: ref.watch(databaseProvider),
    api: api,
    account: s,
    onPersonalUpdated: () {
      if (ref.mounted) ref.invalidate(personalForProvider(s.id));
    },
    onSessionRevoked: () => ref.read(sessionsProvider.notifier).forget(s.id),
  );
  // «В сети» — только открытый аккаунт; остальные на этом устройстве слушают в фоне.
  engine
    ..setAway(ref.read(sessionsProvider).value?.activeId != s.id)
    ..start();
  ref.listen(sessionsProvider, (_, next) {
    final active = next.value?.activeId;
    if (active != null) engine.setAway(active != s.id);
  });
  _engines[s.id] = engine;
  // И Google, и UnifiedPush советуют регистрироваться при каждом запуске; заодно спрашиваем
  // разрешение на уведомления (Android 13+).
  unawaited(Notifications.requestPermission().then((_) => PushService.enable(s), onError: (_) {}));
  // FCM рисует уведомление без Flutter. Подготовим аватары недавних чатов
  // после синхронизации, последовательно и только при отсутствии в кеше.
  final warmup = Platform.isAndroid
      ? engine.states
            .where((state) => state == ConnState.live)
            .asyncMap((_) async {
              if (!ref.mounted || await PushPrefs.mode() == PushMode.off || !ref.mounted) return;
              final cache = ref.read(mediaCacheForProvider(s.id));
              final chats = await engine.db.watchChats(s.id).first;
              for (final chat in chats.take(40)) {
                if (!ref.mounted || engine.state != ConnState.live) return;
                if (isChatMuted(chat.mutedUntil, DateTime.now().millisecondsSinceEpoch)) continue;
                await notificationAvatar(cache, chat.avatarMedia ?? chat.peerAvatar);
              }
            })
            .listen((_) {}, onError: (Object _) {})
      : null;
  final incoming = engine.incoming.listen((m) => _notify(ref, s, m));
  final missed = engine.missed.listen((items) => _notifyMissed(ref, s, items));
  final readChats = engine.readChats.listen((chatId) {
    _cancelPendingNotif(s.id, chatId);
    unawaited(Notifications.cancelChat(chatId, server: s.domain, userId: s.userId));
  });
  final joins = engine.joinEvents.listen((e) => _notifyJoin(ref, s, e));
  final security = engine.securityEvents.listen((e) => _notifySecurity(ref, s, e));
  final reports = engine.reportEvents.listen((e) => _notifyReport(ref, s, e));
  // Сеть вернулась — подключаемся сразу, не дожидаясь паузы.
  // На Linux без NetworkManager/DBus источника нет — тогда живём на паузах переподключения.
  final sub = Connectivity().onConnectivityChanged.listen((r) {
    if (!r.contains(ConnectivityResult.none)) engine.reconnectNow(dropSocket: true);
  }, onError: (Object _) {});
  // Сервер снова пускает эту версию («Проверить снова» или порог сняли) — продолжаем синхронизацию.
  void resume() {
    if (engine.outdated && ClientOutdated.of(s.apiBase) == null) engine.retryOutdated();
  }

  ClientOutdated.notifier.addListener(resume);
  ref.onDispose(() {
    ClientOutdated.notifier.removeListener(resume);
    sub.cancel();
    warmup?.cancel();
    incoming.cancel();
    missed.cancel();
    readChats.cancel();
    joins.cancel();
    security.cancel();
    reports.cancel();
    _cancelAccountNotifs(s.id);
    if (_engines[s.id] == engine) _engines.remove(s.id);
    engine.dispose();
  });
  return engine;
});

/// Движок открытого аккаунта.
final engineProvider = Provider<SyncEngine?>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  return id == null ? null : ref.watch(engineForProvider(id));
});

/// Выключен ли звук в чате с учётом бессрочного режима (-1).
bool isChatMuted(int mutedUntil, int nowMs) => mutedUntil == -1 || mutedUntil > nowMs;

/// Непрочитанное в аккаунте — для переключателя аккаунтов.
final unreadForProvider = StreamProvider.autoDispose.family<int, String>(
  (ref, id) => ref
      .watch(databaseProvider)
      .watchChats(id)
      .map(
        (l) => l.fold(0, (n, c) => isChatMuted(c.mutedUntil, DateTime.now().millisecondsSinceEpoch) ? n : n + c.unread),
      ),
);

/// Сумма непрочитанных по всем аккаунтам — для подсказки иконки в трее.
final totalUnreadProvider = Provider<int>((ref) {
  final accounts = ref.watch(sessionsProvider).value?.all ?? const <AccountInfo>[];
  var total = 0;
  for (final a in accounts) {
    total += ref.watch(unreadForProvider(a.id)).value ?? 0;
  }
  return total;
});

/// Приложение на переднем плане (окно в фокусе и не скрыто в системный трей).
bool appInForeground() =>
    !DesktopTray.isHidden &&
    (WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

/// Нужен ли пуш по чату: не показываем для уже прочитанных и заглушённых (кроме @упоминания).
bool shouldShowChatNotification(ChatRow? chat, int chatSeq, {required bool mention, required int nowMs}) {
  if (chat == null) return true;
  if (chat.readUpTo >= chatSeq) return false;
  if (isChatMuted(chat.mutedUntil, nowMs) && !mention) return false;
  return true;
}

String _notificationTitle(ChatRow chat) {
  final title = cleanName(chat.peerName?.isNotEmpty == true ? chat.peerName! : chat.title);
  return title.isEmpty ? 'Burrow' : title;
}

/// После /sync проверяем итоговое состояние: chat.read мог прийти на следующей странице.
Future<void> _notifyMissed(Ref ref, AccountInfo s, List<MissedChat> items) async {
  if (items.length == 1 && items.single.count == 1) return _notify(ref, s, items.single.latest);
  if (ref.read(sessionProvider).value?.id != s.id) {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!ref.mounted) return;
  }
  final chats = await ref.read(databaseProvider).watchChats(s.id).first;
  if (!ref.mounted) return;
  final active = appInForeground() && ref.read(sessionProvider).value?.id == s.id ? engineById(s.id)?.activeChat : null;
  final now = DateTime.now().millisecondsSinceEpoch;
  final byId = {for (final item in items) item.latest.chatId: item};
  final visible = <ChatRow>[];
  var count = 0;
  var mention = false;
  for (final chat in chats) {
    final item = byId[chat.id];
    if (item == null || chat.id == active || chat.unread == 0) continue;
    final mentioned = item.mentionSeq > chat.readUpTo;
    if (!shouldShowChatNotification(chat, item.latest.chatSeq, mention: mentioned, nowMs: now)) continue;
    visible.add(chat);
    mention |= mentioned;
    count += item.count.clamp(1, chat.unread);
  }
  if (visible.isEmpty) return;
  final chat = visible.first;
  final latest = byId[chat.id]!.latest;
  final summary = visible.length > 1;
  final avatar = summary
      ? null
      : await notificationAvatar(ref.read(mediaCacheForProvider(s.id)), chat.avatarMedia ?? chat.peerAvatar);
  if (!ref.mounted) return;
  await Notifications.show(
    chatId: chat.id,
    account: s.id,
    key: summary ? Notifications.summaryKey(s.domain, s.userId) : Notifications.keyFor(chat.id, s.domain, s.userId),
    title: summary ? missedMessagesText(count) : _notificationTitle(chat),
    body: summary ? missedChatsText(visible.map(_notificationTitle).toList()) : missedMessagesText(count),
    summaryChats: summary ? {for (final c in visible) c.id} : const {},
    mention: mention,
    avatar: avatar,
    chatSeq: latest.chatSeq,
    canReply: chat.type != 'channel' || chat.role == 'owner' || chat.role == 'admin',
  );
}

/// Уведомление о новом сообщении, пока приложение свёрнуто, окно не в фокусе, открыт другой чат или пишет второй аккаунт.
Future<void> _notify(Ref ref, AccountInfo s, Message m) async {
  // Подавляем уведомление только когда окно открыто на этом же аккаунте и в этом же чате.
  final other = ref.read(sessionProvider).value?.id != s.id;
  final activeEngine = engineById(s.id);
  if (!other && appInForeground() && activeEngine?.activeChat == m.chatId) {
    final chat = await ref.read(databaseProvider).chatById(s.id, m.chatId);
    if (chat == null || !ref.mounted) return;
    await ChatSound.instance.incoming(
      muted: isChatMuted(chat.mutedUntil, DateTime.now().millisecondsSinceEpoch),
      stillActive: () =>
          ref.mounted &&
          appInForeground() &&
          ref.read(sessionProvider).value?.id == s.id &&
          engineById(s.id)?.activeChat == m.chatId,
    );
    return;
  }
  final db = ref.read(databaseProvider);
  final chat = await db.chatById(s.id, m.chatId);
  if (!ref.mounted) return;
  final mention = m.content.entities.any((e) => e.type == 'mention' && e.userId == s.userId);
  if (!shouldShowChatNotification(chat, m.chatSeq, mention: mention, nowMs: DateTime.now().millisecondsSinceEpoch)) {
    return;
  }
  Future<void> show(Message msg, bool hasMention) async {
    if (!ref.mounted) return;
    final fresh = await db.chatById(s.id, msg.chatId);
    if (!ref.mounted || fresh == null) return;
    if (fresh.readUpTo >= msg.chatSeq) return;
    if (isChatMuted(fresh.mutedUntil, DateTime.now().millisecondsSinceEpoch) && !hasMention) return;
    final title = _notificationTitle(personalChat(fresh, ref.read(personalForProvider(s.id)).value ?? const {}));
    final preview = await PushPrefs.preview();
    final text = preview ? SyncEngine.previewOf(msg.content, msg.attachments) : 'Новое сообщение';
    // В канале пишет сам канал: имя автора не нужно.
    final group = fresh.type == 'group';
    String? senderAvatar;
    var who = msg.sender.split(':').first.replaceFirst('@', '');
    if (group) {
      for (final member in await db.knownMembers(s.id, msg.chatId)) {
        if (member.user.id == msg.senderId) {
          who = member.user.title;
          senderAvatar = member.user.avatarMedia;
          break;
        }
      }
    }
    if (!ref.mounted) return;
    final avatar = await notificationAvatar(
      ref.read(mediaCacheForProvider(s.id)),
      group ? fresh.avatarMedia : fresh.peerAvatar ?? fresh.avatarMedia,
      fallback: senderAvatar,
    );
    if (!ref.mounted) return;
    await Notifications.show(
      avatar: avatar,
      chatId: msg.chatId,
      account: s.id,
      key: Notifications.keyFor(msg.chatId, s.domain, s.userId),
      title: title,
      groupSender: group && preview ? who : null,
      body: group && preview ? '$who: $text' : text,
      mention: hasMention,
      chatSeq: msg.chatSeq,
      canReply: fresh.type != 'channel' || fresh.role == 'owner' || fresh.role == 'admin',
    );
  }

  if (!other) {
    await show(m, mention);
    return;
  }
  // Второй аккаунт может быть прямо сейчас открыт на компьютере: даём 1.5 с на
  // приход chat.read от ПК, не сбрасывая уже идущий таймер при потоке сообщений.
  final key = (s.id, m.chatId);
  final existing = _pendingNotifs[key];
  if (existing != null) {
    existing.latest = m;
    existing.mention = existing.mention || mention;
    return;
  }
  _pendingNotifs[key] = _PendingNotif(
    Timer(const Duration(milliseconds: 1500), () {
      final entry = _pendingNotifs.remove(key);
      if (entry == null || !ref.mounted) return;
      if (appInForeground() &&
          ref.read(sessionProvider).value?.id == s.id &&
          engineById(s.id)?.activeChat == entry.latest.chatId) {
        return;
      }
      unawaited(show(entry.latest, entry.mention));
    }),
    m,
    mention,
  );
}

/// Заявки: админу — «Новая заявка в «…»» (нажатие открывает список заявок),
/// заявителю — отказ. Показываем и при открытом приложении: значок заявок виден
/// только в информации о группе, иначе заявку не заметить.
Future<void> _notifyJoin(Ref ref, AccountInfo s, JoinEvent e) async {
  final chat = await ref.read(databaseProvider).chatById(s.id, e.chatId);
  final key = Notifications.requestsKey(e.chatId, s.domain, s.userId);
  switch (e.kind) {
    case JoinEventKind.request:
      final title = cleanName(chat?.title ?? '');
      await Notifications.showJoin(
        chatId: e.chatId,
        account: s.id,
        key: key,
        title: title.isEmpty ? 'Новая заявка на вступление' : 'Новая заявка в «$title»',
        body: e.user == null ? 'Откройте, чтобы одобрить или отклонить' : '${e.user!.title} хочет вступить',
        requests: true,
      );
    case JoinEventKind.declined:
      // Чата у заявителя нет в базе — названия может не быть.
      final title = cleanName(chat?.title ?? '');
      await Notifications.showJoin(
        chatId: e.chatId,
        account: s.id,
        key: key,
        title: 'Burrow',
        body: title.isEmpty ? 'Заявку на вступление отклонили' : 'Заявку в «$title» отклонили',
      );
  }
}

/// Тревога о безопасности: системное уведомление (тот же номер, что у пуша `security`,
/// поэтому пуш и событие не дублируются) и плашка в списке чатов до нажатия «Понятно».
/// Старое (больше суток) не показываем: о нём уже сообщил пуш.
Future<void> _notifySecurity(Ref ref, AccountInfo s, SecurityEvent e) async {
  // Защиту выключили — настройки должны показать это сразу.
  if (e.reason == 'two_factor_disabled_by_admin') ref.invalidate(meProvider);
  final age = DateTime.now().millisecondsSinceEpoch - e.at;
  if (age > const Duration(days: 1).inMilliseconds) return;
  ref.read(securityAlertsProvider.notifier).add(s.id, e);
  await Notifications.showSecurity(key: Notifications.securityKey(s.domain, s.userId), body: e.title);
}

/// Непрочитанные тревоги о безопасности по аккаунтам (только в памяти).
class SecurityAlerts extends Notifier<Map<String, SecurityEvent>> {
  @override
  Map<String, SecurityEvent> build() => const {};

  void add(String accountId, SecurityEvent e) => state = {...state, accountId: e};

  void dismiss(String accountId) => state = {...state}..remove(accountId);
}

final securityAlertsProvider = NotifierProvider<SecurityAlerts, Map<String, SecurityEvent>>(SecurityAlerts.new);

Future<void> _notifyReport(Ref ref, AccountInfo s, ReportEvent e) async {
  if (e.kind != ReportEventKind.added || !e.live) return;
  final showPreview = await PushPrefs.preview();
  final title = showPreview && e.title.isNotEmpty ? 'Жалоба: ${e.title}' : 'Новая жалоба';
  final bodyParts = [
    if (showPreview && e.reason.isNotEmpty) ReportReason.byCode(e.reason).title,
    if (showPreview && e.reporterName.isNotEmpty) 'от ${e.reporterName}',
  ];
  await Notifications.showReport(
    reportId: e.reportId,
    account: s.id,
    key: Notifications.reportKey(e.reportId, s.domain, s.userId),
    title: title,
    body: bodyParts.isEmpty ? 'Откройте раздел жалоб для проверки' : bodyParts.join(' · '),
  );
}

/// Число открытых жалоб для администратора сервера открытого аккаунта.
final openReportsCountProvider = StreamProvider<int>((ref) {
  final isAdmin = ref.watch(meProvider.select((m) => m.value?.isAdmin ?? false));
  final api = ref.watch(apiProvider);
  final engine = ref.watch(engineProvider);
  final supported = ref.watch(activeSupportsProvider(ServerFeatures.reports));
  if (!isAdmin || api == null || engine == null || !supported) {
    return Stream<int>.value(0);
  }
  final controller = StreamController<int>();
  var last = engine.openReportsCount ?? 0;
  var liveUpdated = false;
  var disposed = false;

  void emit(int count) {
    if (disposed || controller.isClosed || count == last) return;
    last = count;
    controller.add(count);
  }

  controller.add(last);
  final subEvents = engine.reportEvents.listen((ev) {
    liveUpdated = true;
    emit(ev.openCount);
  });
  final subCounts = engine.reportCountChanges.listen((count) {
    liveUpdated = true;
    emit(count);
  });

  unawaited(() async {
    try {
      final page = await api.adminReports(status: 'open', limit: 1);
      if (disposed || liveUpdated) return;
      engine.setOpenReportsCount(page.openCount);
      emit(page.openCount);
    } catch (_) {}
  }());

  ref.onDispose(() {
    disposed = true;
    unawaited(subEvents.cancel());
    unawaited(subCounts.cancel());
    unawaited(controller.close());
  });
  return controller.stream;
});

/// Тревога открытого аккаунта (плашка в списке чатов).
final activeSecurityAlertProvider = Provider<SecurityEvent?>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  return id == null ? null : ref.watch(securityAlertsProvider)[id];
});

final connStateProvider = StreamProvider<ConnState>((ref) {
  final e = ref.watch(engineProvider);
  if (e == null) return Stream.value(ConnState.disconnected);
  return e.states;
});

typedef PersonalMap = Map<String, PersonalUser>;

final personalForProvider = StreamProvider.family<PersonalMap, String>((ref, id) async* {
  final account = ref.watch(accountProvider(id));
  final api = ref.watch(apiForProvider(id));
  if (account == null || api == null) {
    yield const {};
    return;
  }
  final features = ref.watch(serverFeaturesProvider(id));
  final db = ref.watch(databaseProvider);
  final cached = await db.personalCache(id, account.userId);
  if (!ref.mounted) return;
  if (cached != null) yield {for (final p in cached) p.id: p};
  if (features.value?.has(ServerFeatures.personalPrivacy) != true) return;
  final people = await api.personalUsers();
  if (!ref.mounted) return;
  await db.cachePersonal(id, account.userId, people);
  yield {for (final p in people) p.id: p};
});

final personalProvider = Provider<PersonalMap>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  return id == null ? const {} : ref.watch(personalForProvider(id)).value ?? const {};
});
ChatRow personalChat(ChatRow c, PersonalMap people) {
  final name = people[c.peerId]?.nickname;
  return c.type == 'direct' && name != null && name.isNotEmpty ? c.copyWith(peerName: Value(name)) : c;
}

final chatsProvider = StreamProvider<List<ChatRow>>((ref) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const []);
  final people = ref.watch(personalProvider);
  return ref.watch(databaseProvider).watchChats(s.id).map((rows) => [for (final c in rows) personalChat(c, people)]);
});

/// Черновики: чат → недописанный текст.
final draftsProvider = StreamProvider<Map<String, String>>((ref) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const {});
  return ref.watch(databaseProvider).watchDrafts(s.id);
});

final chatProvider = StreamProvider.family<ChatRow?, String>((ref, chatId) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(null);
  final people = ref.watch(personalProvider);
  return ref.watch(databaseProvider).watchChat(s.id, chatId).map((c) => c == null ? null : personalChat(c, people));
});

/// Последние [limit] сообщений чата: лента не читается целиком, а растёт при прокрутке вверх.
final messagesProvider = StreamProvider.autoDispose.family<List<MessageRow>, (String, int)>((ref, key) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const []);
  return ref.watch(databaseProvider).watchMessages(s.id, key.$1, limit: key.$2);
});

/// Идентификаторы удалённых сообщений чата для отображения «Сообщение удалено» в цитатах.
final deletedMessageIdsProvider = StreamProvider.autoDispose.family<Set<String>, String>((ref, chatId) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const {});
  return ref.watch(databaseProvider).watchDeletedMessageIds(s.id, chatId);
});

/// «В сети» пользователя: из событий presence (и снимка при подключении).
final presenceProvider = StreamProvider.autoDispose.family<PresenceInfo?, String>((ref, userId) async* {
  final e = ref.watch(engineProvider);
  if (e == null) {
    yield null;
    return;
  }
  yield e.presence[userId];
  await for (final id in e.presenceChanges) {
    if (id == userId) yield e.presence[userId];
  }
});

/// Свой профиль (имя, «о себе», аватарка, приватность). Для экрана настроек.
/// Сначала сохранённый (работает без сети), затем свежий с сервера.
final meProvider = StreamProvider<User?>((ref) async* {
  final api = ref.watch(apiProvider);
  final s = ref.watch(sessionProvider).value;
  if (api == null || s == null) {
    yield null;
    return;
  }
  final db = ref.watch(databaseProvider);
  final cached = await db.knownUser(s.id, s.userId);
  if (cached != null) yield cached;
  try {
    final me = await api.me();
    await db.saveUsers(s.id, [me]);
    yield me;
  } on ApiException {
    if (cached == null) rethrow;
  }
});

/// Участники чата (user_id → участник): имена и аватарки в ленте, реакции, экран группы.
/// Сначала последний известный состав из базы (без сети тоже), затем свежий с сервера.
final membersProvider = StreamProvider.autoDispose.family<Map<String, Member>, String>((ref, chatId) async* {
  final api = ref.watch(apiProvider);
  final s = ref.watch(sessionProvider).value;
  if (api == null || s == null) {
    yield const {};
    return;
  }
  final db = ref.watch(databaseProvider);
  final sub = ref.watch(engineProvider)?.memberChanges.where((id) => id == chatId).listen((_) => ref.invalidateSelf());
  ref.onDispose(() => sub?.cancel());
  final cached = await db.knownMembers(s.id, chatId);
  if (cached.isNotEmpty) yield {for (final m in cached) m.user.id: m};
  try {
    final list = await api.memberList(chatId);
    await db.replaceMembers(s.id, chatId, list);
    yield {for (final m in list) m.user.id: m};
  } on ApiException {
    if (cached.isEmpty) rethrow;
  }
});

/// Имена участников группы (user_id → имя) для подписи над чужими сообщениями.
final memberNamesProvider = Provider.autoDispose.family<Map<String, String>, String>((ref, chatId) {
  final m = ref.watch(membersProvider(chatId)).value ?? const {};
  final people = ref.watch(personalProvider);
  return {
    for (final e in m.entries)
      e.key: people[e.key]?.nickname.isNotEmpty == true ? people[e.key]!.nickname : e.value.user.title,
  };
});

// ───────────── Доступ к чатам, заявки на вступление ─────────────

/// Чат с сервера целиком (публичное имя и способ вступления в базе не хранятся).
final chatInfoProvider = FutureProvider.autoDispose.family<Chat, String>((ref, chatId) async {
  final api = ref.watch(apiProvider);
  if (api == null) throw ApiException.network();
  return api.chat(chatId);
});

/// Сколько заявок ждёт решения в чате (для значка). Сначала то, что знает движок,
/// затем список с сервера; дальше — живые события chat.join_request*.
/// Только для админов: остальным сервер список не отдаст.
final joinRequestCountProvider = StreamProvider.autoDispose.family<int, String>((ref, chatId) async* {
  final e = ref.watch(engineProvider);
  final api = ref.watch(apiProvider);
  if (e == null || api == null) {
    yield 0;
    return;
  }
  final known = e.pendingRequests(chatId);
  if (known != null) yield known;
  try {
    e.setPendingRequests(chatId, [for (final r in await api.joinRequests(chatId)) r.user.id]);
  } catch (_) {
    // Не админ или нет сети — остаётся то, что пришло событиями.
  }
  yield e.pendingRequests(chatId) ?? 0;
  await for (final id in e.requestChanges) {
    if (id == chatId) yield e.pendingRequests(chatId) ?? 0;
  }
});

/// Тема: тёмная по умолчанию, выбор хранится в файле в папке данных приложения.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    unawaited(_load());
    return ThemeMode.dark;
  }

  Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}/theme');

  Future<void> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final name = (await f.readAsString()).trim();
      state = ThemeMode.values.firstWhere((m) => m.name == name, orElse: () => state);
    } catch (e) {
      debugPrint('theme: $e'); // нет папки данных (тесты) — остаётся тема по умолчанию
    }
  }

  void set(ThemeMode m) {
    state = m;
    unawaited(() async {
      try {
        await (await _file()).writeAsString(m.name);
      } catch (e) {
        debugPrint('theme: $e');
      }
    }());
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);
