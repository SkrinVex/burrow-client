import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/public_name.dart';
import '../../widgets/panel.dart';
import 'chat_link_sheet.dart';

final _linksProvider = FutureProvider.autoDispose.family<List<ChatLink>, String>((ref, chatId) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const [];
  return api.chatLinks(chatId);
});

/// «Пригласительные ссылки» группы или канала: список, создание, отзыв.
class ChatLinksScreen extends ConsumerWidget {
  const ChatLinksScreen({super.key, required this.chatId});

  final String chatId;

  void _snack(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String _url(WidgetRef ref, String path) {
    final s = ref.read(sessionProvider).value;
    return s == null ? path : '${webOrigin(s.domain, s.apiBase)}$path';
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final opts = await showModalBottomSheet<_NewLink>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _NewLinkSheet(),
    );
    if (opts == null || !context.mounted) return;
    try {
      final link = await api.createChatLink(
        chatId,
        title: opts.title,
        expiresIn: opts.expiresIn,
        maxUses: opts.maxUses,
        approval: opts.approval,
      );
      ref.invalidate(_linksProvider(chatId));
      if (context.mounted) {
        await showChatLinkSheet(
          context,
          url: _url(ref, link.urlPath),
          title: 'Ссылка создана',
          subtitle: _describe(link),
        );
      }
    } on ApiException catch (e) {
      if (context.mounted) _snack(context, e.message);
    } catch (_) {
      if (context.mounted) _snack(context, 'Нет связи с сервером');
    }
  }

  Future<void> _revoke(BuildContext context, WidgetRef ref, ChatLink l) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отозвать ссылку?'),
        content: const Text('По ней больше нельзя будет вступить. Те, кто уже вступил, останутся.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Отозвать'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.revokeChatLink(chatId, l.code);
      ref.invalidate(_linksProvider(chatId));
    } on ApiException catch (e) {
      if (context.mounted) _snack(context, e.message);
    } catch (_) {
      if (context.mounted) _snack(context, 'Нет связи с сервером');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final links = ref.watch(_linksProvider(chatId));
    final info = ref.watch(chatInfoProvider(chatId)).value;
    final s = ref.watch(sessionProvider).value;
    final list = links.value ?? const <ChatLink>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Пригласительные ссылки')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Создать'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(_linksProvider(chatId).future),
        child: ListView(
          padding: readablePadding(context, bottom: 96),
          children: [
            if (info?.publicName != null && s != null) ...[
              const SectionLabel('Публичная ссылка'),
              Panel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.public_rounded),
                  title: Text(publicChatUrl(s.domain, s.apiBase, info!.publicName!)),
                  subtitle: Text(switch (info.joinMode) {
                    'request' => 'Вступление по заявке',
                    'invite' => 'Вступление только по приглашениям',
                    _ => 'Вступают все',
                  }),
                  trailing: const Icon(Icons.copy_rounded),
                  onTap: () => showChatLinkSheet(
                    context,
                    url: publicChatUrl(s.domain, s.apiBase, info.publicName!),
                    title: info.title,
                    subtitle: 'Публичная ссылка',
                  ),
                ),
              ),
            ],
            const SectionLabel('Ссылки-приглашения'),
            if (links.isLoading && list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (links.hasError && list.isEmpty)
              Panel(
                child: Row(
                  children: [
                    Expanded(child: Text(links.error is ApiException ? '${links.error}' : 'Не удалось загрузить')),
                    TextButton(onPressed: () => ref.invalidate(_linksProvider(chatId)), child: const Text('Повторить')),
                  ],
                ),
              )
            else if (list.isEmpty)
              Panel(
                child: Text(
                  'Ссылок пока нет. Создайте ссылку и отправьте её тем, кого хотите позвать, — '
                  'можно ограничить срок, число вступлений или одобрять каждого.',
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
              )
            else
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final l in list)
                      _LinkTile(
                        link: l,
                        onTap: l.active
                            ? () => showChatLinkSheet(
                                context,
                                url: _url(ref, l.urlPath),
                                title: l.title.isEmpty ? 'Пригласительная ссылка' : l.title,
                                subtitle: _describe(l),
                              )
                            : null,
                        onRevoke: l.revoked ? null : () => _revoke(context, ref, l),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// «3 из 10 · до 12 дек., 14:00» — сколько вступило и когда истекает.
String _describe(ChatLink l) {
  final parts = <String>[
    l.maxUses > 0 ? 'вступили ${l.uses} из ${l.maxUses}' : 'вступили ${l.uses}',
    if (l.revoked)
      'отозвана'
    else if (l.expired())
      'срок истёк'
    else if (l.expiresAt != null)
      'до ${DateFormat('d MMM, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(l.expiresAt!))}'
    else
      'бессрочно',
  ];
  return parts.join(' · ');
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({required this.link, required this.onTap, required this.onRevoke});

  final ChatLink link;
  final VoidCallback? onTap;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final dim = !link.active;
    final color = dim ? t.colorScheme.onSurfaceVariant.withValues(alpha: 0.6) : null;
    return ListTile(
      onTap: onTap,
      leading: Icon(dim ? Icons.link_off_rounded : Icons.link_rounded, color: color ?? t.colorScheme.primary),
      title: Row(
        children: [
          Flexible(
            child: Text(
              link.title.isEmpty
                  ? '…${link.code.substring(link.code.length > 6 ? link.code.length - 6 : 0)}'
                  : link.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color),
            ),
          ),
          if (link.approval) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: (color ?? t.colorScheme.primary).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('по заявке', style: TextStyle(fontSize: 11, color: color ?? t.colorScheme.primary)),
            ),
          ],
        ],
      ),
      subtitle: Text(_describe(link), style: TextStyle(color: color)),
      trailing: onRevoke == null
          ? null
          : IconButton(tooltip: 'Отозвать', icon: const Icon(Icons.block_rounded), onPressed: onRevoke),
    );
  }
}

