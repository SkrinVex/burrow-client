import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/sync/sync_engine.dart' show SyncEngine;
import '../../widgets/avatar.dart';
import '../chats/chats_screen.dart' show chatTitle;

/// Идентификатор виртуального «Избранного», если чат ещё не сохранён в локальной базе.
const virtualSavedChatId = '__burrow_saved__';

/// Возвращает реальный chat_id цели (при необходимости получая «Избранное» через API).
Future<String> resolveTargetChatId(ChatRow target, ApiClient api, {String? myUsername}) async {
  if (target.id != virtualSavedChatId) return target.id;
  final list = await api.chats();
  for (final c in list) {
    if (c.type == 'saved') return c.id;
  }
  if (myUsername != null && myUsername.isNotEmpty) {
    final saved = await api.openDirect(myUsername);
    return saved.id;
  }
  throw StateError('Чат «Избранное» не найден');
}

/// Выбор получателей и настроек пересылки сообщений.
class ForwardChoice {
  const ForwardChoice({required this.targets, this.hideSender = false, this.hideCaption = false, this.comment = ''});

  final List<ChatRow> targets;
  final bool hideSender;
  final bool hideCaption;
  final String comment;
}

/// Выбор получателей для входящих файлов/текста из сторонних приложений.
class ShareChoice {
  const ShareChoice({required this.targets, this.caption = ''});

  final List<ChatRow> targets;
  final String caption;
}

/// Показывает нижний лист выбора чатов для пересылки (с «Избранным» наверху).
Future<ForwardChoice?> showForwardPickerSheet(
  BuildContext context, {
  required String accountId,
  required AppDatabase db,
  required List<MessageRow> messages,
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
      showHideSender: true,
      showHideCaption: hasMediaWithCaption,
      onConfirm: (targets, hideSender, hideCaption, comment) =>
          ForwardChoice(targets: targets, hideSender: hideSender, hideCaption: hideCaption, comment: comment),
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
    showHideSender: false,
    showHideCaption: false,
    onConfirm: (targets, _, _, comment) => ShareChoice(targets: targets, caption: comment),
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
    required this.showHideSender,
    required this.showHideCaption,
    required this.onConfirm,
  });

  final String title;
  final String summary;
  final String confirmLabel;
  final String commentHint;
  final String accountId;
  final AppDatabase db;
  final bool showHideSender;
  final bool showHideCaption;
  final T Function(List<ChatRow> targets, bool hideSender, bool hideCaption, String comment) onConfirm;

  @override
  State<_ChatPickerSheet<T>> createState() => _ChatPickerSheetState<T>();
}

class _ChatPickerSheetState<T> extends State<_ChatPickerSheet<T>> {
  final _search = TextEditingController();
  final _comment = TextEditingController();
  final _selectedIds = <String>{};
  List<ChatRow> _chats = const [];
  bool _loading = true;
  bool _hideSender = false;
  bool _hideCaption = false;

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
    if (!mounted) return;
    setState(() {
      _chats = combined;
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

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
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

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (context, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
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
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
                height: 40,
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
                        return CheckboxListTile(
                          value: checked,
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedIds.add(c.id);
                              } else {
                                _selectedIds.remove(c.id);
                              }
                            });
                          },
                          secondary: Avatar(
                            title: chatTitle(c),
                            seed: c.peerId ?? c.id,
                            mediaId: c.avatarMedia ?? c.peerAvatar,
                            size: 40,
                            icon: c.type == 'saved' ? Icons.bookmark_outline : null,
                          ),
                          title: Text(chatTitle(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(_subtitle(c), maxLines: 1, overflow: TextOverflow.ellipsis),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.showHideSender)
                      CheckboxListTile(
                        value: _hideSender,
                        onChanged: (v) => setState(() => _hideSender = v ?? false),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Скрыть имя отправителя'),
                      ),
                    if (widget.showHideCaption)
                      CheckboxListTile(
                        value: _hideCaption,
                        onChanged: (v) => setState(() => _hideCaption = v ?? false),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Скрыть подпись к вложениям'),
                      ),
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
                                  widget.onConfirm(selected, _hideSender, _hideCaption, _comment.text.trim()),
                                ),
                          icon: const Icon(Icons.send_rounded, size: 18),
                          label: Text(
                            selected.length > 1 ? '${widget.confirmLabel} (${selected.length})' : widget.confirmLabel,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
