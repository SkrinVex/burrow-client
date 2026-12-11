import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/last_seen.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// Профиль пользователя: как в Telegram — аватарка, имя, «был в сети», адрес, о себе.
final userProvider = FutureProvider.autoDispose.family<User, String>((ref, address) async {
  final api = ref.watch(apiProvider);
  if (api == null) throw ApiException(0, 'network', 'Нет связи с сервером');
  return api.user(address);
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
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
            children: [
              Center(
                child: GestureDetector(
                  onTap: u.avatarMedia == null ? null : () => _openAvatar(context, u),
                  child: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 112),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                u.title,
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
              const SizedBox(height: 20),
              if (!me)
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _write(context, ref, u),
                        icon: const Icon(Icons.chat_bubble_outline_rounded),
                        label: const Text('Написать'),
                      ),
                    ),
                  ],
                ),
              if (me)
                FilledButton.tonalIcon(
                  onPressed: () => context.push('/profile'),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Изменить профиль'),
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
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _write(BuildContext context, WidgetRef ref, User u) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final chat = await api.openDirect(u.address);
      if (context.mounted) unawaited(context.push('/chat/${chat.id}'));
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
