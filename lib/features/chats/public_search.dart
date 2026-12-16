import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/db/database.dart';
import '../../core/links/burrow_links.dart';
import '../../core/text/last_seen.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import 'chats_screen.dart' show chatTitle;

// Каждая строка запроса имеет свой экземпляр провайдера. При смене строки
// старый ответ не попадёт в новую выдачу, при быстром наборе запрос не уйдёт.
final publicChatsProvider = FutureProvider.autoDispose.family<List<LinkChatPreview>, String>((ref, query) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const [];
  if (query.isNotEmpty) await Future<void>.delayed(const Duration(milliseconds: 300));
  if (!ref.mounted) return const [];
  return api.searchPublicChats(query);
});

final _peopleProvider = FutureProvider.autoDispose.family<List<User>, String>((ref, query) async {
  final api = ref.watch(apiProvider);
  if (api == null || query.isEmpty) return const [];
  await Future<void>.delayed(const Duration(milliseconds: 300));
  if (!ref.mounted) return const [];
  return api.searchUsers(query);
});

class PublicSearchResults extends ConsumerWidget {
  const PublicSearchResults({
    super.key,
    required this.input,
    required this.browse,
    required this.onChat,
    required this.onPerson,
    required this.onExact,
  });
  final String input;
  final bool browse;
  final ValueChanged<LinkChatPreview> onChat;
  final ValueChanged<User> onPerson;
  final VoidCallback onExact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = input.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!browse && q.isEmpty) return const SizedBox.shrink();
    final directory = ref.watch(activeSupportsProvider(ServerFeatures.publicSearch));
    final chatSearch = ref.watch(activeSupportsProvider(ServerFeatures.chatSearch));
    final link = parseBurrowLinkText(q) != null;
    final address = q.contains(':');
    final name = q.replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final valid = !address && !link && name.runes.length >= 2 && name.runes.length <= 64;
    final searchChats = q.isEmpty ? directory : valid && (directory || chatSearch);
    final searchPeople = valid && directory;
    final remote = searchChats ? ref.watch(publicChatsProvider(q)) : null;
    final people = searchPeople ? ref.watch(_peopleProvider(q)) : null;
    final local = q.isEmpty || link
        ? const <ChatRow>[]
        : [
            for (final chat in ref.watch(chatsProvider).value ?? const <ChatRow>[])
              if ((!q.startsWith('@') && chatTitle(chat).toLowerCase().contains(name)) ||
                  (name.isNotEmpty && (chat.peerAddress?.split(':').first.toLowerCase().contains(name) ?? false)))
                chat,
          ];
    final localIds = local.map((c) => c.id).toSet();
    final peers = local.map((c) => c.peerId).toSet();
    final chats = [
      for (final c in remote?.value ?? const <LinkChatPreview>[])
        if (!localIds.contains(c.id)) c,
    ];
    final personal = ref.watch(personalProvider);
    final domain = ref.watch(sessionProvider).value?.domain;
    final remoteUsers = people?.value ?? const <User>[];
    final known = {...peers, for (final u in remoteUsers) u.id};
    final users = [
      if (domain != null && name.isNotEmpty && !q.startsWith('@') && !link && !address)
        for (final p in personal.values)
          if (!known.contains(p.id) && p.nickname.toLowerCase().contains(name))
            User(id: p.id, displayName: p.displayName, username: p.username, address: '@${p.username}:$domain'),
      for (final u in remoteUsers)
        if (!peers.contains(u.id)) u,
    ];
    final loading = (remote?.isLoading ?? false) || (people?.isLoading ?? false);
    final error = remote?.error ?? people?.error;
    final empty = local.isEmpty && chats.isEmpty && users.isEmpty;
    final exact = browse && (link || address || (!directory && valid && !q.contains(' ')));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (loading) SearchProgress(label: q.isEmpty ? "Загружаем каналы…" : "Ищем…"),
        if (local.isNotEmpty)
          _Section(
            title: 'Мои чаты',
            count: local.length,
            query: q,
            tile: (i) {
              final c = local[i];
              return ListTile(
                leading: Avatar(
                  title: chatTitle(c),
                  mediaId: c.peerAvatar ?? c.avatarMedia,
                  seed: c.peerId ?? c.id,
                  size: 40,
                  icon: c.type == 'saved' ? Icons.bookmark_rounded : null,
                ),
                title: Text(chatTitle(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: c.peerAddress == null
                    ? null
                    : Text(c.peerAddress!, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => context.pushReplacement('/chat/${Uri.encodeComponent(c.id)}'),
              );
            },
          ),
        if (chats.isNotEmpty)
          _Section(
            title: q.isEmpty ? 'Публичные каналы' : 'Публичные группы и каналы',
            count: chats.length,
            query: q,
            tile: (i) => _FoundTile(c: chats[i], onTap: () => onChat(chats[i])),
          ),
        if (users.isNotEmpty)
          _Section(
            title: 'Люди',
            count: users.length,
            query: q,
            tile: (i) {
              final user = users[i];
              final nick = personal[user.id]?.nickname ?? "";
              return ListTile(
                leading: Avatar(title: user.title, seed: user.id, mediaId: user.avatarMedia, size: 40),
                title: Text(nick.isEmpty ? user.title : nick, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('@${user.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: 'Профиль',
                  icon: const Icon(Icons.person_outline_rounded),
                  onPressed: () => context.push('/user/${Uri.encodeComponent(user.address)}'),
                ),
                onTap: () => personal[user.id]?.blocked == true
                    ? context.push('/user/${Uri.encodeComponent(user.address)}')
                    : onPerson(user),
              );
            },
          ),
        if (exact)
          ListTile(
            leading: const Icon(Icons.arrow_forward_rounded),
            title: Text(link ? 'Открыть ссылку' : 'Открыть по адресу'),
            onTap: onExact,
          ),
        if (error != null)
          TextButton.icon(
            onPressed: () {
              if (remote?.hasError == true) ref.invalidate(publicChatsProvider(q));
              if (people?.hasError == true) ref.invalidate(_peopleProvider(q));
            },
            icon: const Icon(Icons.refresh_rounded),
            label: Text(
              error is ApiException && error.status == 429
                  ? 'Слишком много запросов. Повторить позже'
                  : 'Не все результаты загружены. Повторить',
            ),
          )
        else if (!loading && empty && !exact && (browse || valid))
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              q.isEmpty || name.runes.length < 2
                  ? 'Введите хотя бы два символа'
                  : name.runes.length > 64
                  ? 'Сократите запрос до 64 символов'
                  : !directory
                  ? 'Сервер поддерживает поиск людей только по точному адресу'
                  : 'Ничего не найдено',
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}

class _Section extends StatefulWidget {
  _Section({required this.title, required this.count, required String query, required this.tile})
    : super(key: ValueKey((title, query)));
  final String title;
  final int count;
  final Widget Function(int) tile;
  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) {
    final count = _expanded ? widget.count : widget.count.clamp(0, 4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(widget.title),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < count; i++) widget.tile(i),
              if (count < widget.count)
                TextButton(
                  onPressed: () => setState(() => _expanded = true),
                  child: Text('Показать все (${widget.count})'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Строка выдачи: аватарка, название, @имя и сколько участников.
class _FoundTile extends StatelessWidget {
  const _FoundTile({required this.c, required this.onTap});

  final LinkChatPreview c;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final channel = c.type == 'channel';
    return ListTile(
      onTap: onTap,
      leading: Avatar(title: c.title, seed: c.id, mediaId: c.avatarMedia, size: 40),
      title: Row(
        children: [
          Icon(
            channel ? Icons.campaign_outlined : Icons.group_outlined,
            size: 16,
            color: t.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(c.title.isEmpty ? 'Без названия' : c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      subtitle: Text(
        [if (c.publicName != null) '@${c.publicName}', membersLabel(c.membersCount, channel: channel)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: c.isMember ? Text('вы здесь', style: TextStyle(color: t.colorScheme.primary, fontSize: 12)) : null,
    );
  }
}

class SearchProgress extends StatelessWidget {
  const SearchProgress({super.key, this.label = 'Ищем…'});
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Material(
          color: c.surfaceContainer,
          shape: StadiumBorder(side: BorderSide(color: c.outlineVariant)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 28,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          strokeCap: StrokeCap.round,
                          backgroundColor: c.primary.withValues(alpha: .13),
                          color: c.primary,
                          value: MediaQuery.disableAnimationsOf(context) ? 0.7 : null,
                        ),
                      ),
                      Icon(Icons.search_rounded, color: c.primary, size: 17),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(label, style: t.textTheme.labelLarge?.copyWith(color: c.onSurface)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
