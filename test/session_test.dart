import 'package:burrow/app/providers.dart';
import 'package:burrow/core/auth/session_store.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore extends SessionStore {
  AccountInfo? value;

  @override
  Future<AccountInfo?> load() async => value;

  @override
  Future<void> save(AccountInfo a) async => value = a;

  @override
  Future<void> clear() async => value = null;
}

void main() {
  test('выход забывает сессию, даже если сервер недоступен', () async {
    final store = _MemoryStore()
      ..value = const AccountInfo(
        id: 'alice:test.local',
        userId: 'u1',
        username: 'alice',
        domain: 'test.local',
        apiBase: 'http://127.0.0.1:9/api/v1',
        token: 'bw_test',
        deviceId: 'd1',
      );
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: 'alice:test.local',
            userId: 'u1',
            username: 'alice',
            domain: 'test.local',
            apiBase: '',
          ),
        );
    final container = ProviderContainer(
      overrides: [sessionStoreProvider.overrideWithValue(store), databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect(await container.read(sessionProvider.future), isNotNull);
    expect(container.read(apiProvider), isNotNull);

    await container.read(sessionProvider.notifier).logout();

    expect(container.read(sessionProvider).value, isNull);
    expect(container.read(apiProvider), isNull);
    expect(store.value, isNull);
    expect(await db.select(db.accounts).get(), isEmpty, reason: 'данные аккаунта стёрты');
  });
}
