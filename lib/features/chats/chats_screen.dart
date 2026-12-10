import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/db/database.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/avatar.dart';

String chatTitle(ChatRow c) => switch (c.type) {
  'saved' => 'Избранное',
  'direct' => c.peerName ?? c.peerAddress ?? 'Личный чат',
  _ => c.title.isEmpty ? 'Без названия' : c.title,
};

/// Подзаголовок, как в Telegram: видно, что происходит с соединением.
String? connLabel(ConnState? s) => switch (s) {
  ConnState.connecting || ConnState.disconnected => 'Соединение…',
  ConnState.syncing => 'Обновление…',
  _ => null,
};

class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chats = ref.watch(chatsProvider);
    final conn = connLabel(ref.watch(connStateProvider).value);
    return Scaffold(
      appBar: AppBar(
        title: Text(conn ?? 'Burrow'),
        actions: [
          IconButton(
            tooltip: 'Настройки',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Новый чат',
        onPressed: () => context.push('/new'),
        child: const Icon(Icons.edit_outlined),
      ),
      body: chats.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (list) => list.isEmpty
            ? const _Empty()
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) => _ChatTile(chat: list[i]),
              ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          'Пока пусто. Напишите кому-нибудь: @имя на этом сервере или @имя@домен на другом.',
          textAlign: TextAlign.center,
          style: t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat});

  final ChatRow chat;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final title = chatTitle(chat);
    final time = chat.lastAt == 0 ? '' : _time(DateTime.fromMillisecondsSinceEpoch(chat.lastAt));
    return ListTile(
      onTap: () => context.push('/chat/${chat.id}'),
      leading: Avatar(title: title, icon: chat.type == 'saved' ? Icons.bookmark_outline : null),
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Text(time, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
            child: Text(
              chat.lastText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
          if (chat.unreadMentions > 0) const _Badge(text: '@'),
          if (chat.unread > 0) _Badge(text: '${chat.unread}'),
        ],
      ),
    );
  }

  static String _time(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return DateFormat.Hm().format(d);
    return DateFormat('dd.MM').format(d);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      constraints: const BoxConstraints(minWidth: 22),
      decoration: BoxDecoration(color: s.primary, borderRadius: BorderRadius.circular(11)),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: s.onPrimary, fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}
