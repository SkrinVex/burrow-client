import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// Открыть аккаунт и вернуться к его списку чатов.
Future<void> switchAccount(BuildContext context, WidgetRef ref, String id) async {
  await ref.read(sessionsProvider.notifier).switchTo(id);
  if (context.mounted) context.go('/');
}

/// Войти ещё в один аккаунт — на этом же или другом сервере.
/// [server] — подставить адрес сервера (открыли ссылку на сервер, где аккаунта нет).
void addAccount(BuildContext context, {String? server}) =>
    context.push(server == null ? '/server?add=1' : '/server?add=1&domain=${Uri.encodeQueryComponent(server)}');

/// Строка аккаунта: аватарка, имя, адрес, непрочитанное.
class AccountTile extends ConsumerWidget {
  const AccountTile({super.key, required this.account, required this.active, this.onTap, this.trailing});

  final AccountInfo account;
  final bool active;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final me = ref.watch(accountUserProvider(account.id)).value;
    final unread = active ? 0 : ref.watch(unreadForProvider(account.id)).value ?? 0;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Avatar(
            title: me?.title ?? account.username,
            seed: account.userId,
            mediaId: me?.avatarMedia,
            account: account.id,
            size: 42,
          ),
          if (active)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                decoration: BoxDecoration(
                  color: t.colorScheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.colorScheme.surfaceContainer, width: 2),
                ),
                padding: const EdgeInsets.all(1),
                child: Icon(Icons.check_rounded, size: 13, color: t.colorScheme.onPrimary),
              ),
            ),
        ],
      ),
      title: Text(me?.title ?? '@${account.username}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '@${account.username}:${account.domain}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [if (unread > 0) UnreadBadge(unread), ?trailing]),
    );
  }
}

class UnreadBadge extends StatelessWidget {
  const UnreadBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: s.primary, borderRadius: BorderRadius.circular(11)),
      child: Text(
        count > 999 ? '999+' : '$count',
        textAlign: TextAlign.center,
        style: TextStyle(color: s.onPrimary, fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Аккаунты в настройках: переключение, выход из любого, добавление.
class AccountsPanel extends ConsumerWidget {
  const AccountsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value;
    if (sessions == null) return const SizedBox.shrink();
    final activeId = sessions.active?.id;
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final a in sessions.all)
            AccountTile(
              account: a,
              active: a.id == activeId,
              onTap: a.id == activeId ? null : () => switchAccount(context, ref, a.id),
              trailing: PopupMenuButton<String>(
                tooltip: 'Ещё',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (_) => confirmLogout(context, ref, a),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'logout',
                    child: ListTile(
                      leading: Icon(Icons.logout_rounded),
                      title: Text('Выйти'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            leading: const SizedBox(width: 42, child: Icon(Icons.person_add_alt_1_rounded)),
            title: const Text('Добавить аккаунт'),
            subtitle: const Text('На этом или другом сервере'),
            onTap: () => addAccount(context),
          ),
        ],
      ),
    );
  }
}

/// Выйти из аккаунта [a] (по умолчанию — из открытого).
Future<void> confirmLogout(BuildContext context, WidgetRef ref, [AccountInfo? a]) async {
  final sessions = ref.read(sessionsProvider).value;
  final acc = a ?? sessions?.active;
  if (acc == null) return;
  final others = (sessions?.all.length ?? 1) > 1;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Выйти из @${acc.username}?'),
      content: Text(
        'Переписка этого аккаунта и скачанные файлы будут удалены с устройства. На сервере всё останется — '
        'после входа история загрузится снова.${others ? '\n\nДругие аккаунты останутся.' : ''}',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Выйти'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final wasActive = acc.id == sessions?.active?.id;
  await ref.read(sessionsProvider.notifier).logout(acc.id);
  // Вышли из открытого, а другие остались — к списку чатов следующего.
  if (wasActive && others && context.mounted) context.go('/');
}

/// Быстрый переключатель снизу (из списка чатов), как в Telegram.
Future<void> showAccountSwitcher(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _Switcher(host: context),
);

class _Switcher extends ConsumerWidget {
  const _Switcher({required this.host});

  /// Экран, откуда открыли шторку: она сама закрывается до перехода.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value;
    final t = Theme.of(context);
    if (sessions == null) return const SizedBox.shrink();
    final activeId = sessions.active?.id;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Аккаунты', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final a in sessions.all)
                    AccountTile(
                      account: a,
                      active: a.id == activeId,
                      onTap: () {
                        Navigator.pop(context);
                        if (a.id != activeId) switchAccount(host, ref, a.id);
                      },
                    ),
                ],
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: const SizedBox(width: 42, child: Icon(Icons.person_add_alt_1_rounded)),
              title: const Text('Добавить аккаунт'),
              onTap: () {
                Navigator.pop(context);
                addAccount(host);
              },
            ),
          ],
        ),
      ),
    );
  }
}
