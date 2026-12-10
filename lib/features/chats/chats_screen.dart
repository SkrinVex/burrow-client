import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/db/database.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/avatar.dart';
import '../../widgets/burrow_logo.dart';
import '../settings/push_settings.dart';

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

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  @override
  void initState() {
    super.initState();
    // Первый запуск на телефоне с Google и ntfy — спросить, через что слать пуши.
    WidgetsBinding.instance.addPostFrameCallback((_) => askPushChoiceOnce(context));
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final conn = connLabel(ref.watch(connStateProvider).value);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Row(
          children: [
            const BurrowLogo(size: 30),
            const SizedBox(width: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Text(conn ?? 'Burrow', key: ValueKey(conn)),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Настройки',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => context.push('/settings'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Новый чат',
        onPressed: () => context.push('/new'),
        child: const Icon(Icons.edit_rounded),
      ),
      body: chats.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Text('Не удалось открыть чаты', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
        ),
        data: (list) => list.isEmpty
            ? const _Empty()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(10, 12, 10, 96),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BurrowLogo(size: 72),
            const SizedBox(height: 16),
            Text('Чатов пока нет', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Новый чат — кнопка внизу',
              textAlign: TextAlign.center,
              style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Строка чата — плавающая карточка: не касается краёв экрана, скруглена целиком.
class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat});

  final ChatRow chat;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final title = chatTitle(chat);
    final time = chat.lastAt == 0 ? '' : _time(DateTime.fromMillisecondsSinceEpoch(chat.lastAt));
    final unread = chat.unread > 0;
    return Material(
      color: t.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.tile),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/chat/${chat.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          child: Row(
            children: [
              Avatar(
                title: title,
                seed: chat.peerId ?? chat.id,
                size: 52,
                icon: chat.type == 'saved' ? Icons.bookmark_rounded : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (chat.type == 'group' || chat.type == 'channel')
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              chat.type == 'channel' ? Icons.campaign_rounded : Icons.group_rounded,
                              size: 16,
                              color: t.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          time,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: unread ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant,
                            fontWeight: unread ? FontWeight.w700 : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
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
                        if (unread) _Badge(text: chat.unread > 999 ? '999+' : '${chat.unread}'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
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
      decoration: BoxDecoration(color: s.primary, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: s.onPrimary, fontSize: 12, fontWeight: FontWeight.w800),
      ),
    );
  }
}
