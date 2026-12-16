import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import 'personal.dart';
import '../../app/server_features.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/links/social_links.dart' show isShownSocial;
import '../../core/text/last_seen.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../links/share_links.dart';
import '../media/shared_media_screen.dart';
import '../reports/report_sheet.dart';
import 'social_links.dart';

/// Профиль пользователя: как в Telegram — аватарка, имя, «был в сети», адрес, о себе.
/// Сначала сохранённый профиль (открывается без сети), затем свежий с сервера.
final userProvider = StreamProvider.autoDispose.family<User, String>((ref, address) async* {
  final api = ref.watch(apiProvider);
  final s = ref.watch(sessionProvider).value;
  final db = ref.watch(databaseProvider);
  final cached = s == null ? null : await db.knownUser(s.id, address);
  if (cached != null) yield cached;
  if (api == null) {
    if (cached == null) throw ApiException(0, 'network', 'Нет связи с сервером');
    return;
  }
  try {
    final u = await api.user(address);
    if (s != null) await db.saveUsers(s.id, [u]);
    yield u;
  } on ApiException {
    if (cached == null) rethrow;
  }
});

class UserScreen extends ConsumerWidget {
  const UserScreen({super.key, required this.address});

  final String address;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider).value;
    final res = ref.watch(userProvider(address));
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Профиль')),
      body: res.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  e is ApiException && e.code == 'federation_disabled'
                      ? 'Пользователь другого сервера. Переписка между серверами пока недоступна.'
                      : e is ApiException && e.code == 'not_found'
                      ? 'Такого пользователя нет'
                      : 'Не удалось загрузить профиль',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                OutlinedButton(onPressed: () => ref.invalidate(userProvider(address)), child: const Text('Повторить')),
              ],
            ),
          ),
        ),
        data: (u) {
          final me = u.id == session?.userId;
          final personal = !me && !u.deleted && ref.watch(activeSupportsProvider(ServerFeatures.personalPrivacy));
          final entry = personal ? ref.watch(personalProvider)[u.id] : null;
          final nickname = entry?.nickname ?? '';
          final blocked = entry?.blocked ?? false;
          final name = nickname.isEmpty ? u.title : nickname;
          final live = ref.watch(presenceProvider(u.id)).value;
          final status = me
              ? 'это вы'
              : u.isBot
              ? 'бот'
              : lastSeenLabel(
                  online: live?.online ?? u.online,
                  lastSeen: live?.at ?? u.lastSeen,
                  hidden: u.hidesLastSeen,
                );
          final addr = displayAddress(u.address, session?.domain ?? '');
          return ListView(
            padding: readablePadding(context),
            children: [
              Center(
                child: GestureDetector(
                  onTap: u.avatarMedia == null ? null : () => _openAvatar(context, u),
                  child: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 112),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                name,
                textAlign: TextAlign.center,
                style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                status,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: (live?.online ?? u.online) && !me ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant,
                ),
              ),
              if (!u.deleted && u.links.any(isShownSocial)) ...[
                const SizedBox(height: 16),
                SocialLinksRow(links: u.links),
              ],
              const SizedBox(height: 20),
              if (!u.deleted && !blocked)
                Row(
                  children: [
                    Expanded(
                      child: me
                          ? FilledButton.tonalIcon(
                              onPressed: () => context.push('/profile'),
                              icon: const Icon(Icons.edit_outlined),
                              label: const Text('Изменить профиль'),
                            )
                          : FilledButton.icon(
                              onPressed: () => _write(context, ref, u),
                              icon: const Icon(Icons.chat_bubble_outline_rounded),
                              label: const Text('Написать'),
                            ),
                    ),
                    if (session != null) ...[
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Поделиться',
                        onPressed: () => shareProfile(context, u, session),
                        icon: const Icon(Icons.share_outlined),
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: 12),
              Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.alternate_email_rounded),
                      title: Text(addr),
                      subtitle: const Text('Имя пользователя'),
                      trailing: IconButton(
                        tooltip: 'Скопировать адрес',
                        icon: const Icon(Icons.copy_rounded, size: 20),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: u.address));
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Адрес скопирован')));
                        },
                      ),
                    ),
                    if (u.bio.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.info_outline_rounded),
                        title: SelectableText(u.bio),
                        subtitle: const Text('О себе'),
                      ),
                    if (personal) ...[
                      ListTile(
                        leading: const Icon(Icons.edit_outlined),
                        title: const Text('Имя для меня'),
                        subtitle: Text(nickname.isEmpty ? 'Задать своё имя' : 'В профиле — ${u.title}'),
                        onTap: () => editNickname(context, ref, u, nickname),
                      ),
                      ListTile(
                        leading: Icon(blocked ? Icons.lock_open_rounded : Icons.block_rounded),
                        title: Text(
                          blocked ? 'Разблокировать' : 'Заблокировать',
                          style: TextStyle(color: blocked ? t.colorScheme.primary : t.colorScheme.error),
                        ),
                        onTap: () => toggleBlock(context, ref, u.id, name, blocked),
                      ),
                    ],
                    if (!me && !u.deleted && ref.watch(activeSupportsProvider(ServerFeatures.reports)))
                      ListTile(
                        leading: Icon(Icons.flag_outlined, color: t.colorScheme.error),
                        title: Text('Пожаловаться', style: TextStyle(color: t.colorScheme.error)),
                        onTap: () {
                          final api = ref.read(apiProvider);
                          if (api == null) return;
                          unawaited(
                            showReportSheet(
                              context,
                              api: api,
                              targetType: 'user',
                              targetId: u.id,
                              targetTitle: u.title,
                              targetSubtitle: '@${u.username}',
                              avatarMedia: u.avatarMedia,
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              if (!me)
                if (ref.watch(directChatIdProvider(u.id)) case final chatId?)
                  SharedMediaSection(chatId: chatId, title: u.title),
            ],
          );
        },
      ),
    );
  }

  Future<void> _write(BuildContext context, WidgetRef ref, User u) async {
    // Чат уже есть — открываем его сразу, без сервера (и без сети).
    // go, а не push: если пришли в профиль из этого же чата, второй копии в стеке не будет.
    final s = ref.read(sessionProvider).value;
    if (s != null) {
      final existing = await ref.read(databaseProvider).directChatWith(s.id, u.id);
      if (existing != null) {
        if (context.mounted) context.go('/chat/${existing.id}');
        return;
      }
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final chat = await api.openDirect(u.address);
      if (context.mounted) context.go('/chat/${chat.id}');
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _openAvatar(BuildContext context, User u) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(u.title)),
          body: Center(
            child: InteractiveViewer(
              maxScale: 4,
              child: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 320),
            ),
          ),
        ),
      ),
    );
  }
}
