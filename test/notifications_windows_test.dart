import 'dart:convert';

import 'package:burrow/app/providers.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/desktop/tray.dart';
import 'package:burrow/core/push/notifications.dart';
import 'package:flutter_test/flutter_test.dart';

ChatRow _chat({int readUpTo = 5, int mutedUntil = 0}) => ChatRow(
  accountId: 'acc',
  id: '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b',
  type: 'direct',
  title: 'Алиса',
  lastChatSeq: 10,
  readUpTo: readUpTo,
  peerReadUpTo: 0,
  unread: 0,
  unreadMentions: 0,
  pinned: false,
  role: 'member',
  lastText: '',
  lastAt: 1000,
  about: '',
  memberCount: 2,
  mutedUntil: mutedUntil,
  archived: false,
  myTag: '',
  myTagColor: '',
  myPrivilegesJson: '[]',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shouldShowChatNotification учитывает readUpTo, mute и @упоминания', () {
    const now = 100000;
    expect(shouldShowChatNotification(_chat(readUpTo: 10), 10, mention: false, nowMs: now), isFalse);
    expect(shouldShowChatNotification(_chat(readUpTo: 9), 10, mention: false, nowMs: now), isTrue);
    expect(shouldShowChatNotification(_chat(readUpTo: 5, mutedUntil: -1), 10, mention: false, nowMs: now), isFalse);
    expect(
      shouldShowChatNotification(_chat(readUpTo: 5, mutedUntil: now + 60000), 10, mention: false, nowMs: now),
      isFalse,
    );
    expect(
      shouldShowChatNotification(_chat(readUpTo: 5, mutedUntil: now + 60000), 10, mention: true, nowMs: now),
      isTrue,
    );
    expect(shouldShowChatNotification(_chat(readUpTo: 5, mutedUntil: now - 1), 10, mention: false, nowMs: now), isTrue);
    expect(shouldShowChatNotification(null, 1, mention: false, nowMs: now), isTrue);
  });

  test('appInForeground не подавляет уведомления при отсутствии скрытия в трей и свёрнутом состоянии', () {
    expect(DesktopTray.isHidden, isFalse);
    expect(appInForeground(), isTrue);
  });

  test('parseNotificationResponse разбирает mark_read, quick_reply (Android/Windows) и открытие чата', () {
    const chatId = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b';
    final payload = jsonEncode({'chat_id': chatId, 'account': 'acc-1', 'chat_seq': 42});

    final readAct = parseNotificationResponse(actionId: 'mark_read', payload: payload);
    expect(readAct, isA<MarkReadAction>());
    final mr = readAct! as MarkReadAction;
    expect(mr.chatId, chatId);
    expect(mr.account, 'acc-1');
    expect(mr.chatSeq, 42);

    final winReply = parseNotificationResponse(
      actionId: jsonEncode({'act': 'reply', 'chat_id': chatId, 'account': 'acc-1', 'chat_seq': 43}),
      data: const {'reply': 'Скоро буду'},
    );
    expect(winReply, isA<QuickReplyAction>());
    final wr = winReply! as QuickReplyAction;
    expect(wr.text, 'Скоро буду');
    expect(wr.chatSeq, 43);

    final droidReply = parseNotificationResponse(actionId: 'reply', payload: payload, input: 'Привет с телефона');
    expect(droidReply, isA<QuickReplyAction>());
    expect((droidReply! as QuickReplyAction).text, 'Привет с телефона');

    final open = parseNotificationResponse(payload: payload);
    expect(open, isA<OpenChatAction>());
    expect((open! as OpenChatAction).target.chatId, chatId);

    final invalid = parseNotificationResponse(payload: jsonEncode({'chat_id': '../evil'}));
    expect(invalid, isNull);

    const repId = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa';
    final repAct = parseNotificationResponse(
      payload: jsonEncode({'open': 'reports', 'report_id': repId, 'account': 'acc-admin'}),
    );
    expect(repAct, isA<OpenChatAction>());
    final repTarget = (repAct! as OpenChatAction).target;
    expect(repTarget.reports, isTrue);
    expect(repTarget.reportId, repId);
    expect(repTarget.account, 'acc-admin');

    final repTrav = parseNotificationResponse(
      payload: jsonEncode({'open': 'reports', 'report_id': '../evil', 'account': 'acc-admin'}),
    );
    expect(repTrav, isA<OpenChatAction>());
    expect((repTrav! as OpenChatAction).target.reportId, isEmpty);
  });

  test('sanitizeNotifText очищает управляющие символы для Windows Toast XML', () {
    expect(sanitizeNotifText('Привет\x00\x07\nмир\x1F'), 'Привет  \nмир');
  });
}
