import 'package:burrow/app/theme.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/features/chat/message_bubble.dart';
import 'package:burrow/widgets/avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MessageRow _row() => MessageRow(
  accountId: 'a',
  clientMsgId: 'c1',
  id: 'm1',
  chatId: 'ch',
  chatSeq: 1,
  senderId: 'admin',
  sender: '@admin:x',
  createdAt: 0,
  revision: 0,
  deleted: false,
  content: '{"type":"text","text":"пост"}',
  reactions: '{"👍":1}',
  reactedBy: '{"👍":["me"]}',
  status: 2,
  attachments: '[]',
  voiceListened: false,
  hideForwardSender: false,
  anonymousForward: false,
);

void main() {
  Future<void> pump(
    WidgetTester t, {
    required bool faces,
    MessageRow? row,
    void Function(String, List<String>, int)? show,
  }) => t.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: MessageBubble(
            message: row ?? _row(),
            onReactors: show,
            mine: false,
            readByPeer: false,
            myUserId: 'me',
            faces: faces,
            people: const {'me': ('Алиса', null)},
            onReact: (_, _) {},
          ),
        ),
      ),
    ),
  );

  testWidgets('в канале реакция — эмодзи и число, без аватарки', (t) async {
    await pump(t, faces: false);
    expect(find.text('👍 1'), findsOneWidget);
    expect(find.byType(Avatar), findsNothing);
  });

  testWidgets('в группе и личке — лицо того, кто поставил', (t) async {
    await pump(t, faces: true);
    expect(find.text('👍 1'), findsNothing);
    expect(find.text('👍'), findsOneWidget);
    expect(find.byType(Avatar), findsOneWidget);
  });
  testWidgets('Лица считаются для каждого эмодзи, удержание открывает выбранный список', (t) async {
    List<String>? selected;
    await pump(
      t,
      faces: true,
      row: _row().copyWith(
        reactions: '{"👍":2,"🔥":1,"💛":1,"💯":4}',
        reactedBy: '{"👍":["me","u"],"🔥":["u"],"💛":["u"],"💯":["a","b","c","d"]}',
      ),
      show: (_, ids, _) => selected = ids,
    );
    expect(find.byType(Avatar), findsNWidgets(4));
    expect(find.text('💯 4'), findsOneWidget);
    await t.longPress(find.text('👍'));
    await t.pumpAndSettle();
    expect(selected, ['me', 'u']);
  });
}
