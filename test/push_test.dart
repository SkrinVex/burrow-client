import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/core/push/fcm.dart';
import 'package:burrow/core/push/notifications.dart';
import 'package:burrow/core/push/push_payload.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _b(Object o) => Uint8List.fromList(utf8.encode(o is String ? o : jsonEncode(o)));

void main() {
  test('пуш сервера разбирается', () {
    final p = PushPayload.parse(
      _b({'type': 'message', 'server': 'nyxora.top', 'chat_id': 'c1', 'message_id': 'm1', 'mention': true}),
    )!;
    expect(p.server, 'nyxora.top');
    expect(p.chatId, 'c1');
    expect(p.messageId, 'm1');
    expect(p.mention, isTrue);
  });

  test('пуш о жалобе принимается с пустым chat_id и report_id', () {
    const repId = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa';
    final p = PushPayload.parse(
      _b({
        'type': 'report',
        'server': 'nyxora.top',
        'chat_id': '',
        'message_id': '',
        'to': 'u1',
        'chat_title': 'Новая жалоба: Спам',
        'text': 'От Кэрол',
        'report_id': repId,
      }),
    )!;
    expect(p.report, isTrue);
    expect(p.chatId, isEmpty);
    expect(p.reportId, repId);

    final target = PushTarget.from({'server': 'nyxora.top', 'to': 'u1', 'open': 'reports', 'report_id': repId})!;
    expect(target.open, 'reports');
    expect(target.reportId, repId);
    expect(target.chatId, isEmpty);
  });

  test('чужой формат и мусор отбрасываются', () {
    expect(PushPayload.parse(_b('not json')), isNull);
    expect(PushPayload.parse(_b({'type': 'other', 'chat_id': 'c'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': 1, 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': '', 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(Uint8List.fromList([0xff, 0xfe])), isNull);
  });

  test('номер уведомления — FNV-1a, как в Android-части', () {
    // Эталонные значения FNV-1a (32 бит); PushBridge.notificationId считает так же.
    expect(Notifications.idFor(''), 0x811c9dc5 & 0x7fffffff);
    expect(Notifications.idFor('a'), 0xe40c292c & 0x7fffffff);
    expect(Notifications.idFor('foobar'), 0xbf9cf968 & 0x7fffffff);
    // Не зависит от запуска и не отрицательный.
    const chat = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b';
    expect(Notifications.idFor(chat), Notifications.idFor(chat));
    expect(Notifications.idFor('чат'), greaterThanOrEqualTo(0));
  });

  test('из уведомления открывается только id чата', () {
    expect(Notifications.isChatId('0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b'), isTrue);
    for (final bad in ['../settings', 'x?y=1', '', 'abc', '0192f0a1/../new', 'чат-12345678']) {
      expect(Notifications.isChatId(bad), isFalse, reason: bad);
    }
  });
}
