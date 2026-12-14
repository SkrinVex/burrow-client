import 'package:burrow/app/providers.dart';
import 'package:burrow/app/server_features.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/links/burrow_links.dart';
import 'package:burrow/features/group/chat_access_screen.dart';
import 'package:burrow/features/group/chat_links_screen.dart';
import 'package:burrow/features/links/join_chat_sheet.dart';
import 'package:burrow/widgets/member_tag.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LinkPreviewInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions o, RequestInterceptorHandler h) {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    if (o.method == 'GET' && path == '/links/vip-code') {
      h.resolve(
        Response(
          requestOptions: o,
          statusCode: 200,
          data: {
            'chat': {
              'id': 'ch-1',
              'type': 'channel',
              'title': 'Новости',
              'about': 'Официальный канал',
              'members_count': 42,
            },
            'approval': false,
            'is_member': false,
            'request_pending': false,
            'tag': 'Ранний доступ',
            'tag_color': '#9333EA',
          },
        ),
      );
      return;
    }
    if (o.method == 'GET' && path == '/chats/ch-1/links') {
      h.resolve(
        Response(
          requestOptions: o,
          statusCode: 200,
          data: [
            {
              'code': 'vip-10',
              'title': 'VIP-инвайт',
              'tag': 'VIP',
              'tag_color': '#9333EA',
              'privileges': ['delete_messages'],
              'uses': 0,
              'max_uses': 10,
              'expires_at': null,
              'created_at': 1700000000,
            },
          ],
        ),
      );
      return;
    }
    h.reject(DioException(requestOptions: o));
  }
}

