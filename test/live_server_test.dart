// Сквозной тест против настоящего сервера Burrow. Запускается, только если задан
// BURROW_TEST_SERVER (адрес) и BURROW_TEST_INVITES (два инвайта через запятую):
//   burrow invite create … ; BURROW_TEST_SERVER=http://127.0.0.1:8080 BURROW_TEST_INVITES=a,b flutter test test/live_server_test.dart
import 'dart:io';
import 'dart:math';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final server = Platform.environment['BURROW_TEST_SERVER'];
  final invites = Platform.environment['BURROW_TEST_INVITES']?.split(',');

  test('два клиента переписываются через настоящий сервер', () async {
    final info = await ApiClient.discover(server!);
    final suffix = Random().nextInt(1 << 20);

    Future<(SyncEngine, AppDatabase, AccountInfo)> client(String name, String invite) async {
      final res = await ApiClient(apiBase: info.api)
          .register(username: '$name$suffix', password: 'password123', invite: invite);
      final acc = AccountInfo(
        id: '${res.user.username}@${info.server}',
        userId: res.user.id,
        username: res.user.username,
        domain: info.server,
        apiBase: info.api,
        token: res.token,
        deviceId: res.deviceId,
      );
      final db = AppDatabase(NativeDatabase.memory());
      await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              id: acc.id,
              userId: acc.userId,
              username: acc.username,
              domain: acc.domain,
              apiBase: acc.apiBase,
            ),
          );
      final engine = SyncEngine(
        db: db,
        api: ApiClient(apiBase: info.api, token: acc.token),
        account: acc,
      )..start();
      return (engine, db, acc);
    }

    final (alice, aliceDb, aliceAcc) = await client('alice', invites![0]);
    final (bob, bobDb, bobAcc) = await client('bob', invites[1]);
    Future<void> live(SyncEngine e) async {
      if (e.state == ConnState.live) return;
      await e.states.firstWhere((s) => s == ConnState.live).timeout(const Duration(seconds: 5));
    }

    await live(alice);
    await live(bob);

    final chat = await ApiClient(apiBase: info.api, token: aliceAcc.token).openDirect(bobAcc.username);
    await alice.sendText(chat.id, 'привет, @${bobAcc.username}!');

    // У Боба сообщение приходит по WebSocket, с упоминанием и счётчиком «@».
    final row = await bobDb
        .watchMessages(bobAcc.id, chat.id)
        .firstWhere((l) => l.isNotEmpty)
        .timeout(const Duration(seconds: 5));
    expect(row.single.content, contains('"user_id":"${bobAcc.userId}"'));
    final bobChat = await bobDb.watchChat(bobAcc.id, chat.id).firstWhere((c) => c != null && c.unreadMentions == 1);
    expect(bobChat!.unread, 1);

    // Боб прочитал — у Алисы ✓✓, и у неё одно сообщение, а не два (ответ на POST + эхо).
    await bob.markRead(chat.id, 1);
    final aliceChat = await aliceDb
        .watchChat(aliceAcc.id, chat.id)
        .firstWhere((c) => c != null && c.peerReadUpTo >= 1)
        .timeout(const Duration(seconds: 5));
    expect(aliceChat, isNotNull);
    expect(await aliceDb.select(aliceDb.messages).get(), hasLength(1));
    expect((await aliceDb.select(aliceDb.messages).getSingle()).status, MsgStatus.sent);

    final a = ApiClient(apiBase: info.api, token: aliceAcc.token);
    final b = ApiClient(apiBase: info.api, token: bobAcc.token);
    if (await b.supports('message_search')) {
      final page = await b.searchMessages(chat.id, 'ПРИВЕТ');
      expect(page.hits.single.id, row.single.id);
      expect(page.hits.single.text, 'привет, @${bobAcc.username}!');
      final context = await b.historyAround(chat.id, page.hits.single.id);
      expect(context.single.id, row.single.id);
    }
    if (await a.supports('qr_login')) {
      final next = ApiClient(apiBase: info.api);
      final challenge = await next.startQR('linux');
      expect(await next.pollQR(challenge), isNull);
      final preview = await a.inspectQR(challenge.scan);
      expect(preview.device, 'Linux');
      expect(preview.check, challenge.check);
      await a.approveQR(challenge.scan, preview.check);
      final login = await next.pollQR(challenge);
      expect(login!.user.id, aliceAcc.userId);
      expect(login.token, isNot(aliceAcc.token));
      await ApiClient(apiBase: info.api, token: login.token).logout();
    }
    if (await a.supports('personal_privacy')) {
      await a.setPersonal(bobAcc.userId, nickname: 'Друг', blocked: true);
      expect((await a.personalUsers()).single.title, 'Друг');
      expect(await b.personalUsers(), isEmpty);
      await a.setPersonal(bobAcc.userId, blocked: false);
      expect((await a.personalUsers()).single.blocked, isFalse);
    }
    if (await a.supports('chat_history')) {
      const timeout = Duration(seconds: 8);
      await a.changeHistory(chat.id, remove: true, both: false);
      await aliceDb.watchChat(aliceAcc.id, chat.id).firstWhere((row) => row == null).timeout(timeout);
      expect(await bobDb.select(bobDb.messages).get(), hasLength(1));
      await bob.sendText(chat.id, 'ещё одно');
      final restored = await aliceDb
          .watchMessages(aliceAcc.id, chat.id)
          .firstWhere((rows) => rows.isNotEmpty)
          .timeout(timeout);
      expect(restored.single.chatSeq, 2);
      await a.changeHistory(chat.id, remove: false, both: true);
      await bobDb.watchMessages(bobAcc.id, chat.id).firstWhere((rows) => rows.isEmpty).timeout(timeout);
      await aliceDb.watchMessages(aliceAcc.id, chat.id).firstWhere((rows) => rows.isEmpty).timeout(timeout);
      expect(await bobDb.select(bobDb.chats).get(), isNotEmpty);
    }

    await alice.dispose();
    await bob.dispose();
    await aliceDb.close();
    await bobDb.close();
  }, skip: server == null || invites == null ? 'нет BURROW_TEST_SERVER' : false);
}
