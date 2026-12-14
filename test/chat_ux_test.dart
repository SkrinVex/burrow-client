import 'package:burrow/app/theme.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/features/chat/message_bubble.dart';
import 'package:burrow/widgets/avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MessageRow _msg({
  String id = 'm1',
  String clientMsgId = 'c1',
  String senderId = 'bob',
  int createdAt = 1000,
  bool deleted = false,
  String content = '{"type":"text","text":"Привет"}',
  String attachments = '[]',
  String reactions = '{}',
  String reactedBy = '{}',
  bool voiceListened = false,
}) => MessageRow(
  accountId: 'acc',
  clientMsgId: clientMsgId,
  id: id,
  chatId: 'chat-1',
  chatSeq: 1,
  senderId: senderId,
  sender: '@$senderId:test.local',
  createdAt: createdAt,
  revision: 0,
  deleted: deleted,
  content: content,
  reactions: reactions,
  status: MsgStatus.sent,
  reactedBy: reactedBy,
  attachments: attachments,
  voiceListened: voiceListened,
  hideForwardSender: false,
);

void main() {
  test('sameSenderGroup группирует сообщения одного автора в пределах 10 минут без разделителей', () {
    final a = _msg(senderId: 'bob', createdAt: 1000);
    final b = _msg(senderId: 'bob', createdAt: 1000 + 5 * 60 * 1000);
    final c = _msg(senderId: 'alice', createdAt: 2000);
    final late = _msg(senderId: 'bob', createdAt: 1000 + 11 * 60 * 1000);
    final del = _msg(senderId: 'bob', createdAt: 2000, deleted: true);

    expect(sameSenderGroup(a, b, separated: false), isTrue);
    expect(sameSenderGroup(a, b, separated: true), isFalse);
    expect(sameSenderGroup(a, c, separated: false), isFalse);
    expect(sameSenderGroup(a, late, separated: false), isFalse);
    expect(sameSenderGroup(a, del, separated: false), isFalse);
  });

  group('MessageBubble UX', () {
    Widget wrap(Widget child) => ProviderScope(
      child: MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(body: SizedBox(width: 480, child: child)),
      ),
    );

    testWidgets('аватарка и имя в группе открывают профиль, а не контекстное меню', (t) async {
      var senderTaps = 0;
      var actionsTaps = 0;
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(),
            mine: false,
            readByPeer: false,
            senderName: 'Боб',
            showAvatarSlot: true,
            showAvatar: true,
            senderAvatarTitle: 'Боб',
            onSenderTap: () => senderTaps++,
            onActions: () => actionsTaps++,
          ),
        ),
      );

      expect(find.byType(Avatar), findsOneWidget);
      await t.tap(find.byType(Avatar));
      await t.tap(find.text('Боб'));
      expect(senderTaps, 2);
      expect(actionsTaps, 0);
    });

    testWidgets('промежуточное сообщение пачки резервирует отступ под аватарку без кружка', (t) async {
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(),
            mine: false,
            readByPeer: false,
            showAvatarSlot: true,
            showAvatar: false,
            hasTail: false,
          ),
        ),
      );

      expect(find.byType(Avatar), findsNothing);
    });

    testWidgets('тап сбоку открывает меню действий, а тап по реакции переключает реакцию', (t) async {
      var actions = 0;
      final reacts = <(String, bool)>[];
      await t.pumpWidget(
        wrap(
          Column(
            children: [
              MessageBubble(
                message: _msg(senderId: 'bob', reactions: '{"👍":1}', reactedBy: '{"👍":["me"]}'),
                mine: false,
                readByPeer: false,
                myUserId: 'me',
                faces: false,
                onActions: () => actions++,
                onReact: (e, on) => reacts.add((e, on)),
              ),
              MessageBubble(
                message: _msg(clientMsgId: 'c2', senderId: 'me'),
                mine: true,
                readByPeer: false,
                onActions: () => actions++,
              ),
            ],
          ),
        ),
      );

      // Справа от чужого пузыря.
      final incomingBox = t.getRect(find.byType(MessageBubble).first);
      await t.tapAt(Offset(incomingBox.right - 12, incomingBox.center.dy));
      expect(actions, 1);

      // Слева от своего пузыря.
      final outgoingBox = t.getRect(find.byType(MessageBubble).last);
      await t.tapAt(Offset(outgoingBox.left + 12, outgoingBox.center.dy));
      expect(actions, 2);

      // Зажатие по пузырю тоже открывает меню.
      await t.longPress(find.text('Привет').first);
      expect(actions, 3);

      // Тап по чипу реакции вызывает onReact и не вызывает onActions.
      await t.tap(find.text('👍 1'));
      expect(reacts, [('👍', false)]);
      expect(actions, 3);
    });

    testWidgets('точка непрослушанного на своём голосовом исчезает после прослушивания получателем', (t) async {
      final voiceMsg = _msg(
        senderId: 'me',
        content: '{"type":"voice","media":["med1"],"duration":3000}',
        attachments: '[{"id":"med1","mime":"audio/mp4","size":123,"name":"v.m4a"}]',
        voiceListened: false,
      );
      final listenedVoice = _msg(
        senderId: 'me',
        content: '{"type":"voice","media":["med1"],"duration":3000}',
        attachments: '[{"id":"med1","mime":"audio/mp4","size":123,"name":"v.m4a"}]',
        voiceListened: true,
      );

      bool hasDot(WidgetTester tester) => tester.widgetList<Container>(find.byType(Container)).any((c) {
        final d = c.decoration;
        return d is BoxDecoration && d.shape == BoxShape.circle && c.constraints?.maxWidth == 6;
      });

      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: voiceMsg,
            mine: true,
            readByPeer: true,
            voiceAccount: 'acc',
            showOutgoingVoiceDot: true,
          ),
        ),
      );
      expect(hasDot(t), isTrue);

      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: listenedVoice,
            mine: true,
            readByPeer: true,
            voiceAccount: 'acc',
            showOutgoingVoiceDot: true,
          ),
        ),
      );
      expect(hasDot(t), isFalse);

      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: voiceMsg,
            mine: true,
            readByPeer: true,
            voiceAccount: 'acc',
            showOutgoingVoiceDot: false,
          ),
        ),
      );
      expect(hasDot(t), isFalse);
    });
  });
}
