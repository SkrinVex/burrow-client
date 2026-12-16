import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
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
import '../../widgets/member_tag.dart';
import '../voice/player.dart' show VoiceTrack;
import '../voice/voice_widgets.dart' show VoiceMessageView;
import 'attachments.dart';
import 'burrow_link_card.dart';
import 'link_preview_card.dart';
import 'message_text.dart';
import 'video_note_bubble.dart';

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
    this.senderTag,
    this.senderTagColor = '',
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
    this.onReactors,
    this.cache,
    this.people = const {},
    this.faces = true,
    this.voiceAccount,
    this.voiceTitle = '',
    this.voiceChat = '',
    this.showOutgoingVoiceDot = false,
    this.forward,
    this.onForwardTap,
    this.selecting = false,
    this.selected = false,
    this.onSelectToggle,
  });

  /// Для голосового: чей аккаунт, кто записал и в каком чате (для плеера и уведомления).
  final String? voiceAccount;
  final String voiceTitle;
  final String voiceChat;
  final bool showOutgoingVoiceDot;
  final ForwardInfo? forward;
  final VoidCallback? onForwardTap;
  final bool selecting;
  final bool selected;
  final VoidCallback? onSelectToggle;

  final MessageRow message;
  final MediaCache? cache; // откуда брать вложения
  final bool mine;
  final bool readByPeer;
  final String? senderName; // в группах — имя автора над чужим сообщением
  final String? senderTag;
  final String senderTagColor;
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
  final void Function(String emoji, List<String> ids, int count)? onReactors;

  /// Кто есть кто в чате: user_id → (имя, аватарка). Для реакций с лицами.
  final Map<String, (String, String?)> people;

  /// Максимум аватарок для одного эмодзи.
  static const facesUpTo = 3;

  /// Показывать лица тех, кто поставил реакцию. В канале реакции анонимны — только числа.
  final bool faces;

  static const _avatarSize = 32.0;
  static const _avatarGap = 8.0;

  @override
  Widget build(BuildContext context) {
    if (message.deleted) return const SizedBox.shrink();
    final c = context.burrow;
    final bg = mine ? c.bubbleOut : c.bubbleIn;
    final fg = mine ? c.onBubbleOut : c.onBubbleIn;
    final content = Content.fromJson(jsonDecode(message.content) as Map<String, dynamic>);
    final atts = Attachment.listFromJson(jsonDecode(message.attachments));
    final isVideoNote = content.isVideoNote && atts.isNotEmpty;
    final failed = message.status == MsgStatus.failed;
    final clearCircle = isVideoNote && !failed && forward == null && reply == null;
    final gutter = showAvatarSlot ? _avatarSize + _avatarGap : 0.0;
    // Широкое окно ПК: пузырь не растягивается на всю ширину.
    final maxBubble = ((MediaQuery.sizeOf(context).width * 0.78).clamp(0.0, 560.0) - gutter).clamp(160.0, 560.0);
    final time = DateFormat.Hm().format(DateTime.fromMillisecondsSinceEpoch(message.createdAt));

    final photos = !isVideoNote && content.type != 'voice' && atts.isNotEmpty && atts.every((a) => a.isImage);
    final reactions = _reactions(context, fg);
    final overlayTime = photos && content.text.isEmpty && reactions.isEmpty && !failed;
    final metaColor = overlayTime ? Colors.white : fg.withValues(alpha: 0.65);
    final body = _content(context, content, atts, fg, mine ? c.linkOnBubbleOut : c.link, maxBubble, photos: photos);

    final sideTarget = onActions != null && !selecting;
    final metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message.editedAt != null) Text('изм. ', style: TextStyle(color: metaColor, fontSize: 11)),
        Text(time, style: TextStyle(color: metaColor, fontSize: 11)),
        if (mine) ...[const SizedBox(width: 4), _status(context, metaColor)],
      ],
    );

    final header = <Widget>[
      if (senderName != null)
        MouseRegion(
          cursor: onSenderTap != null && !selecting ? SystemMouseCursors.click : MouseCursor.defer,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: selecting ? onSelectToggle : onSenderTap,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    flex: 2,
                    child: Text(
                      senderName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.link, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                  if (senderTag != null && senderTag!.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: MemberTagBadge(tag: senderTag!, colorHex: senderTagColor, compact: true),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      if (forward != null)
        _ForwardBanner(
          info: forward!,
          accent: mine ? c.linkOnBubbleOut : c.link,
          onTap: selecting ? onSelectToggle : onForwardTap,
        ),
      if (reply != null)
        _Quote(
          reply: reply!,
          accent: mine ? c.linkOnBubbleOut : c.link,
          fg: fg,
          onTap: selecting ? onSelectToggle : onReplyTap,
        ),
    ];
    final footer = <Widget>[
      ...reactions,
      if (failed)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${message.error ?? 'Не отправлено'} · нажмите, чтобы повторить',
            style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      const SizedBox(height: 2),
      if (clearCircle)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
          child: metaRow,
        )
      else
        metaRow,
    ];

    final children = photos
        ? <Widget>[
            if (header.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 3),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: header),
              ),
            Stack(
              children: [
                body,
                if (highlighted)
                  Positioned.fill(
                    child: IgnorePointer(child: ColoredBox(color: c.link.withValues(alpha: 0.2))),
                  ),
                if (overlayTime)
                  Positioned(
                    right: 7,
                    bottom: 6,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: const ShapeDecoration(color: Colors.black54, shape: StadiumBorder()),
                        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), child: metaRow),
                      ),
                    ),
                  ),
              ],
            ),
            if (!overlayTime)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 7),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: footer),
              ),
          ]
        : <Widget>[...header, body, ...footer];

    Widget row = Align(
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
                    onTap: selecting ? onSelectToggle : onSenderTap,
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
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxBubble),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: selecting ? onSelectToggle : (failed ? onRetry : () {}),
                onLongPress: selecting ? onSelectToggle : (sideTarget ? onActions : null),
                onSecondaryTap: selecting ? onSelectToggle : (sideTarget ? onActions : null),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  clipBehavior: photos ? Clip.antiAlias : Clip.none,
                  padding: photos
                      ? EdgeInsets.zero
                      : clearCircle
                      ? const EdgeInsets.all(2)
                      : const EdgeInsets.fromLTRB(14, 9, 14, 7),
                  decoration: BoxDecoration(
                    color: clearCircle
                        ? (highlighted
                              ? Color.alphaBlend(c.link.withValues(alpha: 0.28), Colors.transparent)
                              : Colors.transparent)
                        : (highlighted ? Color.alphaBlend(c.link.withValues(alpha: 0.28), bg) : bg),
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(Radii.bubble),
                      topRight: const Radius.circular(Radii.bubble),
                      bottomLeft: Radius.circular(mine || !hasTail ? Radii.bubble : 6),
                      bottomRight: Radius.circular(!mine || !hasTail ? Radii.bubble : 6),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: clearCircle && mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (selecting) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSelectToggle,
        child: Container(
          decoration: selected
              ? BoxDecoration(color: c.link.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14))
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 22,
                  color: selected ? c.link : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              Expanded(child: AbsorbPointer(child: row)),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        if (sideTarget || onSelectToggle != null)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: sideTarget ? onActions : null,
              onLongPress: onSelectToggle != null
                  ? () {
                      unawaited(HapticFeedback.mediumImpact());
                      onSelectToggle!();
                    }
                  : (sideTarget ? onActions : null),
              onSecondaryTap: sideTarget ? onActions : null,
            ),
          ),
        row,
      ],
    );
  }

  Widget _content(
    BuildContext context,
    Content content,
    List<Attachment> atts,
    Color fg,
    Color link,
    double maxBubble, {
    required bool photos,
  }) {
    final text = MessageText(
      content: content,
      style: TextStyle(color: fg, fontSize: 15, height: 1.35),
      linkColor: link,
      onMention: onMention,
      mine: mine,
    );
    if (content.isVideoNote && atts.isNotEmpty) {
      return VideoNoteBubble(
        messageKey: message.clientMsgId,
        videoMediaId: atts.first.id,
        thumbMediaId: content.thumbnail,
        durationMs: content.duration,
        cache: cache,
        mine: mine,
        listened: message.voiceListened,
        showOutgoingDot: showOutgoingVoiceDot,
        onListened: () {
          if (mine || message.voiceListened || message.id == null || voiceAccount == null) return;
          unawaited(engineById(voiceAccount!)?.markVoiceListened(message.id!));
        },
      );
    }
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
        AttachmentsView(
          items: atts,
          cache: cache,
          maxWidth: photos ? maxBubble : width,
          edgeToEdge: photos,
          onOpenImage: onOpenImage,
          mediaMeta: content.mediaMeta,
          accountId: voiceAccount,
          chatId: message.chatId,
          messageKey: message.clientMsgId,
          voiceTitle: voiceTitle,
          voiceChat: voiceChat,
          createdAt: message.createdAt,
          mine: mine,
          foreground: fg,
        ),
        if (content.text.isNotEmpty)
          Padding(padding: EdgeInsets.fromLTRB(photos ? 14 : 0, 6, photos ? 14 : 0, 0), child: text),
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
                final ids = by[e.key] ?? const <String>[];
                final faces = this.faces && ids.isNotEmpty && e.value <= facesUpTo && ids.length == e.value;
                final show = this.faces && ids.isNotEmpty && onReactors != null
                    ? () => onReactors!(e.key, ids, e.value)
                    : null;
                final own = myUserId != null && ids.contains(myUserId);
                return Material(
                  color: own ? accent.withValues(alpha: 0.28) : fg.withValues(alpha: 0.08),
                  shape: StadiumBorder(side: own ? BorderSide(color: accent, width: 1.2) : BorderSide.none),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onLongPress: show,
                    onSecondaryTap: show,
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

/// Плашка «Переслано от …» над содержимым пересланного сообщения.
class _ForwardBanner extends StatelessWidget {
  const _ForwardBanner({required this.info, required this.accent, this.onTap});

  final ForwardInfo info;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final String label;
    if (info.fromChannel && info.chatTitle.isNotEmpty) {
      label = 'Переслано из «${info.chatTitle}»';
    } else if (info.senderName.isNotEmpty) {
      label = 'Переслано от ${info.senderName}';
    } else if (info.chatTitle.isNotEmpty) {
      label = 'Переслано из «${info.chatTitle}»';
    } else {
      label = 'Переслано';
    }
    final row = Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.shortcut_rounded, size: 14, color: accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: row),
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
