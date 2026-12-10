import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import 'message_text.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.readByPeer,
    this.senderName,
    this.onMention,
    this.onRetry,
  });

  final MessageRow message;
  final bool mine;
  final bool readByPeer;
  final String? senderName; // в группах — имя автора над чужим сообщением
  final void Function(String address)? onMention;
  final VoidCallback? onRetry;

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
        : MessageText(
            content: content,
            style: TextStyle(color: fg, fontSize: 15, height: 1.35),
            linkColor: mine ? c.linkOnBubbleOut : c.link,
            onMention: onMention,
          );

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        child: GestureDetector(
          onTap: message.status == MsgStatus.failed ? onRetry : null,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
            decoration: BoxDecoration(
              color: bg,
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
                body,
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
