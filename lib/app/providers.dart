import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/api/api_client.dart';
import '../core/api/models.dart';
import '../core/auth/session_store.dart';
import '../core/db/database.dart';
import '../core/media/media_cache.dart';
import '../core/push/notifications.dart';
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

class SessionNotifier extends AsyncNotifier<AccountInfo?> {
  @override
  Future<AccountInfo?> build() => ref.read(sessionStoreProvider).load();

  Future<void> login(ServerInfo server, String username, String password) async {
    final res = await ApiClient(apiBase: server.api).login(username, password, device: _device, platform: _platform);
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
    await ref
        .read(databaseProvider)
        .into(ref.read(databaseProvider).accounts)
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
    await ref.read(sessionStoreProvider).save(acc);
    state = AsyncData(acc);
  }

  /// Выход: сообщаем серверу (если получится) и забываем токен.
  Future<void> logout() async {
    // Не через apiProvider: он сам зависит от этого провайдера.
    final s = state.value;
    if (s != null) {
      try {
        await ApiClient(apiBase: s.apiBase, token: s.token).logout();
      } catch (e) {
        // Сервер недоступен — сессия всё равно забывается локально, на сервере она истечёт.
        debugPrint('logout: $e');
      }
    }
    await forget();
  }

  /// Сеанс завершён на сервере (код 4001) или выход: забываем токен и стираем
  /// с устройства переписку этого аккаунта.
  Future<void> forget() async {
    final s = state.value;
    // Движок остановить до очистки базы, иначе он допишет туда свежие события.
    if (s != null) await _engines[s.id]?.stop();
    await PushService.disable();
    await ref.read(sessionStoreProvider).clear();
    state = const AsyncData(null);
    if (s != null) {
      try {
        await ref.read(databaseProvider).wipeAccount(s.id);
        await MediaCache.wipe(s.id);
      } catch (e) {
        debugPrint('wipe: $e');
      }
    }
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, AccountInfo?>(SessionNotifier.new);

final apiProvider = Provider<ApiClient?>((ref) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return null;
  return ApiClient(apiBase: s.apiBase, token: s.token);
});

/// Скачанные вложения текущего аккаунта.
final mediaCacheProvider = Provider<MediaCache?>((ref) {
  final s = ref.watch(sessionProvider).value;
  final api = ref.watch(apiProvider);
  if (s == null || api == null) return null;
  return MediaCache(api, s.id);
});

/// Запущенные движки по id аккаунта. SessionNotifier останавливает движок через
/// этот реестр: обратиться к engineProvider он не может — тот сам зависит от сессии.
final _engines = <String, SyncEngine>{};

final engineProvider = Provider<SyncEngine?>((ref) {
  final s = ref.watch(sessionProvider).value;
  final api = ref.watch(apiProvider);
  if (s == null || api == null) return null;
  final engine = SyncEngine(
    db: ref.watch(databaseProvider),
    api: api,
    account: s,
    onSessionRevoked: () => ref.read(sessionProvider.notifier).forget(),
  )..start();
  _engines[s.id] = engine;
  // И Google, и UnifiedPush советуют регистрироваться при каждом запуске; заодно спрашиваем
  // разрешение на уведомления (Android 13+).
  unawaited(Notifications.requestPermission().then((_) => PushService.enable(api), onError: (_) {}));
  final incoming = engine.incoming.listen((m) => _notify(ref, s, m));
  // Сеть вернулась — подключаемся сразу, не дожидаясь паузы.
  // На Linux без NetworkManager/DBus источника нет — тогда живём на паузах переподключения.
  final sub = Connectivity().onConnectivityChanged.listen((r) {
    if (!r.contains(ConnectivityResult.none)) engine.reconnectNow(dropSocket: true);
  }, onError: (Object _) {});
  ref.onDispose(() {
    sub.cancel();
    incoming.cancel();
    if (_engines[s.id] == engine) _engines.remove(s.id);
    engine.dispose();
  });
  return engine;
});

/// Приложение на переднем плане (окно в фокусе).
bool appInForeground() =>
    WidgetsBinding.instance.lifecycleState == null ||
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

/// Уведомление о новом сообщении, пока приложение свёрнуто или окно не в фокусе.
/// Когда приложение перед глазами, хватает счётчиков в списке чатов.
Future<void> _notify(Ref ref, AccountInfo s, Message m) async {
  if (appInForeground()) return;
  final db = ref.read(databaseProvider);
  final chat = await db.watchChat(s.id, m.chatId).first;
  final title = cleanName(chat?.peerName?.isNotEmpty == true ? chat!.peerName! : (chat?.title ?? ''));
  final mention = m.content.entities.any((e) => e.type == 'mention' && e.userId == s.userId);
  final text = SyncEngine.previewOf(m.content, m.attachments);
  final group = chat != null && (chat.type == 'group' || chat.type == 'channel');
  await Notifications.show(
    chatId: m.chatId,
    title: title.isEmpty ? 'Burrow' : title,
    body: group ? '${m.sender.split(':').first.replaceFirst('@', '')}: $text' : text,
    mention: mention,
  );
}

final connStateProvider = StreamProvider<ConnState>((ref) {
  final e = ref.watch(engineProvider);
  if (e == null) return Stream.value(ConnState.disconnected);
  return e.states;
});

final chatsProvider = StreamProvider<List<ChatRow>>((ref) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const []);
  return ref.watch(databaseProvider).watchChats(s.id);
});

final chatProvider = StreamProvider.family<ChatRow?, String>((ref, chatId) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(null);
  return ref.watch(databaseProvider).watchChat(s.id, chatId);
});

final messagesProvider = StreamProvider.family<List<MessageRow>, String>((ref, chatId) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const []);
  return ref.watch(databaseProvider).watchMessages(s.id, chatId);
});

/// Свой профиль (имя, «о себе»). Для экрана настроек.
final meProvider = FutureProvider<User?>((ref) async {
  final api = ref.watch(apiProvider);
  return api?.me();
});

/// Имена участников группы (user_id → имя) для подписи над чужими сообщениями.
/// Не в локальной базе: при ошибке сети подпись откатывается к адресу.
final memberNamesProvider = FutureProvider.family<Map<String, String>, String>((ref, chatId) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const {};
  final users = await api.members(chatId, limit: 200);
  return {for (final u in users) u.id: u.title};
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
