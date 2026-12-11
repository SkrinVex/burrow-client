import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

User _u(String id, String name, {String display = ''}) =>
    User(id: id, username: name, address: '@$name:example.com', displayName: display);

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('профиль находится без сети по адресу, имени и id', () async {
    await db.saveUsers('a', [_u('u1', 'alice', display: 'Алиса')]);
    for (final key in ['@alice:example.com', '@alice', 'alice', 'u1']) {
      expect((await db.knownUser('a', key))?.displayName, 'Алиса', reason: key);
    }
    expect(await db.knownUser('b', 'alice'), isNull, reason: 'чужой аккаунт на устройстве');
    expect(await db.knownUser('a', 'bob'), isNull);
  });

  test('состав чата сохраняется и заменяется', () async {
    await db.replaceMembers('a', 'g1', [
      Member(user: _u('u1', 'alice'), role: 'owner'),
      Member(user: _u('u2', 'bob'), role: 'member'),
    ]);
    var m = await db.knownMembers('a', 'g1');
    expect(m.map((e) => e.user.username), containsAll(['alice', 'bob']));
    await db.replaceMembers('a', 'g1', [Member(user: _u('u1', 'alice'), role: 'owner')]);
    m = await db.knownMembers('a', 'g1');
    expect(m.single.role, 'owner');
    await db.wipeAccount('a');
    expect(await db.knownMembers('a', 'g1'), isEmpty);
    expect(await db.knownUser('a', 'alice'), isNull);
  });
}
