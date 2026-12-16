import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../voice_room/activity.dart';
import '../../app/theme.dart';
import '../../app/server_features.dart';
import '../../core/api/server_features.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/avatar.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/skeleton.dart';
import '../settings/accounts.dart';
import '../settings/push_settings.dart';
import '../update/update_required.dart';
import '../reports/warnings.dart';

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
    final openReports = ref.watch(openReportsCountProvider).value ?? 0;
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Row(
          children: [
            const BurrowLogo(size: 30),
            const SizedBox(width: 12),
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(conn ?? 'Burrow', key: ValueKey(conn), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Поиск',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => context.push('/search'),
          ),
          const _AccountButton(),
          // Долгое нажатие — переключатель аккаунтов, как в Telegram.
          GestureDetector(
            onLongPress: () => showAccountSwitcher(context),
            child: IconButton(
              tooltip: 'Настройки',
              icon: Badge(
                isLabelVisible: openReports > 0,
                label: Text('$openReports'),
                child: const Icon(Icons.tune_rounded),
              ),
              onPressed: () => context.push('/settings'),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Новый чат',
        onPressed: () => context.push('/new'),
        child: const Icon(Icons.edit_rounded),
      ),
      body: Column(
        children: [
          const SecurityBanner(),
          const WarningBanner(),
          const UpdateBanner(),
          Expanded(child: _list(chats, t)),
        ],
      ),
    );
  }

  Widget _list(AsyncValue<List<ChatRow>> chats, ThemeData t) => chats.when(
    loading: () => const ChatListSkeleton(),
    error: (e, _) => Center(
      child: Text('Не удалось открыть чаты', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
    ),
    data: (list) => list.isEmpty
        ? const _Empty()
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 96),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (_, i) => _ChatTile(chat: list[i], myId: ref.watch(sessionProvider).value?.userId),
          ),
  );
}

