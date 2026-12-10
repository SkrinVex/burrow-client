import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/media/media_cache.dart';
import '../../core/sync/sync_engine.dart';
import 'attachments.dart';
import 'message_text.dart';

/// Что показать в цитате над ответом.
class ReplyPreview {
  const ReplyPreview({required this.author, required this.text});

  final String author;
  final String text;

  /// Короткий текст сообщения для цитаты и плашки ответа.
  static String snippet(MessageRow? m) {
    if (m == null) return 'Сообщение не загружено';
    if (m.deleted) return 'Сообщение удалено';
    final c = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
    return SyncEngine.previewOf(c, Attachment.listFromJson(jsonDecode(m.attachments)));
  }
}

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.readByPeer,
    this.senderName,
    this.reply,
    this.highlighted = false,
    this.onMention,
    this.onRetry,
    this.onReplyTap,
    this.myUserId,
    this.onReact,
    this.cache,
  });

  final MessageRow message;
  final MediaCache? cache; // откуда брать вложения
  final bool mine;
  final bool readByPeer;
  final String? senderName; // в группах — имя автора над чужим сообщением
  final ReplyPreview? reply; // цитата, если это ответ
  final bool highlighted; // подсветка после перехода по цитате
  final void Function(String address)? onMention;
  final VoidCallback? onRetry;
  final VoidCallback? onReplyTap;
  final String? myUserId;
  final void Function(String emoji, bool on)? onReact;

  @override
  Widget build(BuildContext context) {
    final c = context.burrow;
    final bg = mine ? c.bubbleOut : c.bubbleIn;
    final fg = mine ? c.onBubbleOut : c.onBubbleIn;
    final metaColor = fg.withValues(alpha: 0.65);
    final content = Content.fromJson(jsonDecode(message.content) as Map<String, dynamic>);
    final time = DateFormat.Hm().format(DateTime.fromMillisecondsSinceEpoch(message.createdAt));

    final Widget body = message.deleted
        ? Text(
            'Сообщение удалено',
            style: TextStyle(color: metaColor, fontStyle: FontStyle.italic),
          )
        : _content(context, content, fg, mine ? c.linkOnBubbleOut : c.link);

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        child: GestureDetector(
          onTap: message.status == MsgStatus.failed ? onRetry : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
            decoration: BoxDecoration(
              color: highlighted ? Color.alphaBlend(c.link.withValues(alpha: 0.28), bg) : bg,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(Radii.bubble),
                topRight: const Radius.circular(Radii.bubble),
                bottomLeft: Radius.circular(mine ? Radii.bubble : 6),
                bottomRight: Radius.circular(mine ? 6 : Radii.bubble),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (senderName != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      senderName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.link, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                if (reply != null && !message.deleted)
                  _Quote(reply: reply!, accent: mine ? c.linkOnBubbleOut : c.link, fg: fg, onTap: onReplyTap),
                body,
                if (!message.deleted) ..._reactions(context, fg),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (message.editedAt != null) Text('изм. ', style: TextStyle(color: metaColor, fontSize: 11)),
                    Text(time, style: TextStyle(color: metaColor, fontSize: 11)),
                    if (mine) ...[const SizedBox(width: 4), _status(context, metaColor)],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Content content, Color fg, Color link) {
    final text = MessageText(
      content: content,
      style: TextStyle(color: fg, fontSize: 15, height: 1.35),
      linkColor: link,
      onMention: onMention,
    );
    final atts = Attachment.listFromJson(jsonDecode(message.attachments));
    if (atts.isEmpty) return text;
    final width = (MediaQuery.sizeOf(context).width * 0.78 - 28).clamp(160.0, 320.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AttachmentsView(items: atts, cache: cache, maxWidth: width),
        if (content.text.isNotEmpty) ...[const SizedBox(height: 6), text],
      ],
    );
  }

  /// Реакции под текстом: эмодзи и число; свои — подсвечены, нажатие снимает или ставит.
  List<Widget> _reactions(BuildContext context, Color fg) {
    final counts = (jsonDecode(message.reactions) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, (v as num).toInt()),
    );
    if (counts.isEmpty) return const [];
    final by = parseReactedBy(jsonDecode(message.reactedBy));
    final accent = mine ? context.burrow.linkOnBubbleOut : context.burrow.link;
    return [
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final e in counts.entries)
            Builder(
              builder: (context) {
                final own = myUserId != null && (by[e.key]?.contains(myUserId) ?? false);
                return Material(
                  color: own ? accent.withValues(alpha: 0.28) : fg.withValues(alpha: 0.08),
                  shape: StadiumBorder(side: own ? BorderSide(color: accent, width: 1.2) : BorderSide.none),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: onReact == null ? null : () => onReact!(e.key, !own),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      child: Text(
                        '${e.key} ${e.value}',
                        style: TextStyle(color: fg, fontSize: 13, fontWeight: own ? FontWeight.w600 : null),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    ];
  }

  /// ⏱ отправляется, ✓ отправлено, ✓✓ прочитано, ! ошибка (нажмите, чтобы повторить).
  Widget _status(BuildContext context, Color color) {
    final (icon, semantics) = switch (message.status) {
      MsgStatus.failed => (Icons.error_outline, 'Не отправлено, нажмите, чтобы повторить'),
      MsgStatus.sending => (Icons.schedule, 'Отправляется'),
      _ when readByPeer => (Icons.done_all, 'Прочитано'),
      _ => (Icons.done, 'Отправлено'),
    };
    final c = message.status == MsgStatus.failed ? Theme.of(context).colorScheme.error : color;
    return Icon(icon, size: 14, color: c, semanticLabel: semantics);
  }
}

/// Цитата оригинала внутри ответа: полоска цвета акцента, автор и начало текста.
class _Quote extends StatelessWidget {
  const _Quote({required this.reply, required this.accent, required this.fg, this.onTap});

  final ReplyPreview reply;
  final Color accent;
  final Color fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 6),
      child: Material(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 3, color: accent),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(9, 5, 10, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          reply.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        Text(
                          reply.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