void main() {
  test('tagColors содержит 8 валидных цветов, parseTagColor отсеивает мусор', () {
    expect(tagColors, hasLength(8));
    for (final hex in tagColors) {
      expect(parseTagColor(hex), isNotNull);
    }
    expect(parseTagColor('#2563EB'), const Color(0xFF2563EB));
    expect(parseTagColor(''), isNull);
    expect(parseTagColor('invalid'), isNull);
    expect(parseTagColor('#123'), isNull);
  });

  test('privilegeLabel различает формулировки для групп и каналов', () {
    expect(privilegeLabel(ChatPrivileges.deleteMessages, channel: false), 'Удалять сообщения');
    expect(privilegeLabel(ChatPrivileges.deleteMessages, channel: true), 'Удалять посты');
    expect(privilegeLabel(ChatPrivileges.banMembers, channel: false), 'Блокировать участников');
    expect(privilegeLabel(ChatPrivileges.banMembers, channel: true), 'Блокировать подписчиков');
  });

  test('ChatRowPrivileges проверяет роль и делегированные привилегии без падения на битом JSON', () {
    ChatRow row({required String role, required String privJson}) => ChatRow(
      accountId: 'a',
      id: 'c',
      type: 'group',
      title: 'Чат',
      lastChatSeq: 1,
      readUpTo: 1,
      peerReadUpTo: 0,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      role: role,
      lastText: '',
      lastAt: 1,
      about: '',
      memberCount: 3,
      mutedUntil: 0,
      archived: false,
      myTag: 'Модер',
      myTagColor: '#16A34A',
      myPrivilegesJson: privJson,
    );

    final owner = row(role: 'owner', privJson: '[]');
    expect(owner.hasPrivilege(ChatPrivileges.banMembers), isTrue);

    final mod = row(role: 'member', privJson: '["delete_messages","manage_links"]');
    expect(mod.hasPrivilege(ChatPrivileges.deleteMessages), isTrue);
    expect(mod.hasPrivilege(ChatPrivileges.manageLinks), isTrue);
    expect(mod.hasPrivilege(ChatPrivileges.banMembers), isFalse);

    final broken = row(role: 'member', privJson: 'not-json');
    expect(broken.privilegesList, isEmpty);
    expect(broken.hasPrivilege(ChatPrivileges.deleteMessages), isFalse);
  });

  test('chatAccessLabel сохраняет текст групп и уточняет подписку для каналов', () {
    Chat c({required String type, String? publicName = 'pub', String joinMode = 'invite'}) => Chat(
      id: 'c1',
      type: type,
      title: 'T',
      lastChatSeq: 0,
      readUpTo: 0,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      archived: false,
      role: 'owner',
      createdAt: 0,
      publicName: publicName,
      joinMode: joinMode,
    );

    expect(chatAccessLabel(c(type: 'group')), 'Публичный, вступление по приглашениям');
    expect(chatAccessLabel(c(type: 'channel')), 'Публичный, подписка по приглашениям');
    expect(chatAccessLabel(c(type: 'channel', publicName: null)), 'Закрытый');
  });

  test('ChatLink.fromJson разбирает grant_role, tag, tag_color и privileges', () {
    final link = ChatLink.fromJson({
      'code': 'abc123',
      'url_path': '/join/abc123',
      'created_at': 1000,
      'grant_role': 'admin',
      'tag': 'Редактор',
      'tag_color': '#2563EB',
      'privileges': ['delete_messages', 'manage_links'],
    });
    expect(link.grantRole, 'admin');
    expect(link.tag, 'Редактор');
    expect(link.tagColor, '#2563EB');
    expect(link.privileges, ['delete_messages', 'manage_links']);
    expect(link.hasCustomGrant, isTrue);
  });

  testWidgets('MemberTagBadge, TagColorPicker и JoinChatSheet отображают теги и каналы', (t) async {
    var picked = '';
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: Column(
            children: [
              const MemberTagBadge(tag: 'VIP', colorHex: '#DC2626'),
              const MemberTagBadge(tag: '   '),
              TagColorPicker(selected: '#2563EB', onSelected: (c) => picked = c),
            ],
          ),
        ),
      ),
    );
    expect(find.text('VIP'), findsOneWidget);
    await t.tap(find.byTooltip('#16A34A'));
    expect(picked, '#16A34A');

    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'))..interceptors.add(_LinkPreviewInterceptor());
    final api = ApiClient(apiBase: 'http://localhost:8080/api/v1', dio: dio);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: Scaffold(
            body: JoinChatSheet(
              api: api,
              link: const BurrowLink(BurrowLinkKind.join, 'localhost:8080', 'vip-code'),
              account: 'acc',
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.textContaining('Канал'), findsWidgets);
    expect(find.text('Тег при подписке:'), findsOneWidget);
    expect(find.text('Ранний доступ'), findsOneWidget);
  });

  testWidgets('ChatLinksScreen открывает редактор существующей ссылки без ошибки unmodifiable list', (t) async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080/api/v1'))..interceptors.add(_LinkPreviewInterceptor());
    final api = ApiClient(apiBase: 'http://localhost:8080/api/v1', dio: dio);
    const ownerRow = ChatRow(
      accountId: 'acc',
      id: 'ch-1',
      type: 'group',
      title: 'Команда',
      lastChatSeq: 1,
      readUpTo: 1,
      peerReadUpTo: 0,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      role: 'owner',
      lastText: '',
      lastAt: 1,
      about: '',
      memberCount: 2,
      mutedUntil: 0,
      archived: false,
      myTag: '',
      myTagColor: '',
      myPrivilegesJson: '[]',
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(api),
          chatProvider('ch-1').overrideWith((_) => Stream.value(ownerRow)),
          chatInfoProvider('ch-1').overrideWith(
            (_) async => Chat.fromJson({'id': 'ch-1', 'type': 'group', 'title': 'Команда', 'member_count': 2}),
          ),
          sessionProvider.overrideWithValue(const AsyncData(null)),
          activeSupportsProvider(ServerFeatures.linkPrivileges).overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: const ChatLinksScreen(chatId: 'ch-1'),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('VIP-инвайт'), findsOneWidget);
    await t.tap(find.byIcon(Icons.edit_outlined));
    await t.pumpAndSettle();

    expect(find.text('Изменить ссылку'), findsOneWidget);
    expect(find.byType(TagColorPicker), findsOneWidget);
    expect(find.text('Привилегии по ссылке'), findsOneWidget);
  });

  test('canEditChatLink ограничивает редактирование чужих или более высоких по правам ссылок', () {
    ChatRow row({required String role, List<String> privs = const []}) => ChatRow(
      accountId: 'acc',
      id: 'ch-1',
      type: 'group',
      title: 'Группа',
      lastChatSeq: 1,
      readUpTo: 1,
      peerReadUpTo: 1,
      unread: 0,
      unreadMentions: 0,
      pinned: false,
      role: role,
      lastText: '',
      lastAt: 1,
      about: '',
      memberCount: 2,
      mutedUntil: 0,
      archived: false,
      myTag: '',
      myTagColor: '',
      myPrivilegesJson: '["${privs.join('","')}"]'.replaceAll('[""]', '[]'),
    );

    final adminGrantLink = ChatLink.fromJson({'code': 'a', 'grant_role': 'admin'});
    final invitePrivLink = ChatLink.fromJson({
      'code': 'b',
      'privileges': ['invite_users'],
    });
    final banPrivLink = ChatLink.fromJson({
      'code': 'c',
      'privileges': ['ban_users'],
    });

    expect(canEditChatLink(adminGrantLink, chat: row(role: 'owner')), isTrue);
    expect(canEditChatLink(adminGrantLink, chat: row(role: 'admin')), isFalse);
    expect(canEditChatLink(invitePrivLink, chat: row(role: 'admin')), isTrue);
    expect(
      canEditChatLink(
        invitePrivLink,
        chat: row(role: 'member', privs: ['invite_users']),
      ),
      isFalse,
    );
    expect(
      canEditChatLink(
        invitePrivLink,
        chat: row(role: 'member', privs: ['manage_links', 'invite_users']),
      ),
      isTrue,
    );
    expect(
      canEditChatLink(
        banPrivLink,
        chat: row(role: 'member', privs: ['manage_links', 'invite_users']),
      ),
      isFalse,
    );
  });
}
