import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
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
    final domain = ref.read(sessionProvider).value?.domain ?? '';
    if (api == null) return;
    User? user;
    String? error;
    try {
      user = await api.user(address);
    } on ApiException catch (e) {
      error = e.code == 'federation_disabled'
          ? 'Пользователь другого сервера. Переписка между серверами появится с федерацией.'
          : e.message;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(title: user?.title ?? address.substring(1), size: 72),
            const SizedBox(height: 12),
            Text(user?.title ?? address, style: Theme.of(context).textTheme.titleLarge),
            Text(displayAddress(user?.address ?? address, domain)),
            if (user?.bio.isNotEmpty ?? false) ...[const SizedBox(height: 8), Text(user!.bio)],
            if (error != null) ...[const SizedBox(height: 8), Text(error, textAlign: TextAlign.center)],
          ],
        ),
      ),
    );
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
    final canPost = chat == null || chat.type != 'channel' || chat.role == 'owner' || chat.role == 'admin';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Avatar(title: title, size: 38, icon: chat?.type == 'saved' ? Icons.bookmark_outline : null),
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
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              itemCount: msgs.length,
              itemBuilder: (_, i) {
                final m = msgs[msgs.length - 1 - i];
                final mine = m.senderId == session?.userId;
                return MessageBubble(
                  key: ValueKey(m.clientMsgId),
                  message: m,
                  mine: mine,
                  readByPeer: m.chatSeq != null && m.chatSeq! <= (chat?.peerReadUpTo ?? 0),
                  senderName: group && !mine ? displayAddress(m.sender, session?.domain ?? '') : null,
                  onMention: _showProfile,
                  onRetry: () => engine?.retry(m.clientMsgId),
                );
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
