import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../chats/chats_screen.dart';
import 'composer.dart';
import 'message_bubble.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  StreamSubscription<dynamic>? _typingSub;
  final _typing = <String, Timer>{};
  int _markedUpTo = 0;
  MessageRow? _replyTo; // на что отвечаем
  String? _highlight; // clientMsgId оригинала, к которому перешли по цитате
  Timer? _highlightTimer;
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{}; // clientMsgId → ключ пузыря, для перехода к нему

  @override
  void initState() {
    super.initState();
    final engine = ref.read(engineProvider);
    unawaited(engine?.loadHistory(widget.chatId).catchError((_) => 0));
    _typingSub = engine?.ephemeral.listen((e) {
      if (e.type != 'typing' || e.data['chat_id'] != widget.chatId) return;
      final user = e.data['user_id'] as String;
      _typing[user]?.cancel();
      _typing[user] = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _typing.remove(user));
      });
      setState(() {});
    });
  }

  @override
  void dispose() {
    _typingSub?.cancel();
    _highlightTimer?.cancel();
    _scroll.dispose();
    for (final t in _typing.values) {
      t.cancel();
    }
    super.dispose();
  }

  void _markRead(List<MessageRow> msgs, ChatRow chat) {
    final top = msgs.lastWhere((m) => m.chatSeq != null, orElse: () => msgs.first).chatSeq ?? 0;
    if (top > chat.readUpTo && top > _markedUpTo) {
      _markedUpTo = top;
      unawaited(ref.read(engineProvider)?.markRead(widget.chatId, top));
    }
  }

  Future<void> _showProfile(String address) async {
    final api = ref.read(apiProvider);
    final session = ref.read(sessionProvider).value;
    if (api == null || session == null) return;
    User? user;
    String? error;
    try {
      user = await api.user(address);
    } on ApiException catch (e) {
      error = e.code == 'federation_disabled'
          ? 'Пользователь другого сервера. Переписка между серверами пока недоступна.'
          : e.message;
    } catch (_) {
      error = 'Не удалось загрузить профиль';
    }
    if (!mounted) return;
    final canWrite = user != null && user.id != session.userId && widget.chatId != _directWith(user.id);
    final open = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar(title: user?.title ?? (address.length > 1 ? address.substring(1) : '?'), seed: user?.id, size: 80),
              const SizedBox(height: 12),
              Text(user?.title ?? address, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(
                displayAddress(user?.address ?? address, session.domain),
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              if (user?.bio.isNotEmpty ?? false) ...[const SizedBox(height: 12), Text(user!.bio)],
              if (error != null) ...[const SizedBox(height: 12), Text(error, textAlign: TextAlign.center)],
              if (canWrite) ...[
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Написать'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (open != true || user == null || !mounted) return;
    try {
      final chat = await api.openDirect(user.address);
      if (mounted) unawaited(context.push('/chat/${chat.id}'));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Имя автора для цитаты: «Вы», имя участника группы или собеседника.
  String _author(MessageRow m, Map<String, String> names, ChatRow? chat, String myId, String domain) {
    if (m.senderId == myId) return 'Вы';
    return names[m.senderId] ??
        (chat?.type == 'direct' && chat?.peerName != null ? chat!.peerName! : displayAddress(m.sender, domain));
  }

  /// Перейти к оригиналу по цитате. Если пузырь далеко и ещё не построен,
  /// сначала прокручиваем примерно к нему, потом точно.
  Future<void> _jumpTo(List<MessageRow> msgs, String messageId) async {
    final idx = msgs.indexWhere((m) => m.id == messageId);
    if (idx < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Исходное сообщение не загружено')));
      return;
    }
    final target = msgs[idx];
    final fromBottom = msgs.length - 1 - idx;
    for (var attempt = 0; attempt < 4; attempt++) {
      if (!mounted) return;
      final ctx = _keys[target.clientMsgId]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
        break;
      }
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      final estimate = (fromBottom * 64.0).clamp(0.0, p.maxScrollExtent);
      _scroll.jumpTo(estimate);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    setState(() => _highlight = target.clientMsgId);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _highlight = null);
    });
  }

  Future<void> _actions(MessageRow m) async {
    if (m.deleted) return;
    final text = ReplyPreview.snippet(m);
    final canReply = m.id != null;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canReply)
                ListTile(
                  leading: const Icon(Icons.reply_rounded),
                  title: const Text('Ответить'),
                  onTap: () => Navigator.pop(context, 'reply'),
                ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Копировать текст'),
                onTap: () => Navigator.pop(context, 'copy'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'reply':
        setState(() => _replyTo = m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        }
    }
  }

  /// id личного чата с пользователем, если этот экран — он; иначе null.
  String? _directWith(String userId) {
    final chat = ref.read(chatProvider(widget.chatId)).value;
    return chat?.type == 'direct' && chat?.peerId == userId ? chat?.id : null;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).value;
    final chat = ref.watch(chatProvider(widget.chatId)).value;
    final msgs = ref.watch(messagesProvider(widget.chatId)).value ?? const <MessageRow>[];
    final engine = ref.watch(engineProvider);
    final conn = connLabel(ref.watch(connStateProvider).value);
    final t = Theme.of(context);

    if (chat != null && msgs.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markRead(msgs, chat));
    }

    final title = chat == null ? '' : chatTitle(chat);
    final subtitle =
        conn ??
        (_typing.isNotEmpty
            ? 'печатает…'
            : switch (chat?.type) {
                'direct' => displayAddress(chat?.peerAddress ?? '', session?.domain ?? ''),
                'saved' => 'заметки для себя',
                _ => null,
              });
    final group = chat?.type == 'group' || chat?.type == 'channel';
    final names = group ? ref.watch(memberNamesProvider(widget.chatId)).value ?? const {} : const <String, String>{};
    final canPost = chat == null || chat.type != 'channel' || chat.role == 'owner' || chat.role == 'admin';
    final byId = {for (final m in msgs) ?m.id: m};
    final myId = session?.userId ?? '';
    final domain = session?.domain ?? '';
    final replyTo = _replyTo;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Avatar(
              title: title,
              seed: chat?.peerId ?? chat?.id,
              size: 40,
              icon: chat?.type == 'saved' ? Icons.bookmark_outline : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(subtitle, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              reverse: true,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
              itemCount: msgs.length,
              itemBuilder: (_, i) {
                final m = msgs[msgs.length - 1 - i];
                final older = i + 1 < msgs.length ? msgs[msgs.length - 2 - i] : null;
                final mine = m.senderId == session?.userId;
                final original = m.replyTo == null ? null : byId[m.replyTo];
                final bubble = _SwipeToReply(
                  key: _keys.putIfAbsent(m.clientMsgId, GlobalKey.new),
                  enabled: canPost && m.id != null && !m.deleted,
                  onReply: () => setState(() => _replyTo = m),
                  child: GestureDetector(
                    onLongPress: () => _actions(m),
                    onSecondaryTap: () => _actions(m),
                    child: MessageBubble(
                      message: m,
                      mine: mine,
                      highlighted: _highlight == m.clientMsgId,
                      readByPeer: m.chatSeq != null && m.chatSeq! <= (chat?.peerReadUpTo ?? 0),
                      senderName: group && !mine
                          ? names[m.senderId] ?? displayAddress(m.sender, session?.domain ?? '')
                          : null,
                      reply: m.replyTo == null
                          ? null
                          : ReplyPreview(
                              author: original == null ? 'Сообщение' : _author(original, names, chat, myId, domain),
                              text: ReplyPreview.snippet(original),
                            ),
                      onReplyTap: () => _jumpTo(msgs, m.replyTo!),
                      onMention: _showProfile,
                      onRetry: () => engine?.retry(m.clientMsgId),
                    ),
                  ),
                );
                if (older != null && _sameDay(older.createdAt, m.createdAt)) return bubble;
                return Column(children: [_DayPill(m.createdAt), bubble]);
              },
            ),
          ),
          if (canPost)
            Composer(
              chatId: widget.chatId,
              api: ref.watch(apiProvider),
              myUserId: session?.userId ?? '',
              myDomain: session?.domain ?? '',
              mentionsEnabled: chat?.type != 'saved',
              onTyping: () => engine?.sendTyping(widget.chatId),
              reply: replyTo == null
                  ? null
                  : ReplyPreview(
                      author: _author(replyTo, names, chat, myId, domain),
                      text: ReplyPreview.snippet(replyTo),
                    ),
              onCancelReply: () => setState(() => _replyTo = null),
              onSend: (text) {
                engine?.sendText(widget.chatId, text, replyTo: _replyTo?.id);
                setState(() => _replyTo = null);
              },
            ),
        ],
      ),
    );
  }
}

