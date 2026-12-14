import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/media/media_cache.dart';
import '../../core/sync/sync_engine.dart' show SyncEngine;
import '../../widgets/avatar.dart';
import '../chat/message_bubble.dart' show MessageBubble;
import '../chats/chats_screen.dart' show chatTitle;

/// Идентификатор виртуального «Избранного», если чат ещё не сохранён в локальной базе.
const virtualSavedChatId = '__burrow_saved__';

/// Возвращает реальный chat_id цели (при необходимости получая «Избранное» через API и записывая чат в базу).
Future<String> resolveTargetChatId(ChatRow target, ApiClient api, {SyncEngine? engine, String? myUsername}) async {
  if (target.id != virtualSavedChatId) return target.id;
  final list = await api.chats();
  for (final c in list) {
    if (c.type == 'saved') {
      if (engine != null) await engine.ensureChatCached(c);
      return c.id;
    }
  }
  if (myUsername != null && myUsername.isNotEmpty) {
    final saved = await api.openDirect(myUsername);
    if (engine != null) await engine.ensureChatCached(saved);
    return saved.id;
  }
  throw StateError('Чат «Избранное» не найден');
}

/// Выбор получателей и настроек пересылки сообщений.
class ForwardChoice {
  const ForwardChoice({
    required this.targets,
    this.showForwarded = true,
    this.showSenderName = true,
    this.hideCaption = false,
    this.comment = '',
  });

  final List<ChatRow> targets;
  final bool showForwarded;
  final bool showSenderName;
  final bool hideCaption;
  final String comment;

  bool get hideSender => !showForwarded;
  bool get anonymousForward => showForwarded && !showSenderName;
}

/// Выбор получателей для входящих файлов/текста из сторонних приложений.
class ShareChoice {
  const ShareChoice({required this.targets, this.caption = ''});

  final List<ChatRow> targets;
  final String caption;
}

/// Показывает нижний лист выбора чатов для пересылки (с «Избранным» наверху и живым предпросмотром).
Future<ForwardChoice?> showForwardPickerSheet(
  BuildContext context, {
  required String accountId,
  required AppDatabase db,
  required List<MessageRow> messages,
  MediaCache? cache,
  bool supportsForward = true,
  bool supportsAnonymous = true,
  String? myUserId,
}) {
  final hasMediaWithCaption = messages.any((m) {
    try {
      final c = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
      return c.type == 'media' && c.media.isNotEmpty && c.text.isNotEmpty;
    } catch (_) {
      return false;
    }
  });
  final summary = messages.length == 1
      ? _singleMessagePreview(messages.first)
      : 'Переслать сообщений: ${messages.length}';

  return showModalBottomSheet<ForwardChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ChatPickerSheet<ForwardChoice>(
      title: 'Переслать в…',
      summary: summary,
      confirmLabel: 'Переслать',
      commentHint: 'Добавить комментарий…',
      accountId: accountId,
      db: db,
      isForward: true,
      showHideCaption: hasMediaWithCaption,
      supportsForward: supportsForward,
      supportsAnonymous: supportsAnonymous,
      previewMessages: messages,
      cache: cache,
      myUserId: myUserId,
      onConfirm: (targets, showForwarded, showSenderName, showCaption, comment) => ForwardChoice(
        targets: targets,
        showForwarded: supportsForward && showForwarded,
        showSenderName: supportsForward && showForwarded && showSenderName,
        hideCaption: hasMediaWithCaption && !showCaption,
        comment: comment,
      ),
    ),
  );
}

/// Показывает список чатов (с «Избранным» наверху) для отправки файлов/текста из другого приложения.
Future<ShareChoice?> showShareTargetPickerSheet(
  BuildContext context, {
  required String accountId,
  required AppDatabase db,
  required String summary,
}) => showModalBottomSheet<ShareChoice>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _ChatPickerSheet<ShareChoice>(
    title: 'Отправить в Burrow',
    summary: summary,
    confirmLabel: 'Отправить',
    commentHint: 'Подпись (необязательно)…',
    accountId: accountId,
    db: db,
    isForward: false,
    showHideCaption: false,
    supportsForward: false,
    supportsAnonymous: false,
    onConfirm: (targets, _, _, _, comment) => ShareChoice(targets: targets, caption: comment),
  ),
);

String _singleMessagePreview(MessageRow m) {
  try {
    final c = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
    final atts = Attachment.listFromJson(jsonDecode(m.attachments));
    return SyncEngine.previewOf(c, atts);
  } catch (_) {
    return 'Сообщение';
  }
}

/// Описание входящей отправки из системы, используемое также при построении сводки.
String describeIncomingShare({List<File> files = const [], String text = ''}) {
  if (files.isNotEmpty && text.trim().isNotEmpty) {
    return 'Файлы (${files.length}) и текст';
  }
  if (files.length == 1) {
    final name = files.first.uri.pathSegments.isNotEmpty ? files.first.uri.pathSegments.last : 'файл';
    return 'Файл: $name';
  }
  if (files.isNotEmpty) return 'Файлов: ${files.length}';
  final clean = text.trim();
  return clean.length > 80 ? '${clean.substring(0, 80)}…' : clean;
}

