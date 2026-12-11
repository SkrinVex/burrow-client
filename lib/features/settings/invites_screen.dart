import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';

final _invitesProvider = FutureProvider.autoDispose<List<Invite>>((ref) async {
  final api = ref.watch(apiProvider);
  return api == null ? const [] : api.invites();
});

/// Приглашения на сервер: создать, скопировать, отозвать (для администратора сервера).
/// Режим регистрации: от него зависит, нужны ли вообще приглашения.
final _registrationProvider = FutureProvider.autoDispose<String?>((ref) async {
  final api = ref.watch(apiProvider);
  if (api == null) return null;
  final all = await api.serverSettings();
  return all.where((s) => s.key == 'registration').firstOrNull?.value as String?;
});

class InvitesScreen extends ConsumerWidget {
  const InvitesScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final choice = await showModalBottomSheet<(int, int)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('Для одного человека'),
              subtitle: const Text('Действует неделю'),
              onTap: () => Navigator.pop(context, (1, 168)),
            ),
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: const Text('Для компании до 10 человек'),
              subtitle: const Text('Действует неделю'),
              onTap: () => Navigator.pop(context, (10, 168)),
            ),
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: const Text('Без ограничений на месяц'),
              subtitle: const Text('Сколько угодно регистраций, 30 дней'),
              onTap: () => Navigator.pop(context, (0, 720)),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    try {
      final inv = await api.createInvite(maxUses: choice.$1, ttlHours: choice.$2);
      ref.invalidate(_invitesProvider);
      if (context.mounted) await _share(context, ref, inv);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  String _text(String domain, Invite inv) =>
      'Приглашаю в Burrow. Скачай приложение, укажи сервер $domain и код приглашения: ${inv.code}';

  Future<void> _share(BuildContext context, WidgetRef ref, Invite inv) async {
    final domain = ref.read(sessionProvider).value?.domain ?? '';
    await Clipboard.setData(ClipboardData(text: _text(domain, inv)));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Приглашение скопировано — отправьте его человеку')));
    }
  }

  Future<void> _revoke(BuildContext context, WidgetRef ref, Invite inv) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отозвать приглашение?'),
        content: Text('По коду ${inv.code} больше нельзя будет зарегистрироваться.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Отозвать')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.revokeInvite(inv.code);
      ref.invalidate(_invitesProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final res = ref.watch(_invitesProvider);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Приглашения')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Пригласить'),
      ),
      body: ListView(
        padding: readablePadding(context, bottom: 96),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(switch (ref.watch(_registrationProvider).value) {
              'closed' =>
                'Регистрация на сервере сейчас закрыта: по этим кодам никто не зарегистрируется, '
                    'пока вы её не откроете (Настройки → Управление сервером).',
              'open' =>
                'Регистрация сейчас открыта всем — код не обязателен. '
                    'Коды пригодятся, если снова переключите на «по приглашениям».',
              _ =>
                'Регистрация на сервере — только по приглашению. Создайте код и отправьте его человеку: '
                    'при регистрации он введёт адрес сервера и этот код.',
            }, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ),
          const SizedBox(height: 12),
          res.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Panel(
              child: Text(
                e is ApiException && e.status == 403
                    ? 'Приглашения создаёт только администратор сервера.'
                    : 'Не удалось загрузить приглашения',
              ),
            ),
            data: (list) => list.isEmpty
                ? const Panel(child: Text('Действующих приглашений нет'))
                : Panel(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: [
                        for (final inv in list)
                          ListTile(
                            leading: const Icon(Icons.confirmation_number_outlined),
                            title: SelectableText(inv.code, style: const TextStyle(fontFamily: 'monospace')),
                            subtitle: Text(_describe(inv)),
                            onTap: () => _share(context, ref, inv),
                            trailing: IconButton(
                              tooltip: 'Отозвать',
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () => _revoke(context, ref, inv),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static String _describe(Invite inv) {
    final uses = inv.maxUses == 0 ? 'использовано ${inv.uses}' : 'использовано ${inv.uses} из ${inv.maxUses}';
    final exp = inv.expiresAt == null
        ? 'бессрочно'
        : 'до ${DateFormat('d MMMM, HH:mm').format(DateTime.fromMillisecondsSinceEpoch(inv.expiresAt!))}';
    return '$uses · $exp';
  }
}
