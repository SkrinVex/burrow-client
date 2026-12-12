import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/media/media_cache.dart';
import '../../core/sync/sync_engine.dart';
import '../../widgets/avatar.dart';
import '../voice/player.dart' show VoiceTrack;
import '../voice/voice_widgets.dart' show VoiceMessageView;
import 'attachments.dart';
import 'burrow_link_card.dart';
import 'link_preview_card.dart';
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

/// Группируются ли два соседних сообщения от одного автора (в пределах 10 минут, без разделителей).
bool sameSenderGroup(MessageRow older, MessageRow newer, {required bool separated}) =>
    !separated &&
    !older.deleted &&
    !newer.deleted &&
    older.senderId == newer.senderId &&
    (newer.createdAt - older.createdAt).abs() <= 10 * 60 * 1000;

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.readByPeer,
    this.senderName,
    this.showAvatarSlot = false,
    this.showAvatar = false,
    this.senderAvatarTitle = '',
    this.senderAvatarMedia,
    this.onSenderTap,
    this.hasTail = true,
    this.reply,
    this.highlighted = false,
    this.onMention,
    this.onRetry,
    this.onReplyTap,
    this.onActions,
    this.onOpenImage,
    this.myUserId,
    this.onReact,
    this.cache,
    this.people = const {},
    this.faces = true,
    this.voiceAccount,
    this.voiceTitle = '',
    this.voiceChat = '',
    this.showOutgoingVoiceDot = false,
  });

  /// Для голосового: чей аккаунт, кто записал и в каком чате (для плеера и уведомления).
  final String? voiceAccount;
  final String voiceTitle;
  final String voiceChat;
  final bool showOutgoingVoiceDot;

  final MessageRow message;
  final MediaCache? cache; // откуда брать вложения
  final bool mine;
  final bool readByPeer;
  final String? senderName; // в группах — имя автора над чужим сообщением
  final bool showAvatarSlot;
  final bool showAvatar;
  final String senderAvatarTitle;
  final String? senderAvatarMedia;
  final VoidCallback? onSenderTap;
  final bool hasTail;
  final ReplyPreview? reply; // цитата, если это ответ
  final bool highlighted; // подсветка после перехода по цитате
  final void Function(String address)? onMention;
  final VoidCallback? onRetry;
  final VoidCallback? onReplyTap;
  final VoidCallback? onActions;
  final void Function(Attachment a)? onOpenImage;
  final String? myUserId;
  final void Function(String emoji, bool on)? onReact;

  /// Кто есть кто в чате: user_id → (имя, аватарка). Для реакций с лицами.
  final Map<String, (String, String?)> people;

  /// Сколько реакций на сообщении, пока вместо чисел показываем лица (как в Telegram).
  static const facesUpTo = 3;

  /// Показывать лица тех, кто поставил реакцию. В канале реакции анонимны — только числа.
  final bool faces;

  static const _avatarSize = 32.0;
  static const _avatarGap = 8.0;

  @override
  Widget build(BuildContext context) {
    final c = context.burrow;
    final bg = mine ? c.bubbleOut : c.bubbleIn;
    final fg = mine ? c.onBubbleOut : c.onBubbleIn;
    final metaColor = fg.withValues(alpha: 0.65);
    final content = Content.fromJson(jsonDecode(message.content) as Map<String, dynamic>);
    final failed = message.status == MsgStatus.failed;
    final gutter = showAvatarSlot ? _avatarSize + _avatarGap : 0.0;
    // Широкое окно ПК: пузырь не растягивается на всю ширину.
    final maxBubble = ((MediaQuery.sizeOf(context).width * 0.78).clamp(0.0, 560.0) - gutter).clamp(160.0, 560.0);
    final time = DateFormat.Hm().format(DateTime.fromMillisecondsSinceEpoch(message.createdAt));

    final Widget body = message.deleted
        ? Text(
            'Сообщение удалено',
            style: TextStyle(color: metaColor, fontStyle: FontStyle.italic),
          )
        : _content(context, content, fg, mine ? c.linkOnBubbleOut : c.link, maxBubble);

    final sideTarget = onActions != null && !message.deleted;

    return Stack(
      children: [
        if (sideTarget)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onActions,
              onLongPress: onActions,
              onSecondaryTap: onActions,
            ),
          ),
        Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (showAvatarSlot) ...[
                if (showAvatar)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onSenderTap,
                        child: Avatar(
                          title: senderAvatarTitle,
                          seed: message.senderId,
                          mediaId: senderAvatarMedia,
                          size: _avatarSize,
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: _avatarSize),
                const SizedBox(width: _avatarGap),
              ],
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxBubble),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: failed ? onRetry : () {},
                  onLongPress: sideTarget ? onActions : null,
                  onSecondaryTap: sideTarget ? onActions : null,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
                    decoration: BoxDecoration(
                      color: highlighted ? Color.alphaBlend(c.link.withValues(alpha: 0.28), bg) : bg,
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(Radii.bubble),
                        topRight: const Radius.circular(Radii.bubble),
                        bottomLeft: Radius.circular(mine || !hasTail ? Radii.bubble : 6),
                        bottomRight: Radius.circular(!mine || !hasTail ? Radii.bubble : 6),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (senderName != null)
                          MouseRegion(
                            cursor: onSenderTap != null ? SystemMouseCursors.click : MouseCursor.defer,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: onSenderTap,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  senderName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: c.link, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                              ),
                            ),
                          ),
                        if (reply != null && !message.deleted)
                          _Quote(reply: reply!, accent: mine ? c.linkOnBubbleOut : c.link, fg: fg, onTap: onReplyTap),
                        body,
                        if (!message.deleted) ..._reactions(context, fg),
                        if (failed)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '${message.error ?? 'Не отправлено'} · нажмите, чтобы повторить',
                              style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.editedAt != null)
                              Text('изм. ', style: TextStyle(color: metaColor, fontSize: 11)),
                            Text(time, style: TextStyle(color: metaColor, fontSize: 11)),
                            if (mine) ...[const SizedBox(width: 4), _status(context, metaColor)],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _content(BuildContext context, Content content, Color fg, Color link, double maxBubble) {
    final text = MessageText(
      content: content,
      style: TextStyle(color: fg, fontSize: 15, height: 1.35),
      linkColor: link,
      onMention: onMention,
      mine: mine,
    );
    final atts = Attachment.listFromJson(jsonDecode(message.attachments));
    if (content.type == 'voice' && atts.isNotEmpty && voiceAccount != null) {
      return VoiceMessageView(
        track: VoiceTrack(
          accountId: voiceAccount!,
          chatId: message.chatId,
          messageKey: message.clientMsgId,
          messageId: message.id,
          mine: mine,
          mediaId: atts.first.id,
          createdAt: message.createdAt,
          durationMs: content.duration,
          title: voiceTitle,
          subtitle: voiceChat,
        ),
        levels: content.levels,
        color: fg,
        background: mine ? context.burrow.bubbleOut : context.burrow.bubbleIn,
        mine: mine,
        listened: message.voiceListened,
        showOutgoingDot: showOutgoingVoiceDot,
      );
    }
    final width = (maxBubble - 28).clamp(160.0, 320.0);
    if (atts.isEmpty) {
      final preview = content.type == 'text' ? content.shownPreview : null;
      Widget withCard(Widget? card, [Widget? second]) => card == null && second == null
          ? text
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [text, ?card, ?second],
            );
      final ogCard = preview == null || preview.isEmpty
          ? null
          : LinkPreviewCard(preview: preview, accent: link, fg: fg, maxWidth: width, cache: cache, mine: mine);
      if (content.type != 'text' || !content.text.contains('/')) return withCard(ogCard);
      // Ссылка на профиль, чат или приглашение своего сервера — карточкой с кнопкой вместо превью сайта.
      return Consumer(
        builder: (context, ref, _) {
          final sessions = ref.watch(sessionsProvider).value;
          final found = findBurrowLink(content.text, sessions, sessions?.activeId);
          if (found == null) return withCard(ogCard);
          // Превью относится к другой ссылке текста — показываем и его.
          final other = preview != null && !_sameLink(preview.url, found.uri) ? ogCard : null;
          return withCard(
            other,
            BurrowLinkCard(
              uri: found.uri,
              link: found.link,
              account: found.account,
              accent: link,
              fg: fg,
              maxWidth: width,
            ),
          );
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AttachmentsView(items: atts, cache: cache, maxWidth: width, onOpenImage: onOpenImage),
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
    // Пока реакций мало и известно, чьи они, — показываем лица; дальше — числа.
    final total = counts.values.fold(0, (a, b) => a + b);
    final faces = this.faces && total <= facesUpTo && counts.entries.every((e) => (by[e.key]?.length ?? 0) == e.value);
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
                      padding: EdgeInsets.fromLTRB(9, 3, faces ? 4 : 9, 3),
                      child: faces
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(e.key, style: const TextStyle(fontSize: 14)),
                                const SizedBox(width: 4),
                                _Faces(ids: by[e.key]!, people: people, myId: myUserId),
                              ],
                            )
                          : Text(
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
    // Ошибка — залитый значок цвета текста: красный на оранжевом пузыре не читается.
    if (message.status == MsgStatus.failed) {
      return Icon(Icons.error_rounded, size: 15, color: color.withValues(alpha: 1), semanticLabel: semantics);
    }
    return Icon(icon, size: 14, color: color, semanticLabel: semantics);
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

/// Аватарки поставивших реакцию, внахлёст.
class _Faces extends StatelessWidget {
  const _Faces({required this.ids, required this.people, required this.myId});

  final List<String> ids;
  final Map<String, (String, String?)> people;
  final String? myId;

  @override
  Widget build(BuildContext context) {
    const size = 20.0, step = 13.0;
    final shown = ids.take(3).toList();
    return SizedBox(
      width: size + step * (shown.length - 1),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1.2),
                ),
                child: Avatar(
                  title: people[shown[i]]?.$1 ?? (shown[i] == myId ? 'Я' : '?'),
                  seed: shown[i],
                  mediaId: people[shown[i]]?.$2,
                  size: size - 2.4,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Одна и та же ссылка, записанная по-разному: регистр хоста, слэш в конце.
bool _sameLink(String a, Uri b) {
  final u = Uri.tryParse(a);
  if (u == null) return false;
  String norm(Uri x) =>
      '${x.scheme.toLowerCase()}://${x.host.toLowerCase()}:${x.port}'
      '${x.path.replaceFirst(RegExp(r'/+$'), '')}?${x.query}';
  return norm(u) == norm(b);
}
