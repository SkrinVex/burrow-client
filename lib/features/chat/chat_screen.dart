import 'dart:async';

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
              reverse: true,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
              itemCount: msgs.length,
              itemBuilder: (_, i) {
                final m = msgs[msgs.length - 1 - i];
                final older = i + 1 < msgs.length ? msgs[msgs.length - 2 - i] : null;
                final mine = m.senderId == session?.userId;
                final bubble = MessageBubble(
                  key: ValueKey(m.clientMsgId),
                  message: m,
                  mine: mine,
                  readByPeer: m.chatSeq != null && m.chatSeq! <= (chat?.peerReadUpTo ?? 0),
                  senderName: group && !mine
                      ? names[m.senderId] ?? displayAddress(m.sender, session?.domain ?? '')
                      : null,
                  onMention: _showProfile,
                  onRetry: () => engine?.retry(m.clientMsgId),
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
              onSend: (text) => engine?.sendText(widget.chatId, text),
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
