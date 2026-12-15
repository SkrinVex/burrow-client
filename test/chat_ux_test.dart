import 'package:burrow/app/theme.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:burrow/features/chat/message_bubble.dart';
import 'package:burrow/features/chat/message_text.dart';
import 'package:burrow/widgets/avatar.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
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
  anonymousForward: false,
);

void main() {
  test('удалённый MessageBubble скрывается из ленты, а ReplyPreview сохраняет подпись', () {
    final del = _msg(deleted: true);
    expect(ReplyPreview.snippet(del), 'Сообщение удалено');
  });

  testWidgets('MessageBubble при deleted: true не отображает заглушку Сообщение удалено', (t) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: Scaffold(body: MessageBubble(message: _msg(deleted: true), mine: true, readByPeer: false)),
        ),
      ),
    );
    expect(find.text('Сообщение удалено'), findsNothing);
    expect(find.byType(SizedBox), findsOneWidget);
  });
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

    const photo = '{"id":"pic","mime":"image/jpeg","size":1200,"name":"photo.jpg"}';

    testWidgets('Портретное фото занимает всю ширину пузыря, время лежит на снимке', (t) async {
      await t.pumpWidget(
        wrap(
          SingleChildScrollView(
            child: MessageBubble(
              message: _msg(
                content: '{"type":"media","media_meta":{"pic":{"width":900,"height":1600}}}',
                attachments: '[$photo]',
              ),
              mine: true,
              readByPeer: false,
            ),
          ),
        ),
      );
      final frame = t.getRect(find.byType(AttachmentsView));
      expect(frame.width, 480);
      expect(frame.height, closeTo(480 * 16 / 9, 0.01));
      expect(frame.contains(t.getCenter(find.byIcon(Icons.done))), isTrue);
      expect(t.getSize(find.byType(MessageBubble)).height, closeTo(frame.height + 4, 0.01));
      expect(t.takeException(), isNull);
    });

    testWidgets('В узком чате имя, подпись и реакции остаются за пределами фотографии', (t) async {
      await t.pumpWidget(
        wrap(
          Align(
            child: SizedBox(
              width: 290,
              child: MessageBubble(
                message: _msg(
                  content: '{"type":"media","text":"В горах","media_meta":{"pic":{"width":1600,"height":900}}}',
                  attachments: '[$photo]',
                  reactions: '{"👍":2}',
                ),
                senderName: 'Боб',
                showAvatarSlot: true,
                mine: false,
                readByPeer: false,
              ),
            ),
          ),
        ),
      );
      final frame = t.getRect(find.byType(AttachmentsView));
      expect(frame.width, 250);
      expect(frame.height, closeTo(250 * 9 / 16, 0.01));
      expect(t.getBottomLeft(find.text('Боб')).dy, lessThan(frame.top));
      final caption = t.getRect(find.byType(MessageText));
      expect(caption.top, greaterThan(frame.bottom));
      expect(caption.left, greaterThan(frame.left));
      expect(t.getTopLeft(find.text('👍 2')).dy, greaterThan(caption.bottom));
      expect(t.takeException(), isNull);
    });

    testWidgets('Три фото заполняют обе строки альбома без пустой ячейки', (t) async {
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(content: '{"type":"media"}', attachments: '[$photo,$photo,$photo]'),
            mine: false,
            readByPeer: false,
          ),
        ),
      );
      final tiles = find.descendant(of: find.byType(AttachmentsView), matching: find.byType(InkWell));
      expect(tiles, findsNWidgets(3));
      final first = t.getRect(tiles.first);
      final second = t.getRect(tiles.at(1));
      final last = t.getRect(tiles.last);
      expect(first.top, second.top);
      expect(first.right, lessThan(second.left));
      expect(last.top, greaterThan(first.bottom));
      expect(last.left, first.left);
      expect(last.right, second.right);
      expect(t.takeException(), isNull);
    });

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

    testWidgets('зажатие пустой зоны сбоку включает выбор сообщения, а в selecting тап по строке выбирает её', (
      t,
    ) async {
      var actions = 0;
      var selectToggles = 0;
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
                onSelectToggle: () => selectToggles++,
                onReact: (e, on) => reacts.add((e, on)),
              ),
              MessageBubble(
                message: _msg(clientMsgId: 'c2', senderId: 'me'),
                mine: true,
                readByPeer: false,
                onActions: () => actions++,
                onSelectToggle: () => selectToggles++,
              ),
            ],
          ),
        ),
      );

      final incomingBox = t.getRect(find.byType(MessageBubble).first);
      final outgoingBox = t.getRect(find.byType(MessageBubble).last);

      // Зажатие справа от чужого пузыря и слева от своего переводит в выбор, не открывая меню.
      await t.longPressAt(Offset(incomingBox.right - 12, incomingBox.center.dy));
      expect(selectToggles, 1);
      expect(actions, 0);

      await t.longPressAt(Offset(outgoingBox.left + 12, outgoingBox.center.dy));
      expect(selectToggles, 2);
      expect(actions, 0);

      // Короткий тап по пустой зоне всё так же открывает меню действий.
      await t.tapAt(Offset(incomingBox.right - 12, incomingBox.center.dy));
      expect(actions, 1);
      expect(selectToggles, 2);

      // В режиме выбора нажатие на текст или реакцию выбирает строку, не вызывая реакции или меню.
      await t.pumpWidget(
        wrap(
          MessageBubble(
            message: _msg(senderId: 'bob', reactions: '{"👍":1}', reactedBy: '{"👍":["me"]}'),
            mine: false,
            readByPeer: false,
            myUserId: 'me',
            faces: false,
            selecting: true,
            selected: true,
            onActions: () => actions++,
            onSelectToggle: () => selectToggles++,
            onReact: (e, on) => reacts.add((e, on)),
          ),
        ),
      );

      await t.tap(find.text('Привет'), warnIfMissed: false);
      expect(selectToggles, 3);
      await t.tap(find.text('👍 1'), warnIfMissed: false);
      expect(selectToggles, 4);
      expect(reacts, isEmpty);
      expect(actions, 1);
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

  group('Открытие вложений Windows: защита и расширения', () {
    test('isUnsafeWindowsOpenFile и resolveOpenExtension блокируют опасные расширения', () {
      for (final name in ['payload.exe', 'run.BAT', 'script.ps1', 'link.lnk', 'screen.scr', 'task.cmd']) {
        expect(isUnsafeWindowsOpenFile(name), isTrue, reason: name);
        expect(resolveOpenExtension(name, 'application/pdf'), isEmpty, reason: name);
      }
      expect(isUnsafeWindowsOpenFile('doc.pdf'), isFalse);
      expect(resolveOpenExtension('doc.pdf', 'application/octet-stream'), '.pdf');
      expect(resolveOpenExtension('photo.PNG', ''), '.png');
      expect(resolveOpenExtension('clip', 'video/mp4'), '.mp4');
    });
  });

  group('Удалённые сообщения и цитата ответа', () {
    test('watchDeletedMessageIds видит удалённого родителя, а watchMessages скрывает его', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.chats).insertOnConflictUpdate(ChatsCompanion.insert(accountId: 'acc', id: 'c1', type: 'group'));
      await db
          .into(db.messages)
          .insertOnConflictUpdate(
            MessagesCompanion.insert(
              accountId: 'acc',
              clientMsgId: 'cm-parent',
              id: const Value('srv-parent'),
              chatId: 'c1',
              chatSeq: const Value(1),
              senderId: 'bob',
              sender: '@bob:test.local',
              createdAt: 1000,
              deleted: const Value(true),
              content: '{"type":"text","text":""}',
              status: const Value(MsgStatus.sent),
            ),
          );
      await db
          .into(db.messages)
          .insertOnConflictUpdate(
            MessagesCompanion.insert(
              accountId: 'acc',
              clientMsgId: 'cm-reply',
              id: const Value('srv-reply'),
              chatId: 'c1',
              chatSeq: const Value(2),
              senderId: 'alice',
              sender: '@alice:test.local',
              createdAt: 2000,
              content: '{"type":"text","text":"Отвечаю"}',
              replyTo: const Value('srv-parent'),
              status: const Value(MsgStatus.sent),
            ),
          );

      final visible = await db.watchMessages('acc', 'c1').first;
      final deletedIds = await db.watchDeletedMessageIds('acc', 'c1').first;
      expect(visible.map((m) => m.id), ['srv-reply']);
      expect(deletedIds, contains('srv-parent'));
    });

    testWidgets('MessageBubble отображает цитату «Сообщение удалено»', (t) async {
      final replyRow = _msg(
        id: 'srv-reply',
        clientMsgId: 'cm-reply',
        senderId: 'alice',
        createdAt: 2000,
        content: '{"type":"text","text":"Отвечаю"}',
      );
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: burrowDarkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 480,
                child: MessageBubble(
                  message: replyRow,
                  mine: false,
                  readByPeer: true,
                  reply: const ReplyPreview(author: 'Сообщение', text: 'Сообщение удалено'),
                  onReplyTap: null,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Сообщение удалено'), findsOneWidget);
      expect(find.text('Отвечаю'), findsOneWidget);
    });
  });
}
