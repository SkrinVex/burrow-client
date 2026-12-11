import 'dart:convert';

import 'package:burrow/app/providers.dart';
import 'package:burrow/core/auth/session_store.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore extends SessionStore {
  Sessions value = Sessions.empty;

  @override
  Future<Sessions> loadAll() async => value;

  @override
  Future<void> saveAll(Sessions s) async => value = s;
}

AccountInfo _acc(String name, String domain, String userId) => AccountInfo(
  id: '$name:$domain',
  userId: userId,
  username: name,
  domain: domain,
  // Порт 9 никто не слушает: сервер «недоступен».
  apiBase: 'http://127.0.0.1:9/api/v1',
  token: 'bw_$name',
  deviceId: 'd-$name',
);

Future<void> _addRow(AppDatabase db, AccountInfo a) => db
    .into(db.accounts)
    .insert(AccountsCompanion.insert(id: a.id, userId: a.userId, username: a.username, domain: a.domain, apiBase: ''));

void main() {
  final alice = _acc('alice', 'one.local', 'u1');
  final bob = _acc('bob', 'two.local', 'u2');

  test('несколько аккаунтов: переключение и выход по одному', () async {
    final store = _MemoryStore()..value = Sessions([alice, bob], alice.id);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _addRow(db, alice);
    await _addRow(db, bob);
    final container = ProviderContainer(
      overrides: [sessionStoreProvider.overrideWithValue(store), databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect((await container.read(sessionsProvider.future)).all, hasLength(2));
    expect(container.read(sessionProvider).value?.id, alice.id);
    final aliceApi = container.read(apiProvider);
    expect(aliceApi, isNotNull);

    await container.read(sessionsProvider.notifier).switchTo(bob.id);
    expect(container.read(sessionProvider).value?.id, bob.id);
    expect(store.value.activeId, bob.id, reason: 'выбор запомнен');
    expect(container.read(apiForProvider(alice.id)), same(aliceApi), reason: 'клиент другого аккаунта не пересоздан');

    // Выход из открытого аккаунта (сервер недоступен) — открывается оставшийся.
    await container.read(sessionsProvider.notifier).logout();
    expect(container.read(sessionProvider).value?.id, alice.id);
    expect(store.value.all.map((a) => a.id), [alice.id]);
    expect((await db.select(db.accounts).get()).map((r) => r.id), [alice.id], reason: 'стёрт только выбывший');

    await container.read(sessionsProvider.notifier).logout();
    expect(container.read(sessionProvider).value, isNull);
    expect(container.read(apiProvider), isNull);
    expect(store.value.all, isEmpty);
    expect(await db.select(db.accounts).get(), isEmpty);
  });

  test('выход из неоткрытого аккаунта не меняет открытый', () async {
    final store = _MemoryStore()..value = Sessions([alice, bob], alice.id);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [sessionStoreProvider.overrideWithValue(store), databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await container.read(sessionsProvider.future);
    final before = container.read(sessionProvider).value;
    await container.read(sessionsProvider.notifier).forget(bob.id);
    expect(container.read(sessionProvider).value, same(before));
    expect(store.value.activeId, alice.id);
  });

  test('пуш находит свой аккаунт по серверу и получателю', () {
    final carol = _acc('carol', 'one.local', 'u3');
    final s = Sessions([alice, bob, carol], bob.id);
    expect(s.forPush('one.local', 'u3')?.id, carol.id);
    expect(s.forPush('one.local', 'u1')?.id, alice.id);
    expect(s.forPush('one.local', 'u9'), isNull, reason: 'получатель, которого здесь нет');
    expect(s.forPush('one.local', '')?.id, alice.id, reason: 'старый сервер без получателя');
    expect(s.forPush('three.local', ''), isNull);
  });

  test('единственный аккаунт из старой версии переезжает в список', () async {
    FlutterSecureStorage.setMockInitialValues({
      'burrow.active_account': jsonEncode({
        'id': alice.id,
        'user_id': alice.userId,
        'username': alice.username,
        'domain': alice.domain,
        'api': alice.apiBase,
        'token': alice.token,
        'device_id': alice.deviceId,
      }),
    });
    final store = SessionStore();
    final s = await store.loadAll();
    expect(s.all.single.token, alice.token);
    expect(s.active?.id, alice.id);
    expect(await const FlutterSecureStorage().read(key: 'burrow.active_account'), isNull);
    expect((await store.loadAll()).all.single.id, alice.id, reason: 'второй раз читается из нового места');
  });
}