bool _sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a);
  final y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// Дата над первым сообщением дня — плавающая «пилюля».
class _DayPill extends StatelessWidget {
  const _DayPill(this.at);

  final int at;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = DateTime.fromMillisecondsSinceEpoch(at);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final label = switch (today.difference(day).inDays) {
      0 => 'Сегодня',
      1 => 'Вчера',
      _ => DateFormat(d.year == now.year ? 'd MMMM' : 'd MMMM y', 'ru').format(d),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: t.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(Radii.pill),
        ),
        child: Text(label, style: t.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Свайп пузыря влево — «Ответить», как в мобильных мессенджерах.
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({super.key, required this.child, required this.onReply, this.enabled = true});

  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> with SingleTickerProviderStateMixin {
  static const _trigger = 64.0;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  double _dx = 0;
  double _from = 0;
  bool _armed = false;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    final dx = (_dx + d.delta.dx).clamp(-_trigger * 1.4, 0.0);
    final armed = dx <= -_trigger;
    if (armed && !_armed) HapticFeedback.selectionClick();
    setState(() {
      _dx = dx;
      _armed = armed;
    });
  }

  void _end(DragEndDetails _) {
    if (_armed) widget.onReply();
    _armed = false;
    _from = _dx;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final progress = (-_dx / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          Positioned(
            right: 8,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.6 + 0.4 * progress,
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: Icon(Icons.reply_rounded, size: 18, color: context.burrow.link),
                ),
              ),
            ),
          ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}
