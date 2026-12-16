import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import 'warnings.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/media/media_cache.dart';
import '../../core/sync/sync_engine.dart' show ReportEvent, SyncEngine;
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../chat/attachments.dart' show AttachmentsView, formatSize;
import '../group/delete_chat.dart';
import '../media/media_gallery.dart' show openAttachmentsGallery;
import '../settings/people_screen.dart' show explainAdminError;

String _dt(int ms) {
  if (ms <= 0) return '';
  return DateFormat('d MMM yyyy, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(ms));
}

String _actionTitle(String action) => switch (action) {
  'dismiss' => 'Жалоба отклонена',
  'resolve' => 'Жалоба отмечена решённой',
  'delete_message' => 'Сообщение удалено',
  'delete_chat' => 'Чат/канал удалён',
  'warn_user' => 'Предупреждение отправлено',
  'block_user' => 'Пользователь заблокирован',
  'delete_user' => 'Аккаунт удалён',
  _ => 'Жалоба закрыта',
};

/// Подробная карточка жалобы для администратора сервера: доказательства, превью и модерация.
class AdminReportDetailScreen extends ConsumerStatefulWidget {
  const AdminReportDetailScreen({super.key, required this.reportId});

  final String reportId;

  @override
  ConsumerState<AdminReportDetailScreen> createState() => _AdminReportDetailScreenState();
}

class _AdminReportDetailScreenState extends ConsumerState<AdminReportDetailScreen> {
  final _decisionKey = GlobalKey();
  final _note = TextEditingController();
  ReportDetail? _detail;
  String? _error;
  bool _closeRelated = true;
  String? _busy;
  int _req = 0;
  StreamSubscription<ReportEvent>? _eventsSub;
  SyncEngine? _subscribedEngine;

  @override
  void initState() {
    super.initState();
    ref.listenManual(engineProvider, (_, engine) => _bindEngine(engine), fireImmediately: true);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant AdminReportDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reportId != widget.reportId) {
      _detail = null;
      _error = null;
      _busy = null;
      _closeRelated = true;
      _note.clear();
      unawaited(_load());
    }
  }

  void _bindEngine(SyncEngine? engine) {
    if (identical(engine, _subscribedEngine)) return;
    _eventsSub?.cancel();
    _eventsSub = null;
    final switched = _subscribedEngine != null;
    _subscribedEngine = engine;
    if (engine != null) {
      _eventsSub = engine.reportEvents.listen((ev) {
        if (mounted && ev.reportId == widget.reportId) unawaited(_load());
      });
    }
    if (switched && mounted) {
      setState(() {
        _detail = null;
        _error = null;
        _busy = null;
      });
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final req = ++_req;
    try {
      if (!await api.supports(ServerFeatures.reports)) {
        if (mounted && req == _req) {
          setState(() => _error = 'Жалобы не поддерживаются этим сервером');
        }
        return;
      }
      final d = await api.adminReport(widget.reportId);
      if (mounted && req == _req) {
        setState(() {
          _detail = d;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted && req == _req) setState(() => _error = explainAdminError(e));
    } catch (_) {
      if (mounted && req == _req) setState(() => _error = 'Не удалось загрузить жалобу');
    }
  }

  Future<bool> _confirm(String title, String body, String buttonLabel, {bool danger = true}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final t = Theme.of(context);
        return AlertDialog(
          title: Text(title),
          content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(body)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
            FilledButton(
              style: danger
                  ? FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError)
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(buttonLabel),
            ),
          ],
        );
      },
    );
    return ok == true;
  }

  Future<bool> _confirmDeleteUser(User u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteUserConfirmDialog(username: u.username),
    );
    return ok == true;
  }

  Future<void> _deleteMessageOnly(ReportDetail d, String msgId) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy != null) return;
    final ok = await _confirm(
      'Удалить сообщение?',
      'Сообщение будет удалено у всех участников чата. Снимок в жалобе сохранится.',
      'Удалить',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = 'msg:$msgId');
    try {
      await api.adminDeleteReportMessage(d.id, msgId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение удалено')));
        await _load();
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(explainAdminError(e))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _showDecision() {
    final target = _decisionKey.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  Future<void> _resolve(ReportDetail d, String action, {String? messageId}) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy != null) return;
    final me = ref.read(meProvider).value;

    switch (action) {
      case 'delete_message':
        final ok = await _confirm(
          'Удалить сообщение и закрыть жалобу?',
          'Сообщение исчезнет для всех участников чата, а жалоба будет отмечена как решённая.',
          'Удалить и закрыть',
        );
        if (!ok) return;
      case 'delete_chat':
        final c = d.targetChat;
        if (c == null || c.isDirect) return;
        final ok = await confirmDeleteChat(
          context,
          channel: c.isChannel,
          moderator: true,
          public: c.publicName != null,
        );
        if (ok != true) return;
      case 'block_user':
        final u = d.targetUser;
        if (u == null) return;
        final ok = await _confirm(
          'Заблокировать @${u.username}?',
          'Пользователь выйдет со всех устройств и потеряет доступ к серверу до снятия блокировки.',
          'Заблокировать',
        );
        if (!ok) return;
      case 'delete_user':
        final u = d.targetUser;
        if (u == null || u.id == me?.id) return;
        final ok = await _confirmDeleteUser(u);
        if (!ok) return;
    }

    if (!mounted) return;
    setState(() => _busy = action);
    try {
      await api.adminResolveReport(
        d.id,
        action: action,
        note: _note.text.trim(),
        messageId: messageId,
        closeRelated: _closeRelated,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_actionTitle(action))));
        await _load();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _detail?.id == d.id) _showDecision();
        });
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(explainAdminError(e))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final d = _detail;
    final me = ref.watch(meProvider).value;
    final cache = ref.watch(mediaCacheProvider);

    if (d == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Жалоба')),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.error),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _load, child: const Text('Повторить')),
                    ],
                  ),
                ),
        ),
      );
    }

    final isDirect = d.targetChat?.isDirect == true || d.snapshot?.chatType == 'direct';
    final canDeleteChat =
        d.isOpen && d.chatId.isNotEmpty && !isDirect && d.targetChat != null && !d.targetChat!.deleted;
    final canModerateReportedMsg = d.isOpen && d.chatId.isNotEmpty && d.reportedMessageId.isNotEmpty;
    final canWarn = ref.watch(activeSupportsProvider(ServerFeatures.warnings));
    final canModerateUser =
        d.isOpen &&
        d.targetUser != null &&
        !d.targetUser!.deleted &&
        d.targetUserId.isNotEmpty &&
        d.targetUserId != me?.id;

    // Шапка остаётся в дереве, чтобы перейти к решению из любой точки переписки.
    final header = SliverToBoxAdapter(
      child: Padding(
        padding: readablePadding(context, top: 8, bottom: 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Avatar(
                        title: d.displayTitle,
                        seed: d.targetId,
                        mediaId: d.targetChat?.avatarMedia ?? d.targetUser?.avatarMedia ?? d.snapshot?.targetAvatar,
                        icon: d.targetType == 'chat'
                            ? (d.targetChat?.isChannel == true ? Icons.campaign_rounded : Icons.group_rounded)
                            : (d.targetType == 'message' ? Icons.chat_bubble_outline_rounded : null),
                        size: 52,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(d.displayTitle, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text(_dt(d.createdAt), style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _Pill(label: d.reasonEnum.title, bg: c.errorContainer, fg: c.onErrorContainer),
                      _Pill(
                        label: d.isOpen ? 'Открыта' : _actionTitle(d.resolutionAction),
                        bg: d.isOpen
                            ? c.tertiaryContainer
                            : (d.isDismissed ? c.surfaceContainerHighest : c.primaryContainer),
                        fg: d.isOpen
                            ? c.onTertiaryContainer
                            : (d.isDismissed ? c.onSurfaceVariant : c.onPrimaryContainer),
                      ),
                      if (d.otherReportsCount > 0)
                        _Pill(
                          label: 'Ещё жалоб на объект: ${d.otherReportsCount}',
                          bg: c.secondaryContainer,
                          fg: c.onSecondaryContainer,
                        ),
                    ],
                  ),
                  if (d.details.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Комментарий отправителя',
                            style: t.textTheme.labelSmall?.copyWith(color: c.onSurfaceVariant),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(d.details, style: t.textTheme.bodyMedium),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SectionLabel('Участники и объект'),
            Panel(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  if (d.reporter != null)
                    ListTile(
                      leading: Avatar(
                        title: d.reporter!.title,
                        seed: d.reporter!.id,
                        mediaId: d.reporter!.avatarMedia,
                        size: 40,
                      ),
                      title: Text(d.reporter!.title),
                      subtitle: Text('Отправитель жалобы · @${d.reporter!.username}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings/people/${Uri.encodeComponent(d.reporter!.id)}'),
                    ),
                  if (d.targetUser != null)
                    ListTile(
                      leading: Avatar(
                        title: d.targetUser!.title,
                        seed: d.targetUser!.id,
                        mediaId: d.targetUser!.avatarMedia,
                        size: 40,
                      ),
                      title: Text(d.targetUser!.title),
                      subtitle: Text(
                        d.targetUser!.deleted ? 'Аккаунт удалён' : 'На кого жалоба · @${d.targetUser!.username}',
                      ),
                      trailing: d.targetUser!.deleted ? null : const Icon(Icons.chevron_right_rounded),
                      onTap: d.targetUser!.deleted
                          ? null
                          : () => context.push('/settings/people/${Uri.encodeComponent(d.targetUser!.id)}'),
                    ),
                  if (d.targetChat != null && !d.targetChat!.isDirect)
                    ListTile(
                      leading: Avatar(
                        title: d.targetChat!.title,
                        seed: d.targetChat!.id,
                        mediaId: d.targetChat!.avatarMedia,
                        icon: d.targetChat!.isChannel ? Icons.campaign_rounded : Icons.group_rounded,
                        size: 40,
                      ),
                      title: Text(d.targetChat!.title.isEmpty ? 'Без названия' : d.targetChat!.title),
                      subtitle: Text(
                        [
                          d.targetChat!.isChannel ? 'Канал' : 'Группа',
                          if (d.targetChat!.publicName != null) '@${d.targetChat!.publicName}',
                          if (d.targetChat!.deleted) 'удалён' else '${d.targetChat!.memberCount} уч.',
                        ].join(' · '),
                      ),
                    ),
                ],
              ),
            ),
            if (isDirect)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
                child: Text(
                  'Личная переписка: модератору доступен только ограниченный контекст вокруг спорного сообщения; удалить можно только само сообщение из жалобы.',
                  style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                ),
              ),
            SectionLabel('Решение модератора', key: _decisionKey),
            if (!d.isOpen)
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _actionTitle(d.resolutionAction),
                      style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (d.resolvedBy != null) 'Модератор: ${d.resolvedBy!.title}',
                        if (d.resolvedAt != null) _dt(d.resolvedAt!),
                      ].join(' · '),
                      style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                    ),
                    if (d.resolutionNote.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SelectableText(d.resolutionNote, style: t.textTheme.bodyMedium),
                    ],
                  ],
                ),
              )
            else
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _note,
                      enabled: _busy == null,
                      maxLength: 500,
                      minLines: 2,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Заметка модератора',
                        hintText: 'Необязательный комментарий к решению',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (d.otherReportsCount > 0) ...[
                      const SizedBox(height: 4),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _closeRelated,
                        onChanged: _busy != null ? null : (v) => setState(() => _closeRelated = v),
                        title: const Text('Закрыть связанные жалобы'),
                        subtitle: Text('Также закрыть другие открытые жалобы на этот объект (${d.otherReportsCount})'),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (canModerateReportedMsg) ...[
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.errorContainer,
                          foregroundColor: c.onErrorContainer,
                        ),
                        onPressed: _busy != null
                            ? null
                            : () => _resolve(d, 'delete_message', messageId: d.reportedMessageId),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Удалить сообщение и закрыть'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (canDeleteChat) ...[
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.errorContainer,
                          foregroundColor: c.onErrorContainer,
                        ),
                        onPressed: _busy != null ? null : () => _resolve(d, 'delete_chat'),
                        icon: const Icon(Icons.delete_forever_outlined),
                        label: Text(
                          d.targetChat?.isChannel == true ? 'Удалить канал целиком' : 'Удалить группу целиком',
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    LayoutBuilder(
                      builder: (context, box) {
                        final narrow = box.maxWidth < 400;
                        final blockBtn = OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: c.error),
                          onPressed: _busy != null ? null : () => _resolve(d, 'block_user'),
                          icon: const Icon(Icons.block_rounded),
                          label: const Text('Заблокировать'),
                        );
                        final deleteUserBtn = OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: c.error),
                          onPressed: _busy != null ? null : () => _resolve(d, 'delete_user'),
                          icon: const Icon(Icons.person_remove_outlined),
                          label: const Text('Удалить аккаунт'),
                        );
                        final dismissBtn = OutlinedButton(
                          onPressed: _busy != null ? null : () => _resolve(d, 'dismiss'),
                          child: const Text('Отклонить'),
                        );
                        final resolveBtn = FilledButton(
                          onPressed: _busy != null ? null : () => _resolve(d, 'resolve'),
                          child: _busy == 'resolve'
                              ? SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: c.onPrimary),
                                )
                              : const Text('Отметить решённой'),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (canModerateUser) ...[
                              if (canWarn) ...[
                                FilledButton.tonalIcon(
                                  icon: const Icon(Icons.gpp_maybe_outlined),
                                  label: const Text('Выдать предупреждение'),
                                  onPressed: _busy != null
                                      ? null
                                      : () async {
                                          final api = ref.read(apiProvider);
                                          if (api == null) return;
                                          final ok = await issueWarning(
                                            context,
                                            api,
                                            d.targetUserId,
                                            d.targetUser!.username,
                                            reportId: d.id,
                                            note: _note.text.trim(),
                                          );
                                          if (ok && mounted) await _load();
                                        },
                                ),
                                const SizedBox(height: 8),
                              ],
                              if (narrow) ...[
                                blockBtn,
                                const SizedBox(height: 8),
                                deleteUserBtn,
                              ] else
                                Row(
                                  children: [
                                    Expanded(child: blockBtn),
                                    const SizedBox(width: 8),
                                    Expanded(child: deleteUserBtn),
                                  ],
                                ),
                              const SizedBox(height: 10),
                            ],
                            if (narrow) ...[
                              resolveBtn,
                              const SizedBox(height: 8),
                              dismissBtn,
                            ] else
                              Row(
                                children: [
                                  Expanded(child: dismissBtn),
                                  const SizedBox(width: 10),
                                  Expanded(child: resolveBtn),
                                ],
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            if (d.messages.isNotEmpty) SectionLabel(isDirect ? 'Контекст переписки' : 'Материалы и сообщения'),
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text('Жалоба · ${d.typeLabel}'),
        actions: [
          IconButton(tooltip: 'Решение модератора', icon: const Icon(Icons.gavel_rounded), onPressed: _showDecision),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          key: ValueKey(d.id),
          slivers: [
            header,
            SliverPadding(
              padding: readablePadding(context, top: 0, bottom: 28),
              sliver: SliverList.builder(
                itemCount: d.messages.length,
                itemBuilder: (context, index) {
                  final m = d.messages[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _EvidenceMessageCard(
                      message: m,
                      cache: cache,
                      highlighted: d.reportedMessageId.isNotEmpty && m.id == d.reportedMessageId,
                      canDelete:
                          d.isOpen &&
                          !m.deleted &&
                          d.chatId.isNotEmpty &&
                          (!isDirect || (d.targetType == 'message' && m.id == d.reportedMessageId)),
                      busy: _busy == 'msg:${m.id}',
                      onDelete: () => _deleteMessageOnly(d, m.id),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EvidenceMessageCard extends StatelessWidget {
  const _EvidenceMessageCard({
    required this.message,
    required this.cache,
    required this.highlighted,
    required this.canDelete,
    required this.busy,
    required this.onDelete,
  });

  final Message message;
  final MediaCache? cache;
  final bool highlighted;
  final bool canDelete;
  final bool busy;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final m = message;
    final content = m.content;
    final gallery = [
      for (final a in m.attachments)
        if (a.isPreviewableImage || a.isVideo) a,
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlighted ? c.errorContainer.withValues(alpha: 0.28) : c.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: highlighted ? c.error.withValues(alpha: 0.65) : c.outlineVariant.withValues(alpha: 0.35),
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.sender.isEmpty ? 'Участник' : m.sender,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (highlighted) ...[
                          const SizedBox(width: 8),
                          _Pill(label: 'Объект жалобы', bg: c.error, fg: c.onError),
                        ],
                        if (m.deleted) ...[
                          const SizedBox(width: 8),
                          _Pill(label: 'Удалено (снимок)', bg: c.surfaceContainerHighest, fg: c.onSurfaceVariant),
                        ],
                      ],
                    ),
                    Text(_dt(m.createdAt), style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                  ],
                ),
              ),
              if (canDelete)
                IconButton(
                  tooltip: 'Удалить это сообщение',
                  onPressed: busy ? null : onDelete,
                  icon: busy
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(Icons.delete_outline_rounded, color: c.error),
                ),
            ],
          ),
          if (content.type == 'voice' || content.type == 'video_note') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  content.type == 'video_note' ? Icons.videocam_outlined : Icons.mic_none_rounded,
                  size: 18,
                  color: c.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  content.type == 'video_note' ? 'Видеосообщение (кружок)' : 'Голосовое сообщение',
                  style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ],
          if (content.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(content.text, style: t.textTheme.bodyMedium),
          ],
          if (m.attachments.isNotEmpty) ...[
            const SizedBox(height: 10),
            AttachmentsView(
              items: m.attachments,
              mediaMeta: content.mediaMeta,
              cache: cache,
              maxWidth: 360,
              onOpenImage: (a) {
                final idx = gallery.indexWhere((x) => x.id == a.id);
                if (idx >= 0) {
                  unawaited(openAttachmentsGallery(context, items: gallery, index: idx, cache: cache));
                }
              },
            ),
          ] else if (content.media.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Вложений: ${content.media.length} (${formatSize(0)})',
              style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700),
    ),
  );
}

class _DeleteUserConfirmDialog extends StatefulWidget {
  const _DeleteUserConfirmDialog({required this.username});

  final String username;

  @override
  State<_DeleteUserConfirmDialog> createState() => _DeleteUserConfirmDialogState();
}

class _DeleteUserConfirmDialogState extends State<_DeleteUserConfirmDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final match = _typed.text.trim().replaceFirst('@', '').toLowerCase() == widget.username.toLowerCase();
    return AlertDialog(
      title: Text('Удалить @${widget.username}?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Аккаунт будет стёрт без возможности восстановления, сессии завершатся, '
              'пользователь выйдет из всех групп и каналов.',
            ),
            const SizedBox(height: 14),
            Text('Чтобы подтвердить, введите @${widget.username}', style: t.textTheme.bodySmall),
            const SizedBox(height: 8),
            TextField(
              controller: _typed,
              autofocus: true,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: widget.username, prefixText: '@'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
          onPressed: match ? () => Navigator.pop(context, true) : null,
          child: const Text('Удалить навсегда'),
        ),
      ],
    );
  }
}