class _ChatPickerSheet<T> extends StatefulWidget {
  const _ChatPickerSheet({
    required this.title,
    required this.summary,
    required this.confirmLabel,
    required this.commentHint,
    required this.accountId,
    required this.db,
    required this.isForward,
    required this.showHideCaption,
    required this.supportsAnonymous,
    required this.onConfirm,
    this.supportsForward = true,
    this.previewMessages = const [],
    this.cache,
    this.myUserId,
  });

  final String title;
  final String summary;
  final String confirmLabel;
  final String commentHint;
  final String accountId;
  final AppDatabase db;
  final bool isForward;
  final bool showHideCaption;
  final bool supportsForward;
  final bool supportsAnonymous;
  final List<MessageRow> previewMessages;
  final MediaCache? cache;
  final String? myUserId;
  final T Function(List<ChatRow> targets, bool showForwarded, bool showSenderName, bool showCaption, String comment)
  onConfirm;

  @override
  State<_ChatPickerSheet<T>> createState() => _ChatPickerSheetState<T>();
}

class _ChatPickerSheetState<T> extends State<_ChatPickerSheet<T>> {
  final _search = TextEditingController();
  final _comment = TextEditingController();
  final _selectedIds = <String>{};
  List<ChatRow> _chats = const [];
  ForwardInfo? _previewForwardInfo;
  bool _loading = true;
  bool _showForwarded = true;
  bool _showSenderName = true;
  bool _showCaption = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = await widget.db.writableChats(widget.accountId);
    final hasSaved = list.any((c) => c.type == 'saved');
    final combined = <ChatRow>[
      if (!hasSaved)
        ChatRow(
          accountId: widget.accountId,
          id: virtualSavedChatId,
          type: 'saved',
          title: 'Избранное',
          lastChatSeq: 0,
          readUpTo: 0,
          peerReadUpTo: 0,
          unread: 0,
          unreadMentions: 0,
          pinned: false,
          role: 'owner',
          lastText: '',
          lastAt: 0,
          about: '',
          memberCount: 1,
          mutedUntil: 0,
          archived: false,
          myTag: '',
          myTagColor: '',
          myPrivilegesJson: '[]',
        ),
      ...list,
    ];

