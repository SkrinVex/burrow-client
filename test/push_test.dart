import 'dart:convert';
import 'dart:typed_data';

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

  test('чужой формат и мусор отбрасываются', () {
    expect(PushPayload.parse(_b('not json')), isNull);
    expect(PushPayload.parse(_b({'type': 'other', 'chat_id': 'c'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': 1, 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': '', 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(Uint8List.fromList([0xff, 0xfe])), isNull);
  });
}
