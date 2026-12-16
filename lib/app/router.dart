import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api/models.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/server_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/chats/new_chat_screen.dart';
import '../features/group/chat_access_screen.dart';
import '../features/group/chat_bans_screen.dart';
import '../features/group/chat_links_screen.dart';
import '../features/group/group_info_screen.dart';
import '../features/group/join_requests_screen.dart';
import '../features/group/new_group_screen.dart';
import '../features/profile/edit_profile_screen.dart';
import '../features/profile/user_screen.dart';
import '../features/reports/admin_report_detail_screen.dart';
import '../features/reports/admin_reports_screen.dart';
import '../features/settings/help_screen.dart';
import '../features/settings/invites_screen.dart';
import '../features/settings/pages_admin_screen.dart';
import '../features/settings/people_screen.dart';
import '../features/settings/server_admin_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/two_factor_screen.dart';
import 'providers.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // Роутер один на всё время жизни приложения; при входе/выходе он только перенаправляет.
  final refresh = ValueNotifier(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      if (session.isLoading) return null;
      final loggedIn = session.value != null;
      final onAuth = state.matchedLocation == '/server' || state.matchedLocation == '/login';
      // ?add=1 — вход в ещё один аккаунт, когда уже есть открытый.
      final adding = state.uri.queryParameters['add'] == '1';
      if (!loggedIn && !onAuth) return '/server';
      if (loggedIn && onAuth && !adding) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/server', builder: (_, _) => const ServerScreen()),
      GoRoute(
        path: '/login',
        builder: (_, s) => s.extra is ServerInfo ? LoginScreen(server: s.extra! as ServerInfo) : const ServerScreen(),
      ),
      // Остальные экраны вложены в список чатов: даже открытый из уведомления чат
      // лежит поверх списка, и «назад» ведёт туда, как в Telegram.
      GoRoute(
        path: '/',
        builder: (_, _) => const ChatsScreen(),
        routes: [
          GoRoute(path: 'search', builder: (_, _) => const NewChatScreen(searchOnly: true)),
          GoRoute(path: 'new', builder: (_, _) => const NewChatScreen()),
          GoRoute(path: 'new/group', builder: (_, _) => const NewGroupScreen()),
          GoRoute(path: 'new/channel', builder: (_, _) => const NewGroupScreen(channel: true)),
          GoRoute(path: 'profile', builder: (_, _) => const EditProfileScreen()),
          GoRoute(
            path: 'user/:address',
            builder: (_, s) => UserScreen(address: s.pathParameters['address']!),
          ),
          GoRoute(
            path: 'settings',
            builder: (_, _) => const SettingsScreen(),
            routes: [
              GoRoute(path: 'invites', builder: (_, _) => const InvitesScreen()),
              GoRoute(path: 'server', builder: (_, _) => const ServerAdminScreen()),
              GoRoute(path: 'people', builder: (_, _) => const PeopleScreen()),
              GoRoute(path: 'pages', builder: (_, _) => const PagesAdminScreen()),
              GoRoute(
                path: 'reports',
                builder: (_, _) => AdminReportsScreen(key: ValueKey(ref.read(sessionProvider).value?.id)),
                routes: [
                  GoRoute(
                    path: ':id',
                    builder: (_, s) => AdminReportDetailScreen(
                      key: ValueKey('${ref.read(sessionProvider).value?.id}/${s.pathParameters['id']}'),
                      reportId: s.pathParameters['id']!,
                    ),
                  ),
                ],
              ),
              GoRoute(
                path: 'people/:id',
                builder: (_, s) => AccountScreen(
                  id: s.pathParameters['id']!,
                  initial: s.extra is Account ? s.extra! as Account : null,
                ),
              ),
              GoRoute(path: 'help', builder: (_, _) => const HelpScreen()),
              GoRoute(path: '2fa', builder: (_, _) => const TwoFactorScreen()),
            ],
          ),
          GoRoute(
            path: 'chat/:id',
            // Ключ с аккаунтом: тот же чат (общая группа) у другого аккаунта — новый экран,
            // а не старый с чужими черновиком и лентой.
            builder: (_, s) => ChatScreen(
              key: ValueKey('${ref.read(sessionProvider).value?.id}/${s.pathParameters['id']}'),
              chatId: s.pathParameters['id']!,
              // ?msg=<client_msg_id> — открыть на этом сообщении («Показать в чате»).
              focusMessage: s.uri.queryParameters['msg'],
            ),
            routes: [
              GoRoute(
                path: 'info',
                builder: (_, s) => GroupInfoScreen(chatId: s.pathParameters['id']!),
                routes: [
                  GoRoute(
                    path: 'type',
                    builder: (_, s) => ChatAccessScreen(chatId: s.pathParameters['id']!),
                  ),
                  GoRoute(
                    path: 'links',
                    builder: (_, s) => ChatLinksScreen(chatId: s.pathParameters['id']!),
                  ),
                  GoRoute(
                    path: 'requests',
                    builder: (_, s) => JoinRequestsScreen(chatId: s.pathParameters['id']!),
                  ),
                  GoRoute(
                    path: 'bans',
                    builder: (_, s) => ChatBansScreen(chatId: s.pathParameters['id']!),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