    ForwardInfo? fwd;
    if (widget.isForward && widget.previewMessages.isNotEmpty) {
      final first = widget.previewMessages.first;
      if (first.forwardMetaJson != null) {
        try {
          fwd = ForwardInfo.fromJson(jsonDecode(first.forwardMetaJson!) as Map<String, dynamic>);
        } catch (_) {}
      }
      if (fwd == null) {
        final srcChat = await widget.db.chatById(widget.accountId, first.chatId);
        final isCh = srcChat?.type == 'channel';
        final knownSender = isCh ? null : await widget.db.knownUser(widget.accountId, first.senderId);
        fwd = ForwardInfo(
          senderId: isCh ? '' : first.senderId,
          senderName: isCh
              ? (srcChat?.title.isNotEmpty == true ? srcChat!.title : 'Канал')
              : (knownSender?.title.isNotEmpty == true ? knownSender!.title : first.sender),
          senderAddress: isCh ? '' : first.sender,
          chatId: isCh ? first.chatId : '',
          chatTitle: isCh ? (srcChat?.title ?? '') : '',
          fromChannel: isCh,
          date: first.createdAt,
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _chats = combined;
      _previewForwardInfo = fwd;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _comment.dispose();
    super.dispose();
  }

  String _subtitle(ChatRow c) => switch (c.type) {
    'saved' => 'заметки для себя',
    'channel' => 'канал · публикация',
    'group' => 'группа',
    _ => c.peerAddress ?? 'личный чат',
  };

  Widget? _buildForwardPreview(ThemeData t) {
    if (!widget.isForward || widget.previewMessages.isEmpty) return null;
    final src = widget.previewMessages.first;
    var effectiveContentJson = src.content;
    if (!_showCaption) {
      try {
        final orig = Content.fromJson(jsonDecode(src.content) as Map<String, dynamic>);
        if (orig.type == 'media' && orig.media.isNotEmpty) {
          effectiveContentJson = jsonEncode(
            Content(type: 'media', media: orig.media, thumbnail: orig.thumbnail, mediaMeta: orig.mediaMeta).toJson(),
          );
        }
      } catch (_) {}
    }
    final previewRow = MessageRow(
      accountId: src.accountId,
      clientMsgId: src.clientMsgId,
      id: src.id,
      chatId: src.chatId,
      chatSeq: src.chatSeq,
      senderId: src.senderId,
      sender: src.sender,
      createdAt: src.createdAt,
      editedAt: src.editedAt,
      revision: src.revision,
      deleted: src.deleted,
      content: effectiveContentJson,
      reactions: '{}',
      status: src.status,
      replyTo: null,
      reactedBy: '{}',
      attachments: src.attachments,
      error: null,
      voiceListened: src.voiceListened,
      forwardedFrom: src.forwardedFrom,
      forwardMetaJson: src.forwardMetaJson,
      hideForwardSender: !widget.supportsForward || !_showForwarded,
      anonymousForward: widget.supportsForward && _showForwarded && widget.supportsAnonymous && !_showSenderName,
    );
    final ForwardInfo? fwdBanner = !widget.supportsForward || !_showForwarded
        ? null
        : (!_showSenderName && widget.supportsAnonymous)
        ? ForwardInfo(date: src.createdAt)
        : _previewForwardInfo;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.colorScheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 104),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: MessageBubble(
                  message: previewRow,
                  mine: true,
                  readByPeer: false,
                  cache: widget.cache,
                  forward: fwdBanner,
                  myUserId: widget.myUserId,
                ),
              ),
              if (widget.previewMessages.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 4),
                  child: Text(
                    '+ ещё ${widget.previewMessages.length - 1}',
                    textAlign: TextAlign.end,
                    style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _optionRow({required bool value, required ValueChanged<bool> onChanged, required String label}) => InkWell(
    onTap: () => onChanged(!value),
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            height: 28,
            child: Checkbox(
              value: value,
              onChanged: (v) => onChanged(v ?? true),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 80;
    final q = _search.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _chats
        : _chats.where((c) {
            final title = chatTitle(c).toLowerCase();
            final peer = (c.peerAddress ?? '').toLowerCase();
            return title.contains(q) || peer.contains(q);
          }).toList();
    final selected = [
      for (final c in _chats)
        if (_selectedIds.contains(c.id)) c,
    ];
    final previewCard = keyboardUp ? null : _buildForwardPreview(t);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.94,
        minChildSize: 0.55,
        maxChildSize: 0.96,
        builder: (context, scroll) => LayoutBuilder(
          builder: (context, box) {
            final footerMaxH = (box.maxHeight - 160.0) > 120.0 ? (box.maxHeight - 160.0) : box.maxHeight * 0.55;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.title, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                            if (widget.summary.isNotEmpty)
                              Text(
                                widget.summary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Поиск чата…',
                      prefixIcon: const Icon(Icons.search_rounded),
                      isDense: true,
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setState(() => _search.clear()),
                            ),
                    ),
                  ),
                ),
                if (selected.isNotEmpty)
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: selected.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        final c = selected[i];
                        return InputChip(
                          label: Text(chatTitle(c)),
                          onDeleted: () => setState(() => _selectedIds.remove(c.id)),
                        );
                      },
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : filtered.isEmpty
                      ? Center(
                          child: Text('Чаты не найдены', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
                        )
                      : ListView.builder(
                          controller: scroll,
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final c = filtered[i];
                            final checked = _selectedIds.contains(c.id);
                            void toggle(bool next) {
                              setState(() {
                                if (next) {
                                  _selectedIds.add(c.id);
                                } else {
                                  _selectedIds.remove(c.id);
                                }
                              });
                            }

                            return InkWell(
                              onTap: () => toggle(!checked),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                                child: Row(
                                  children: [
                                    Avatar(
                                      title: chatTitle(c),
                                      seed: c.peerId ?? c.id,
                                      mediaId: c.avatarMedia ?? c.peerAvatar,
                                      size: 36,
                                      icon: c.type == 'saved' ? Icons.bookmark_outline : null,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            chatTitle(c),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: t.textTheme.bodyLarge,
                                          ),
                                          Text(
                                            _subtitle(c),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: t.textTheme.bodySmall?.copyWith(
                                              color: t.colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: Checkbox(
                                        value: checked,
                                        onChanged: (v) => toggle(v ?? false),
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                const Divider(height: 1),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: footerMaxH),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                      child: SafeArea(
                        top: false,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ?previewCard,
                            if (widget.isForward && widget.supportsForward)
                              _optionRow(
                                value: _showForwarded,
                                onChanged: (v) => setState(() => _showForwarded = v),
                                label: 'Показывать, что переслано',
                              ),
                            if (widget.isForward &&
                                widget.supportsForward &&
                                _showForwarded &&
                                widget.supportsAnonymous)
                              _optionRow(
                                value: _showSenderName,
                                onChanged: (v) => setState(() => _showSenderName = v),
                                label: 'Показывать имя отправителя',
                              ),
                            if (widget.showHideCaption)
                              _optionRow(
                                value: _showCaption,
                                onChanged: (v) => setState(() => _showCaption = v),
                                label: 'Показывать подпись',
                              ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _comment,
                                    maxLines: 3,
                                    minLines: 1,
                                    decoration: InputDecoration(hintText: widget.commentHint, isDense: true),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: selected.isEmpty
                                      ? null
                                      : () => Navigator.pop(
                                          context,
                                          widget.onConfirm(
                                            selected,
                                            widget.supportsForward && _showForwarded,
                                            widget.supportsForward && _showSenderName,
                                            _showCaption,
                                            _comment.text.trim(),
                                          ),
                                        ),
                                  icon: const Icon(Icons.send_rounded, size: 18),
                                  label: Text(
                                    selected.length > 1
                                        ? '${widget.confirmLabel} (${selected.length})'
                                        : widget.confirmLabel,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
