import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import '../core/api/models.dart';
import '../core/auth/session_store.dart';
import '../core/db/database.dart';
import '../core/sync/sync_engine.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final sessionStoreProvider = Provider<SessionStore>((ref) => SessionStore());

String get _platform => Platform.operatingSystem;
String get _device => 'Burrow на ${Platform.localHostname}';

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

  /// Сеанс завершён на сервере (код 4001) — только локально.
  Future<void> forget() async {
    await ref.read(sessionStoreProvider).clear();
    state = const AsyncData(null);
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, AccountInfo?>(SessionNotifier.new);

final apiProvider = Provider<ApiClient?>((ref) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return null;
  return ApiClient(apiBase: s.apiBase, token: s.token);
});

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
  // Сеть вернулась — подключаемся сразу, не дожидаясь паузы.
  // На Linux без NetworkManager/DBus источника нет — тогда живём на паузах переподключения.
  final sub = Connectivity().onConnectivityChanged.listen((r) {
    if (!r.contains(ConnectivityResult.none)) engine.reconnectNow();
  }, onError: (Object _) {});
  ref.onDispose(() {
    sub.cancel();
    engine.dispose();
  });
  return engine;
});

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

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.dark; // тёмная по умолчанию

  void set(ThemeMode m) => state = m;
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);
