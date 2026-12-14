import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/db/database.dart';
import '../../core/text/public_name.dart' show webOrigin;
import '../../widgets/member_tag.dart';
import '../../widgets/panel.dart';
import '../links/share_links.dart' show publicChatUrl, shareInvite, sharePublicChat;

final _linksProvider = FutureProvider.autoDispose.family<List<ChatLink>, String>((ref, chatId) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const [];
  return api.chatLinks(chatId);
});

/// Пригласительные ссылки группы или канала: список, создание, правка тегов/привилегий и отзыв.
class ChatLinksScreen extends ConsumerWidget {
  const ChatLinksScreen({super.key, required this.chatId});

  final String chatId;

  void _snack(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String _origin(WidgetRef ref) {
    final api = ref.read(apiProvider);
    if (api != null) return api.origin;
    final s = ref.read(sessionProvider).value;
    return s == null ? '' : webOrigin(s.domain, s.apiBase);
  }

  Future<void> _create(
    BuildContext context,
    WidgetRef ref, {
    required ChatRow? chat,
    required String chatTitle,
    required bool channel,
    required bool supportsPrivs,
  }) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final opts = await showModalBottomSheet<_LinkFormResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LinkEditorSheet(
        supportsPrivileges: supportsPrivs,
        channel: channel,
        isOwner: chat?.role == 'owner',
        actorIsAdmin: chat?.isChatAdmin ?? false,
        actorPrivileges: chat?.privilegesList.toSet() ?? const {},
      ),
    );
    if (opts == null || !context.mounted) return;
    try {
      final link = await api.createChatLink(
        chatId,
        title: opts.title,
        expiresIn: (opts.expiresInSec ?? 0) > 0 ? Duration(seconds: opts.expiresInSec!) : null,
        maxUses: opts.maxUses > 0 ? opts.maxUses : null,
        approval: opts.approval,
        grantRole: supportsPrivs && opts.grantAdmin ? 'admin' : null,
        tag: supportsPrivs && opts.tag.isNotEmpty ? opts.tag : null,
        tagColor: supportsPrivs && opts.tag.isNotEmpty && opts.tagColor.isNotEmpty ? opts.tagColor : null,
        privileges: supportsPrivs && !channel && !opts.grantAdmin && opts.privileges.isNotEmpty
            ? opts.privileges
            : null,
      );
      ref.invalidate(_linksProvider(chatId));
      if (context.mounted) {
        await shareInvite(
          context,
          origin: _origin(ref),
          code: link.code,
          title: chatTitle.isEmpty ? (link.title.isEmpty ? 'Пригласительная ссылка' : link.title) : chatTitle,
          subtitle: link.title.isEmpty
              ? _describe(link, channel: channel)
              : '${link.title} · ${_describe(link, channel: channel)}',
        );
      }
    } on ApiException catch (e) {
      if (context.mounted) _snack(context, e.message);
    } catch (_) {
      if (context.mounted) _snack(context, 'Нет связи с сервером');
    }
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    ChatLink link, {
    required ChatRow? chat,
    required bool channel,
    required bool supportsPrivs,
  }) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final actorPrivs = chat?.privilegesList.toSet() ?? const <String>{};
    final actorIsAdmin = chat?.isChatAdmin ?? false;
    final isOwner = chat?.role == 'owner';
    final opts = await showModalBottomSheet<_LinkFormResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LinkEditorSheet(
        initial: link,
        supportsPrivileges: supportsPrivs,
        channel: channel,
        isOwner: isOwner,
        actorIsAdmin: actorIsAdmin,
        actorPrivileges: actorPrivs,
      ),
    );
    if (opts == null || !context.mounted) return;
    final newGrantRole = opts.grantAdmin ? 'admin' : '';
    final canSendPrivs =
        supportsPrivs && !channel && !opts.grantAdmin && (actorIsAdmin || link.privileges.every(actorPrivs.contains));
    try {
      await api.updateChatLink(
        chatId,
        link.code,
        expiresInSec: opts.expiresInSec,
        maxUses: opts.maxUses,
        approval: opts.approval,
        title: opts.title,
        grantRole: supportsPrivs && isOwner && newGrantRole != link.grantRole ? newGrantRole : null,
        tag: supportsPrivs ? opts.tag : null,
        tagColor: supportsPrivs ? (opts.tag.isEmpty ? '' : opts.tagColor) : null,
        privileges: canSendPrivs ? opts.privileges : (supportsPrivs && !channel && opts.grantAdmin ? const [] : null),
      );
      ref.invalidate(_linksProvider(chatId));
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
    final chat = ref.watch(chatProvider(chatId)).value;
    final api = ref.watch(apiProvider);
    final s = ref.watch(sessionProvider).value;
    final supportsPrivs = ref.watch(activeSupportsProvider(ServerFeatures.linkPrivileges));
    final channel = (info?.type ?? chat?.type) == 'channel';
    final origin = api?.origin ?? (s == null ? '' : webOrigin(s.domain, s.apiBase));
    final chatTitle = info?.title.isNotEmpty == true ? info!.title : (chat?.title ?? '');
    final list = links.value ?? const <ChatLink>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Пригласительные ссылки')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            _create(context, ref, chat: chat, chatTitle: chatTitle, channel: channel, supportsPrivs: supportsPrivs),
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Создать'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(_linksProvider(chatId).future),
        child: ListView(
          padding: readablePadding(context, bottom: 96),
          children: [
            if (info?.publicName != null && origin.isNotEmpty) ...[
              const SectionLabel('Публичная ссылка'),
              Panel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.public_rounded),
                  title: Text(publicChatUrl(origin, info!.publicName!)),
                  subtitle: Text(switch (info.joinMode) {
                    'request' => channel ? 'Подписка по заявке' : 'Вступление по заявке',
                    'invite' => channel ? 'Подписка только по приглашениям' : 'Вступление только по приглашениям',
                    _ => channel ? 'Подписываются все' : 'Вступают все',
                  }),
                  trailing: const Icon(Icons.copy_rounded),
                  onTap: () => sharePublicChat(
                    context,
                    origin: origin,
                    publicName: info.publicName!,
                    title: chatTitle.isEmpty ? '@${info.publicName}' : chatTitle,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Text(
                  channel
                      ? 'Публичная ссылка — подписавшиеся по ней становятся обычными подписчиками без специальных тегов и прав.'
                      : 'Публичная ссылка — вступившие по ней становятся обычными участниками без специальных тегов и прав.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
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
                  channel
                      ? 'Ссылок пока нет. Создайте ссылку и отправьте её тем, кого хотите пригласить в канал, — '
                            'можно ограничить срок, число подписок, назначить тег или одобрять заявки.'
                      : 'Ссылок пока нет. Создайте ссылку и отправьте её тем, кого хотите позвать, — '
                            'можно ограничить срок, число вступлений, назначить тег или права.',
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
                        channel: channel,
                        onTap: l.active && origin.isNotEmpty
                            ? () => shareInvite(
                                context,
                                origin: origin,
                                code: l.code,
                                title: chatTitle.isEmpty
                                    ? (l.title.isEmpty ? 'Пригласительная ссылка' : l.title)
                                    : chatTitle,
                                subtitle: l.title.isEmpty
                                    ? _describe(l, channel: channel)
                                    : '${l.title} · ${_describe(l, channel: channel)}',
                              )
                            : null,
                        onEdit: supportsPrivs && l.active && canEditChatLink(l, chat: chat)
                            ? () => _edit(context, ref, l, chat: chat, channel: channel, supportsPrivs: supportsPrivs)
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

/// Можно ли текущему участнику редактировать эту пригласительную ссылку.
bool canEditChatLink(ChatLink link, {required ChatRow? chat}) {
  if (chat == null) return false;
  if (chat.role == 'owner') return true;
  if (link.grantRole == 'admin') return false;
  if (chat.isChatAdmin) return true;
  final mine = chat.privilegesList.toSet();
  return mine.contains(ChatPrivileges.manageLinks) && link.grantRole.isEmpty && link.privileges.every(mine.contains);
}

/// «вступили 3 из 10 · до 12 дек., 14:00» — сколько вступило и когда истекает.
String _describe(ChatLink l, {bool channel = false}) {
  final countLabel = channel ? 'подписались' : 'вступили';
  final parts = <String>[
    l.maxUses > 0 ? '$countLabel ${l.uses} из ${l.maxUses}' : '$countLabel ${l.uses}',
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
  const _LinkTile({
    required this.link,
    required this.channel,
    required this.onTap,
    required this.onEdit,
    required this.onRevoke,
  });

  final ChatLink link;
  final bool channel;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final dim = !link.active;
    final color = dim ? t.colorScheme.onSurfaceVariant.withValues(alpha: 0.6) : null;
    final privSummary = link.grantRole == 'admin'
        ? 'Назначает администратором'
        : link.privileges.isEmpty
        ? ''
        : link.privileges.map((p) => privilegeLabel(p, channel: channel)).join(', ');

    return ListTile(
      onTap: onTap,
      leading: Icon(dim ? Icons.link_off_rounded : Icons.link_rounded, color: color ?? t.colorScheme.primary),
      title: Row(
        children: [
          Flexible(
            flex: 2,
            child: Text(
              link.title.isEmpty
                  ? '…${link.code.substring(link.code.length > 6 ? link.code.length - 6 : 0)}'
                  : link.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color),
            ),
          ),
          if (link.tag.isNotEmpty) ...[
            const SizedBox(width: 6),
            Flexible(
              child: MemberTagBadge(tag: link.tag, colorHex: link.tagColor, compact: true),
            ),
          ],
          if (link.approval) ...[
            const SizedBox(width: 6),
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
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _describe(link, channel: channel),
            style: TextStyle(color: color),
          ),
          if (privSummary.isNotEmpty)
            Text(
              privSummary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.bodySmall?.copyWith(color: color ?? t.colorScheme.primary),
            ),
        ],
      ),
      trailing: (onEdit == null && onRevoke == null)
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onEdit != null)
                  IconButton(tooltip: 'Изменить', icon: const Icon(Icons.edit_outlined), onPressed: onEdit),
                if (onRevoke != null)
                  IconButton(tooltip: 'Отозвать', icon: const Icon(Icons.block_rounded), onPressed: onRevoke),
              ],
            ),
    );
  }
}

class _LinkFormResult {
  const _LinkFormResult({
    required this.title,
    required this.expiresInSec,
    required this.maxUses,
    required this.approval,
    required this.grantAdmin,
    required this.tag,
    required this.tagColor,
    required this.privileges,
  });

  final String title;
  final int? expiresInSec;
  final int maxUses;
  final bool approval;
  final bool grantAdmin;
  final String tag;
  final String tagColor;
  final List<String> privileges;
}

class _LinkEditorSheet extends StatefulWidget {
  const _LinkEditorSheet({
    this.initial,
    required this.supportsPrivileges,
    required this.channel,
    required this.isOwner,
    required this.actorIsAdmin,
    required this.actorPrivileges,
  });

  final ChatLink? initial;
  final bool supportsPrivileges;
  final bool channel;
  final bool isOwner;
  final bool actorIsAdmin;
  final Set<String> actorPrivileges;

  @override
  State<_LinkEditorSheet> createState() => _LinkEditorSheetState();
}

class _LinkEditorSheetState extends State<_LinkEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _tag;
  int? _expiresSec;
  late int _maxUses;
  late bool _approval;
  late bool _grantAdmin;
  late String _tagColor;
  late Set<String> _privileges;

  bool get _editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _title = TextEditingController(text: init?.title ?? '');
    _tag = TextEditingController(text: init?.tag ?? '');
    _expiresSec = _editing ? null : 0;
    _maxUses = init?.maxUses ?? 0;
    _approval = init?.approval ?? false;
    _grantAdmin = init?.grantRole == 'admin';
    _tagColor = init?.tagColor ?? '';
    _privileges = {...?init?.privileges};
  }

  @override
  void dispose() {
    _title.dispose();
    _tag.dispose();
    super.dispose();
  }

  List<(int?, String)> get _expiryOptions => [
    if (_editing) (null, 'Без изменений'),
    const (3600, '1 час'),
    const (86400, '1 день'),
    const (604800, '7 дней'),
    const (0, 'Без срока'),
  ];

  List<(int, String)> get _useOptions {
    const base = [0, 1, 10, 100];
    final current = widget.initial?.maxUses ?? 0;
    final values = base.contains(current) ? base : ([...base, current]..sort());
    return [for (final v in values) (v, v == 0 ? 'Без лимита' : '$v')];
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final init = widget.initial;
    final minUses = init?.uses ?? 0;
    final assignablePrivs = [
      for (final p in ChatPrivileges.all)
        if (widget.actorIsAdmin || widget.actorPrivileges.contains(p)) p,
    ];
    final canEditPrivList =
        widget.supportsPrivileges &&
        !widget.channel &&
        !_grantAdmin &&
        assignablePrivs.isNotEmpty &&
        (init == null || widget.actorIsAdmin || init.privileges.every(widget.actorPrivileges.contains));
    final tagPreview = _tag.text.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_editing ? 'Изменить ссылку' : 'Новая ссылка', style: t.textTheme.titleLarge),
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
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (v, label) in _expiryOptions)
                  ChoiceChip(
                    label: Text(label),
                    selected: v == _expiresSec,
                    onSelected: (_) => setState(() => _expiresSec = v),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              widget.channel ? 'Сколько человек может подписаться' : 'Сколько человек может вступить',
              style: t.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (v, label) in _useOptions)
                  ChoiceChip(
                    label: Text(label),
                    selected: v == _maxUses,
                    onSelected: (v == 0 || v >= minUses) ? (_) => setState(() => _maxUses = v) : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              value: _approval,
              onChanged: (v) => setState(() => _approval = v),
              contentPadding: EdgeInsets.zero,
              title: Text(widget.channel ? 'Одобрять подписку' : 'Одобрять вступление'),
              subtitle: const Text('По ссылке приходит заявка, админ решает, принять ли'),
            ),
            if (widget.supportsPrivileges) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(widget.channel ? 'Тег при подписке' : 'Тег при вступлении', style: t.textTheme.labelLarge),
                  if (tagPreview.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: MemberTagBadge(tag: tagPreview, colorHex: _tagColor),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _tag,
                maxLength: 24,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Тег возле имени (необязательно)',
                  hintText: 'Например: VIP или Редактор',
                  suffixIcon: _tag.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () => setState(() {
                            _tag.clear();
                            _tagColor = '';
                          }),
                        ),
                ),
              ),
              const SizedBox(height: 4),
              Text('Цвет тега', style: t.textTheme.labelMedium),
              const SizedBox(height: 8),
              TagColorPicker(selected: _tagColor, onSelected: (c) => setState(() => _tagColor = c)),
              if (widget.isOwner) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  value: _grantAdmin,
                  onChanged: (v) => setState(() => _grantAdmin = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Назначить администратором'),
                  subtitle: Text(
                    widget.channel
                        ? 'Подписавшийся по этой ссылке сразу станет администратором канала'
                        : 'Вступивший по этой ссылке сразу станет администратором группы',
                  ),
                ),
              ],
              if (canEditPrivList) ...[
                const SizedBox(height: 8),
                Text('Привилегии по ссылке', style: t.textTheme.labelLarge),
                const SizedBox(height: 4),
                for (final p in assignablePrivs)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _privileges.contains(p),
                    title: Text(privilegeLabel(p, channel: widget.channel)),
                    onChanged: (v) => setState(() => v == true ? _privileges.add(p) : _privileges.remove(p)),
                  ),
              ],
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                final cleanTag = _tag.text.trim();
                Navigator.pop(
                  context,
                  _LinkFormResult(
                    title: _title.text.trim(),
                    expiresInSec: _expiresSec,
                    maxUses: _maxUses,
                    approval: _approval,
                    grantAdmin: _grantAdmin,
                    tag: cleanTag,
                    tagColor: cleanTag.isEmpty ? '' : _tagColor,
                    privileges: _grantAdmin || widget.channel ? const [] : _privileges.toList(),
                  ),
                );
              },
              child: Text(_editing ? 'Сохранить' : 'Создать ссылку'),
            ),
          ],
        ),
      ),
    );
  }
}
