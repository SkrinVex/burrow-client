import 'dart:ui' show PointerDeviceKind;

import 'package:burrow/core/db/database.dart';
import 'package:burrow/features/chats/chats_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ChatRow _pin(String id) => ChatRow(
  accountId: 'me',
  id: id,
  type: id == 'A' ? 'saved' : 'group',
  title: id,
  lastChatSeq: 0,
  readUpTo: 0,
  peerReadUpTo: 0,
  unread: 0,
  unreadMentions: 0,
  pinned: true,
  role: 'member',
  lastText: '',
  lastAt: 0,
  about: '',
  memberCount: 2,
  mutedUntil: 0,
  archived: false,
  myTag: '',
  myTagColor: '',
  myPrivilegesJson: '[]',
);

void main() {
  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets('Перестановка закреплений за ручку ($kind)', (t) async {
      List<String>? result;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showModalBottomSheet<List<String>>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    useSafeArea: true,
                    builder: (_) => PinOrderSheet(chats: [_pin('A'), _pin('B')]),
                  );
                },
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Открыть'));
      await t.pumpAndSettle();
      final start = t.getCenter(find.byIcon(Icons.drag_handle_rounded).first);
      final gesture = await t.startGesture(start, kind: kind);
      await t.pump();
      final end = t.getCenter(find.byIcon(Icons.drag_handle_rounded).last);
      for (var i = 1; i <= 8; i++) {
        await gesture.moveTo(Offset.lerp(start, end, i / 8)!);
        await t.pump(const Duration(milliseconds: 32));
      }
      await t.pumpAndSettle();
      await gesture.up();
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.text('B')).dy, lessThan(t.getTopLeft(find.text('Избранное')).dy));
      await t.tap(find.text('Сохранить'));
      await t.pumpAndSettle();
      expect(result, ['B', 'A']);
    });
  }
}