/// Плашка над списком чатов: тревога о безопасности аккаунта (account.security),
/// пока человек не нажмёт «Понятно».
class SecurityBanner extends ConsumerWidget {
  const SecurityBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alert = ref.watch(activeSecurityAlertProvider);
    final t = Theme.of(context);
    final c = t.colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: alert == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Material(
                color: c.errorContainer,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.gpp_maybe_rounded, color: c.onErrorContainer),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  alert.title,
                                  style: t.textTheme.titleSmall?.copyWith(
                                    color: c.onErrorContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_alertTime(alert.at)}. ${alert.advice}',
                                  style: t.textTheme.bodySmall?.copyWith(color: c.onErrorContainer),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: c.onErrorContainer),
                            onPressed: () {
                              final id = ref.read(sessionProvider).value?.id;
                              if (id != null) ref.read(securityAlertsProvider.notifier).dismiss(id);
                              context.push('/settings');
                            },
                            child: const Text('Настройки'),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: c.onErrorContainer),
                            onPressed: () {
                              final id = ref.read(sessionProvider).value?.id;
                              if (id != null) ref.read(securityAlertsProvider.notifier).dismiss(id);
                            },
                            child: const Text('Понятно'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// «Сегодня в 14:05» / «12 дек. в 9:30» — когда случилось.
String _alertTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = d.year == now.year && d.month == now.month && d.day == now.day;
  return today ? 'Сегодня в ${DateFormat('HH:mm').format(d)}' : DateFormat("d MMM 'в' HH:mm", 'ru').format(d);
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
class _ChatTile extends ConsumerWidget {
  const _ChatTile({required this.chat, required this.myId});

  final ChatRow chat;
  final String? myId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final title = chatTitle(chat);
    final time = chat.lastAt == 0 ? '' : _time(DateTime.fromMillisecondsSinceEpoch(chat.lastAt));
    final unread = chat.unread > 0;
    final muted = isChatMuted(chat.mutedUntil, DateTime.now().millisecondsSinceEpoch);
    final draft = ref.watch(draftsProvider.select((d) => d.value?[chat.id]))?.replaceAll('\n', ' ').trim();
    final mineLast = chat.lastSenderId != null && chat.lastSenderId == myId && chat.type != 'saved';
    final online = chat.type == 'direct' && chat.peerId != null
        ? ref.watch(presenceProvider(chat.peerId!)).value?.online ?? false
        : false;
    return Material(
      color: t.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.tile),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/chat/${chat.id}'),
        onLongPress: () => _menu(context, ref),
        onSecondaryTap: () => _menu(context, ref),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          child: Row(
            children: [
              Avatar(
                title: title,
                seed: chat.peerId ?? chat.id,
                size: 52,
                mediaId: chat.avatarMedia ?? chat.peerAvatar,
                online: online,
                icon: chat.type == 'saved' ? Icons.bookmark_rounded : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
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
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (chat.type == 'group') VoiceActivity(chat.id),
                              if (muted)
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Icon(
                                    Icons.volume_off_rounded,
                                    size: 15,
                                    color: t.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (mineLast && chat.lastChatSeq > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              chat.peerReadUpTo >= chat.lastChatSeq ? Icons.done_all_rounded : Icons.done_rounded,
                              size: 16,
                              color: t.colorScheme.primary,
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
                          child: Text.rich(
                            TextSpan(
                              children: [
                                if (draft != null && draft.isNotEmpty) ...[
                                  TextSpan(
                                    text: 'Черновик: ',
                                    style: TextStyle(color: t.colorScheme.error),
                                  ),
                                  TextSpan(text: draft),
                                ] else ...[
                                  if (mineLast && chat.lastText.isNotEmpty)
                                    TextSpan(
                                      text: 'Вы: ',
                                      style: TextStyle(color: t.colorScheme.onSurface),
                                    ),
                                  TextSpan(text: chat.lastText),
                                ],
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                          ),
                        ),
                        if (chat.unreadMentions > 0) const _Badge(text: '@'),
                        if (unread) _Badge(text: chat.unread > 999 ? '999+' : '${chat.unread}', muted: muted),
                        if (!unread && chat.pinned)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(Icons.push_pin_rounded, size: 16, color: t.colorScheme.onSurfaceVariant),
                          ),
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

  /// Сегодня — время, на этой неделе — день недели, раньше — дата.
  static String _time(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return DateFormat.Hm().format(d);
    if (today.difference(day).inDays < 7) return DateFormat.E().format(d);
    if (d.year == now.year) return DateFormat('d MMM').format(d);
    return DateFormat('dd.MM.yy').format(d);
  }

  Future<bool?> _confirmHistory(BuildContext context, String action) async {
    final leave = action == 'leave';
    final remove = action == 'remove';
    final channel = chat.type == 'channel';
    final direct = chat.type == 'direct';
    final title = leave
        ? (channel ? 'Покинуть канал' : 'Выйти из группы')
        : remove
        ? 'Удалить чат'
        : 'Очистить историю';
    var both = false;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text('$title?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(chatTitle(chat), style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 10),
                Text(
                  leave
                      ? 'Чат исчезнет из списка. Чтобы вернуться, потребуется снова вступить.'
                      : remove
                      ? (both
                            ? 'Чат и вся переписка исчезнут у вас и собеседника.'
                            : 'Чат и история исчезнут на всех ваших устройствах. Новое сообщение вернёт чат без старой переписки.')
                      : (both
                            ? 'История исчезнет у обоих. Сам чат останется.'
                            : 'История исчезнет на всех ваших устройствах. Сам чат останется.'),
                ),
                if (direct)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Также у собеседника'),
                    value: both,
                    onChanged: (v) => setDialog(() => both = v ?? false),
                  ),
                if (!leave) const Text('Отменить это действие нельзя.'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, both),
              child: Text(
                both ? (remove ? 'Удалить у обоих' : 'Очистить у обоих') : title,
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref) async {
    final history = ref.read(activeSupportsProvider(ServerFeatures.chatHistory));
    final api = ref.read(apiProvider);
    if (api == null) return;
    final muted = isChatMuted(chat.mutedUntil, DateTime.now().millisecondsSinceEpoch);
    final pins = ref.read(chatsProvider).value?.where((c) => c.pinned).toList() ?? <ChatRow>[];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: Icon(chat.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
              title: Text(chat.pinned ? 'Открепить' : 'Закрепить'),
              onTap: () => Navigator.pop(context, 'pin'),
            ),
            if (chat.pinned && pins.length > 1 && pins.every((c) => (c.pinPosition ?? 0) > 0))
              ListTile(
                leading: const Icon(Icons.reorder_rounded),
                title: const Text('Порядок закреплений'),
                onTap: () => Navigator.pop(context, 'order'),
              ),
            if (chat.type != 'saved')
              ListTile(
                leading: Icon(muted ? Icons.volume_up_rounded : Icons.volume_off_rounded),
                title: Text(muted ? 'Включить звук' : 'Без звука'),
                onTap: () => Navigator.pop(context, 'mute'),
              ),
            if (chat.unread > 0)
              ListTile(
                leading: const Icon(Icons.mark_chat_read_outlined),
                title: const Text('Прочитать'),
                onTap: () => Navigator.pop(context, 'read'),
              ),
            if (history)
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('Очистить историю'),
                onTap: () => Navigator.pop(context, 'clear'),
              ),
            if (history && chat.type == 'direct')
              ListTile(
                leading: const Icon(Icons.delete_outline),
                textColor: Theme.of(context).colorScheme.error,
                title: const Text('Удалить чат'),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
            if ((chat.type == 'group' || chat.type == 'channel') && chat.role != 'owner')
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                textColor: Theme.of(context).colorScheme.error,
                title: Text(chat.type == 'channel' ? 'Покинуть канал' : 'Выйти из группы'),
                onTap: () => Navigator.pop(context, 'leave'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || api != ref.read(apiProvider)) return;
    try {
      switch (action) {
        case 'clear':
        case 'remove':
        case 'leave':
          final both = await _confirmHistory(context, action!);
          if (both == null || !context.mounted || api != ref.read(apiProvider)) return;
          if (action == 'leave') {
            await api.removeMember(chat.id);
          } else {
            await api.changeHistory(chat.id, remove: action == 'remove', both: both);
          }
          if (context.mounted && api == ref.read(apiProvider)) {
            try {
              await ref.read(engineProvider)?.catchUp();
            } catch (_) {
              /* Событие также придёт при восстановлении связи. */
            }
          }
        case 'order':
          final order = await showModalBottomSheet<List<String>>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (_) => PinOrderSheet(chats: pins),
          );
          if (order != null && context.mounted && api == ref.read(apiProvider)) {
            await api.chatPrefs(chat.id, pinOrder: order);
          }
        case 'pin':
          await api.chatPrefs(chat.id, pinned: !chat.pinned);
        case 'mute':
          await api.chatPrefs(chat.id, mutedUntil: muted ? 0 : -1);
        case 'read':
          await ref.read(engineProvider)?.markRead(chat.id, chat.lastChatSeq);
      }
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
      }
    }
  }
}

class PinOrderSheet extends StatefulWidget {
  const PinOrderSheet({super.key, required this.chats});

  final List<ChatRow> chats;

  @override
  State<PinOrderSheet> createState() => _PinOrderSheetState();
}

class _PinOrderSheetState extends State<PinOrderSheet> {
  late final _pins = [...widget.chats];

  @override
  Widget build(BuildContext context) {
    final changed = _pins.indexed.any((entry) => entry.$2.id != widget.chats[entry.$1].id);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Порядок закреплений', style: Theme.of(context).textTheme.titleLarge),
            Flexible(
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: _pins.length,
                onReorderItem: (from, to) => setState(() => _pins.insert(to, _pins.removeAt(from))),
                itemBuilder: (context, i) => ListTile(
                  key: ValueKey(_pins[i].id),
                  leading: Text('${i + 1}'),
                  title: Text(chatTitle(_pins[i]), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.drag_handle_rounded, semanticLabel: 'Переместить'),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: changed ? () => Navigator.pop(context, [for (final c in _pins) c.id]) : null,
                child: const Text('Сохранить'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, this.muted = false});

  final String text;
  final bool muted; // чат без звука — счётчик серый, как в Telegram

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      constraints: const BoxConstraints(minWidth: 22),
      decoration: BoxDecoration(color: muted ? s.outline : s.primary, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: muted ? s.surface : s.onPrimary, fontSize: 12, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// Аватарка открытого аккаунта — видна, когда аккаунтов несколько. Точка —
/// непрочитанное в других аккаунтах. Нажатие открывает переключатель.
class _AccountButton extends ConsumerWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value;
    final active = sessions?.active;
    if (sessions == null || active == null || sessions.all.length < 2) return const SizedBox.shrink();
    final me = ref.watch(accountUserProvider(active.id)).value;
    final othersUnread = sessions.all.any(
      (a) => a.id != active.id && (ref.watch(unreadForProvider(a.id)).value ?? 0) > 0,
    );
    final s = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: 'Аккаунты',
      onPressed: () => showAccountSwitcher(context),
      icon: Badge(
        isLabelVisible: othersUnread,
        backgroundColor: s.primary,
        smallSize: 10,
        child: Avatar(
          title: me?.title ?? active.username,
          seed: active.userId,
          mediaId: me?.avatarMedia,
          account: active.id,
          size: 30,
        ),
      ),
    );
  }
}
