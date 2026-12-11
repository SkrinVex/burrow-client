import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/push/notifications.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/text/last_seen.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../chats/chats_screen.dart';
import 'attachments.dart' show saveAs;
import 'composer.dart';
import 'message_bubble.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> with WidgetsBindingObserver {
  StreamSubscription<dynamic>? _typingSub;
  StreamSubscription<dynamic>? _incomingSub;

  // Лента: сколько последних сообщений читаем из базы; растёт при прокрутке вверх.
  int _limit = 100;
  bool _loadingOlder = false;
  bool _noOlder = false; // на сервере старше ничего нет
  bool? _historyFailed; // первая загрузка не удалась (например, чата больше нет)
  final _typing = <String, Timer>{};
  int _markedUpTo = 0;
  MessageRow? _replyTo; // на что отвечаем
  MessageRow? _editing; // что правим
  String? _highlight; // clientMsgId оригинала, к которому перешли по цитате
  Timer? _highlightTimer;
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{}; // clientMsgId → ключ пузыря, для перехода к нему

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final engine = ref.read(engineProvider);
    unawaited(Notifications.cancelChat(widget.chatId));
    unawaited(
      engine?.loadHistory(widget.chatId).then<void>((_) => _historyFailed = false).catchError((Object e) {
        if (e is ApiException && e.isPermanent && mounted) setState(() => _historyFailed = true);
      }),
    );
    _scroll.addListener(_onScroll);
    _typingSub = engine?.ephemeral.listen((e) {
      final user = e.data['user_id'];
      if (e.type != 'typing' || e.data['chat_id'] != widget.chatId || user is! String) return;
      _typing[user]?.cancel();
      _typing[user] = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _typing.remove(user));
      });
      setState(() {});
    });
    // Написал — значит, больше не печатает.
    _incomingSub = engine?.incoming.listen((m) {
      if (m.chatId == widget.chatId && _typing.containsKey(m.senderId)) {
        _typing.remove(m.senderId)?.cancel();
        if (mounted) setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Вернулись в приложение с открытым чатом — убрать его уведомления и отметить прочитанным.
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(Notifications.cancelChat(widget.chatId));
      setState(() {});
    }
  }

  /// Долистали почти до верха — показать больше из базы, а если там кончилось, догрузить с сервера.
  void _onScroll() {
    if (!_scroll.hasClients || _loadingOlder) return;
    final p = _scroll.position;
    if (p.pixels < p.maxScrollExtent - 600) return;
    final msgs = ref.read(messagesProvider((widget.chatId, _limit))).value ?? const [];
    if (msgs.length >= _limit) {
      setState(() => _limit += 100);
      return;
    }
    if (_noOlder) return;
    final oldest = msgs.where((m) => m.chatSeq != null).firstOrNull?.chatSeq;
    if (oldest == null || oldest <= 1) {
      _noOlder = true;
      return;
    }
    final engine = ref.read(engineProvider);
    if (engine == null) return;
    setState(() => _loadingOlder = true);
    engine
        .loadHistory(widget.chatId, before: oldest)
        .then((n) {
          if (n == 0) _noOlder = true;
          if (mounted) setState(() => _limit += 100);
        })
        .catchError((Object _) {})
        .whenComplete(() {
          if (mounted) setState(() => _loadingOlder = false);
        });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _typingSub?.cancel();
    _incomingSub?.cancel();
    _highlightTimer?.cancel();
    _scroll.dispose();
    for (final t in _typing.values) {
      t.cancel();
    }
    super.dispose();
  }

  void _markRead(List<MessageRow> msgs, ChatRow chat) {
    // Окно свёрнуто или не в фокусе — пользователь не видит сообщений: не читаем за него.
    if (!appInForeground() || !mounted) return;
    final top = msgs.lastWhere((m) => m.chatSeq != null, orElse: () => msgs.first).chatSeq ?? 0;
    if (top > chat.readUpTo && top > _markedUpTo) {
      _markedUpTo = top;
      unawaited(ref.read(engineProvider)?.markRead(widget.chatId, top));
    }
  }

  void _showProfile(String address) => context.push('/user/${Uri.encodeComponent(address)}');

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

  static const quickReactions = ['👍', '❤️', '😂', '🔥', '😮', '😢'];

  /// Действие с сообщением на сервере; ошибку показываем внизу.
  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      debugPrint('message action: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
      }
    }
  }

  void _react(MessageRow m, String emoji, bool on) {
    final engine = ref.read(engineProvider);
    if (engine == null || m.id == null) return;
    _run(() => engine.react(m.id!, emoji, on: on));
  }

  Future<void> _actions(MessageRow m, ChatRow? chat) async {
    if (m.deleted) return;
    final myId = ref.read(sessionProvider).value?.userId;
    final mine = m.senderId == myId;
    final sent = m.id != null;
    final content = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
    final atts = Attachment.listFromJson(jsonDecode(m.attachments));
    // Править можно текст и подпись к фото/файлу.
    final editable = content.type == 'text' || content.type == 'media';
    final unsent = m.status != MsgStatus.sent;
    final admin = chat?.role == 'owner' || chat?.role == 'admin';
    final canPost = chat == null || chat.type != 'channel' || admin;
    final mineReactions = parseReactedBy(jsonDecode(m.reactedBy)).entries
        .where((e) => e.value.contains(myId))
        .map((e) => e.key)
        .toSet();
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sent)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final e in quickReactions)
                        IconButton(
                          isSelected: mineReactions.contains(e),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            backgroundColor: mineReactions.contains(e)
                                ? Theme.of(context).colorScheme.primaryContainer
                                : null,
                          ),
                          onPressed: () => Navigator.pop(context, 'react:$e'),
                          icon: Text(e, style: const TextStyle(fontSize: 24)),
                        ),
                    ],
                  ),
                ),
              if (sent && canPost)
                ListTile(
                  leading: const Icon(Icons.reply_rounded),
                  title: const Text('Ответить'),
                  onTap: () => Navigator.pop(context, 'reply'),
                ),
              if (sent && mine && editable && canPost)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Изменить'),
                  onTap: () => Navigator.pop(context, 'edit'),
                ),
              if (m.status == MsgStatus.failed)
                ListTile(
                  leading: const Icon(Icons.refresh_rounded),
                  title: const Text('Отправить ещё раз'),
                  onTap: () => Navigator.pop(context, 'retry'),
                ),
              for (final (i, a) in atts.indexed)
                ListTile(
                  leading: const Icon(Icons.save_alt_rounded),
                  title: Text(atts.length == 1 ? 'Сохранить как…' : 'Сохранить «${a.name}»'),
                  onTap: () => Navigator.pop(context, 'save:$i'),
                ),
              if (content.text.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Копировать текст'),
                  onTap: () => Navigator.pop(context, 'copy'),
                ),
              if (unsent)
                ListTile(
                  leading: Icon(Icons.close_rounded, color: Theme.of(context).colorScheme.error),
                  title: Text('Отменить отправку', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  onTap: () => Navigator.pop(context, 'cancel'),
                ),
              if (sent)
                ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
                  title: Text('Удалить', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  onTap: () => Navigator.pop(context, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final engine = ref.read(engineProvider);
    if (action.startsWith('react:')) {
      final e = action.substring(6);
      _react(m, e, !mineReactions.contains(e));
      return;
    }
    if (action.startsWith('save:')) {
      final i = int.parse(action.substring(5));
      await saveAs(context, atts[i], ref.read(mediaCacheProvider));
      return;
    }
    switch (action) {
      case 'reply':
        setState(() {
          _editing = null;
          _replyTo = m;
        });
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = m;
        });
      case 'retry':
        await engine?.retry(m.clientMsgId);
      case 'cancel':
        await engine?.cancel(m.clientMsgId);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: content.text));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        }
      case 'delete':
        final forAll = await _confirmDelete(canForAll: mine || admin, direct: chat?.type == 'direct');
        if (forAll == null || engine == null) return;
        await _run(() => engine.deleteMessage(m.id!, forAll: forAll));
    }
  }

  /// null — передумали; true — у всех; false — только у себя.
  Future<bool?> _confirmDelete({required bool canForAll, required bool direct}) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Удалить сообщение?'),
      content: Text(
        canForAll
            ? (direct ? 'Можно удалить у себя или у обоих.' : 'Можно удалить у себя или у всех участников.')
            : 'Сообщение пропадёт только у вас.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('У себя')),
        if (canForAll)
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(direct ? 'У обоих' : 'У всех')),
      ],
    ),
  );

  /// Отправил — лента едет вниз, даже если листал историю.
  void _toBottom() {
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  void _openInfo(ChatRow chat) {
    switch (chat.type) {
      case 'direct':
        if (chat.peerAddress != null) context.push('/user/${Uri.encodeComponent(chat.peerAddress!)}');
      case 'group' || 'channel':
        context.push('/chat/${widget.chatId}/info');
    }
  }

  Future<void> _menu(String action, ChatRow chat, bool muted) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    switch (action) {
      case 'mute':
        await _run(() => api.chatPrefs(widget.chatId, mutedUntil: muted ? 0 : -1));
      case 'pin':
        await _run(() => api.chatPrefs(widget.chatId, pinned: !chat.pinned));
      case 'info':
        _openInfo(chat);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).value;
    final chatRes = ref.watch(chatProvider(widget.chatId));
    final chat = chatRes.value;
    final msgs = ref.watch(messagesProvider((widget.chatId, _limit))).value ?? const <MessageRow>[];
    final engine = ref.watch(engineProvider);
    final conn = connLabel(ref.watch(connStateProvider).value);
    final t = Theme.of(context);

    if (chat != null && msgs.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markRead(msgs, chat));
    }

    // Чата нет в базе, а история не грузится — нас исключили или чат удалён.
    final gone = chat == null && !chatRes.isLoading && _historyFailed == true;
    final title = chat == null ? '' : chatTitle(chat);
    final group = chat?.type == 'group' || chat?.type == 'channel';
    final members = group
        ? ref.watch(membersProvider(widget.chatId)).value ?? const <String, Member>{}
        : const <String, Member>{};
    final names = {for (final e in members.entries) e.key: e.value.user.title};
    final peerLive = chat?.type == 'direct' && chat?.peerId != null
        ? ref.watch(presenceProvider(chat!.peerId!)).value
        : null;
    final String? typingLabel;
    if (_typing.isEmpty) {
      typingLabel = null;
    } else if (!group) {
      typingLabel = 'печатает…';
    } else {
      final who = [for (final id in _typing.keys) names[id] ?? 'Кто-то'];
      typingLabel = who.length == 1 ? '${who.first} печатает…' : '${who.length} человека печатают…';
    }
    final subtitle =
        conn ??
        typingLabel ??
        switch (chat?.type) {
          'direct' =>
            peerLive != null
                ? lastSeenLabel(online: peerLive.online, lastSeen: peerLive.at)
                : displayAddress(chat?.peerAddress ?? '', session?.domain ?? ''),
          'saved' => 'заметки для себя',
          'group' || 'channel' => membersLabel(chat!.memberCount, channel: chat.type == 'channel'),
          _ => null,
        };
    final me = ref.watch(meProvider).value;
    final peerOnline = conn == null && (peerLive?.online ?? false);
    final muted = (chat?.mutedUntil ?? 0) > DateTime.now().millisecondsSinceEpoch;
    final canPost = !gone && chat != null && (chat.type != 'channel' || chat.role == 'owner' || chat.role == 'admin');
    final byId = {for (final m in msgs) ?m.id: m};
    final myId = session?.userId ?? '';
    final domain = session?.domain ?? '';
    final replyTo = _replyTo;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: chat == null ? null : () => _openInfo(chat),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Avatar(
                  title: title,
                  seed: chat?.peerId ?? chat?.id,
                  size: 40,
                  mediaId: chat?.avatarMedia ?? chat?.peerAvatar,
                  online: peerOnline,
                  icon: chat?.type == 'saved' ? Icons.bookmark_outline : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17),
                            ),
                          ),
                          if (muted) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.volume_off_rounded, size: 16, color: t.colorScheme.onSurfaceVariant),
                          ],
                        ],
                      ),
                      if (subtitle != null && subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: peerOnline || typingLabel != null
                                ? t.colorScheme.primary
                                : t.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (chat != null && chat.type != 'saved')
            PopupMenuButton<String>(
              onSelected: (v) => _menu(v, chat, muted),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'mute', child: Text(muted ? 'Включить звук' : 'Без звука')),
                PopupMenuItem(value: 'pin', child: Text(chat.pinned ? 'Открепить' : 'Закрепить')),
                PopupMenuItem(
                  value: 'info',
                  child: Text(chat.type == 'direct' ? 'Профиль' : (chat.type == 'channel' ? 'О канале' : 'О группе')),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (gone)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    'Чат недоступен: его удалили или вас исключили.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                reverse: true,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                itemCount: msgs.length + (_loadingOlder ? 1 : 0),
                itemBuilder: (_, i) {
                  if (i == msgs.length) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(
                        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                    );
                  }
                  final m = msgs[msgs.length - 1 - i];
                  final older = i + 1 < msgs.length ? msgs[msgs.length - 2 - i] : null;
                  final mine = m.senderId == session?.userId;
                  final original = m.replyTo == null ? null : byId[m.replyTo];
                  final bubble = _SwipeToReply(
                    key: _keys.putIfAbsent(m.clientMsgId, GlobalKey.new),
                    enabled: canPost && m.id != null && !m.deleted,
                    onReply: () => setState(() => _replyTo = m),
                    child: GestureDetector(
                      onLongPress: () => _actions(m, chat),
                      onSecondaryTap: () => _actions(m, chat),
                      child: MessageBubble(
                        message: m,
                        cache: ref.watch(mediaCacheProvider),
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
                        myUserId: myId,
                        people: {
                          for (final e in members.entries) e.key: (e.value.user.title, e.value.user.avatarMedia),
                          if (me != null) me.id: (me.title, me.avatarMedia),
                          if (chat?.type == 'direct' && chat?.peerId != null)
                            chat!.peerId!: (chat.peerName ?? '', chat.peerAvatar),
                        },
                        onReact: (e, on) => _react(m, e, on),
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
              mentionsEnabled: chat.type != 'saved',
              onTyping: () => engine?.sendTyping(widget.chatId),
              reply: replyTo == null
                  ? null
                  : ReplyPreview(
                      author: _author(replyTo, names, chat, myId, domain),
                      text: ReplyPreview.snippet(replyTo),
                    ),
              editing: _editing == null
                  ? null
                  : Content.fromJson(jsonDecode(_editing!.content) as Map<String, dynamic>).text,
              onCancelReply: () => setState(() {
                _replyTo = null;
                _editing = null;
              }),
              onSend: (text) {
                final editing = _editing;
                if (editing != null) {
                  if (engine != null) _run(() => engine.edit(editing.id!, text));
                } else {
                  engine?.sendText(widget.chatId, text, replyTo: _replyTo?.id);
                  _toBottom();
                }
                setState(() {
                  _replyTo = null;
                  _editing = null;
                });
              },
              onSendMedia: (files, caption) {
                engine?.sendMedia(widget.chatId, files, caption: caption, replyTo: _replyTo?.id);
                _toBottom();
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