class _NewLink {
  const _NewLink({required this.title, this.expiresIn, this.maxUses, required this.approval});

  final String title;
  final Duration? expiresIn;
  final int? maxUses;
  final bool approval;
}

class _NewLinkSheet extends StatefulWidget {
  const _NewLinkSheet();

  @override
  State<_NewLinkSheet> createState() => _NewLinkSheetState();
}

class _NewLinkSheetState extends State<_NewLinkSheet> {
  final _title = TextEditingController();
  Duration? _expires;
  int? _maxUses;
  bool _approval = false;

  static const _expiry = <(Duration?, String)>[
    (Duration(hours: 1), '1 час'),
    (Duration(days: 1), '1 день'),
    (Duration(days: 7), '7 дней'),
    (null, 'Без срока'),
  ];
  static const _uses = <(int?, String)>[(null, 'Без лимита'), (1, '1'), (10, '10'), (100, '100')];

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Widget _chips<T>(List<(T, String)> options, T value, ValueChanged<T> onChanged) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (v, label) in options)
        ChoiceChip(label: Text(label), selected: v == value, onSelected: (_) => setState(() => onChanged(v))),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Новая ссылка', style: t.textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              maxLength: 64,
              decoration: const InputDecoration(
                labelText: 'Название (видно только админам)',
                hintText: 'Например, для коллег',
              ),
            ),
            const SizedBox(height: 8),
            Text('Срок действия', style: t.textTheme.labelLarge),
            const SizedBox(height: 8),
            _chips(_expiry, _expires, (v) => _expires = v),
            const SizedBox(height: 16),
            Text('Сколько человек может вступить', style: t.textTheme.labelLarge),
            const SizedBox(height: 8),
            _chips(_uses, _maxUses, (v) => _maxUses = v),
            const SizedBox(height: 8),
            SwitchListTile(
              value: _approval,
              onChanged: (v) => setState(() => _approval = v),
              contentPadding: EdgeInsets.zero,
              title: const Text('Одобрять вступление'),
              subtitle: const Text('По ссылке приходит заявка, админ решает, принять ли'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                _NewLink(title: _title.text.trim(), expiresIn: _expires, maxUses: _maxUses, approval: _approval),
              ),
              child: const Text('Создать ссылку'),
            ),
          ],
        ),
      ),
    );
  }
}
