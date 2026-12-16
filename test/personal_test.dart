import 'package:burrow/app/providers.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/profile/personal.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const person = PersonalUser(id: 'peer', username: 'bob', displayName: 'Борис', nickname: 'Боря', blocked: true);
const _acc = AccountInfo(
  id: 'me:test.local',
  userId: 'u-me',
  username: 'me',
  domain: 'test.local',
  apiBase: 'http://localhost/api/v1',
  token: 'tok',
  deviceId: 'dev-1',
);

class _Api extends ApiClient {
  _Api() : super(apiBase: _acc.apiBase);
  String? changed;
  @override
  Future<void> setPersonal(String id, {String? nickname, bool? blocked}) async {
    changed = '$id/$nickname/$blocked';
  }

  @override
  Future<void> setPrivacy(String key, String value) async {
    changed = '$key/$value';
  }
}

void main() {
  testWidgets('Личное имя меняется и сбрасывается без изменения профиля и блокировки', (t) async {
    final api = _Api();
    final peer = User(id: 'peer', username: 'bob', address: '@bob:test.local', displayName: 'Борис');
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWithValue(const AsyncData(_acc)),
          apiForProvider.overrideWith((ref, id) => api),
        ],
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => editNickname(context, ref, peer, 'Боря'),
                child: const Text('Редактировать'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Редактировать'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '  Друг  ');
    await t.tap(find.text('Сохранить'));
    await t.pumpAndSettle();
    expect(api.changed, 'peer/Друг/null');
    expect(peer.title, 'Борис');
    await t.tap(find.text('Редактировать'));
    await t.pumpAndSettle();
    await t.tap(find.text('Сбросить'));
    await t.pumpAndSettle();
    expect(api.changed, 'peer//null');
  });

  test('Кэш личных имён изолирован и удаляется при выходе', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: _acc.id,
            userId: _acc.userId,
            username: _acc.username,
            domain: _acc.domain,
            apiBase: _acc.apiBase,
          ),
        );
    await db.cachePersonal(_acc.id, _acc.userId, [person]);
    expect((await db.personalCache(_acc.id, _acc.userId))!.single.title, 'Боря');
    expect(await db.personalCache(_acc.id, 'other'), isNull);
    await db.wipeAccount(_acc.id);
    expect(await db.personalCache(_acc.id, _acc.userId), isNull);
  });
  testWidgets('Приватность, список и подтверждение разблокировки', (t) async {
    final api = _Api();
    final me = User(
      id: _acc.userId,
      username: 'me',
      address: '@me:test.local',
      displayName: 'Я',
      privacy: const Privacy(),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWithValue(const AsyncData(_acc)),
          apiProvider.overrideWithValue(api),
          apiForProvider.overrideWith((ref, id) => api),
          personalForProvider.overrideWith((ref, id) => Stream.value(const {'peer': person})),
          meProvider.overrideWith((ref) => Stream.value(me)),
        ],
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: const Scaffold(body: SingleChildScrollView(child: PrivacyPanel())),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Кто может мне писать'));
    await t.pumpAndSettle();
    await t.tap(find.text('Только те, кому я писал'));
    await t.pumpAndSettle();
    expect(api.changed, 'messages/replies');
    await t.tap(find.text('Заблокированные пользователи'));
    await t.pumpAndSettle();
    expect(find.text('Боря'), findsOneWidget);
    expect(find.text('@bob'), findsOneWidget);
    await t.tap(find.text('Разблокировать'));
    await t.pumpAndSettle();
    expect(api.changed, 'messages/replies');
    await t.tap(find.text('Разблокировать').last);
    await t.pumpAndSettle();
    expect(api.changed, 'peer/null/false');
  });
}
