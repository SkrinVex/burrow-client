import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../profile/personal.dart';
import '../../app/server_features.dart';
import '../../app/theme.dart';
import '../../app/appearance.dart';
import '../settings/wallpaper.dart';
import '../../core/push/notifications.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/desktop/tray.dart';
import '../../core/links/burrow_links.dart';
import '../../core/links/link_previewer.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo, ConnState, SyncEngine;
import '../../core/text/last_seen.dart';
import '../../core/text/links.dart' show containsWholeLink;
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/member_tag.dart';
import '../../widgets/panel.dart';
import '../../widgets/skeleton.dart';
import '../chats/chats_screen.dart';
import '../forward/chat_picker_sheet.dart';
import '../media/media_gallery.dart' show copyPhoto, openGallery;
import '../reports/report_sheet.dart';
import '../voice_room/room_sheet.dart';
import '../voice_room/group_activity.dart';
import 'attachments.dart' show AttachmentSaveMenuSection, saveAllAttachments, saveAttachment;
import 'chat_menu.dart';
import 'composer.dart';
import 'message_info_sheet.dart';
import 'message_bubble.dart';
import 'message_search.dart';
import 'middle_scroll.dart';
import 'reactions.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatId, this.focusMessage});

  final String chatId;

  /// client_msg_id сообщения, к которому прокрутить и подсветить при открытии
  /// («Показать в чате» из медиа чата).
  final String? focusMessage;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> with WidgetsBindingObserver {
  StreamSubscription<dynamic>? _typingSub;
  StreamSubscription<dynamic>? _incomingSub;
  SyncEngine? _activeChatEngine;

  static const _initialLimit = 50;
  static const _pageStep = 50;
  static const _collapseThreshold = 150;

  // Лента: сколько последних сообщений читаем из базы; растёт при прокрутке вверх.
  int _limit = _initialLimit;
  bool _loadingOlder = false;
  bool _noOlder = false; // на сервере старше ничего нет
  bool _olderFailed = false; // ошибка догрузки старых сообщений: пауза автодозапросов до прокрутки
  int? _lastOlderBefore;
  bool _recheckOlderAfterExpand = false;
  bool? _historyFailed; // первая загрузка не удалась (например, чата больше нет)
  bool _historyDone = false; // первый запрос истории закончился (успешно или нет)
  bool _hadChat = false; // чат был в базе, пока экран открыт
  String? _lastChatType;
  final _typing = <String, Timer>{};

  /// Что делает: null — печатает, voice — записывает голосовое, upload — отправляет файл.
  final _typingKind = <String, String?>{};
  int _markedUpTo = 0;
  MessageRow? _replyTo; // на что отвечаем
  MessageRow? _editing; // что правим
  String? _editText; // текст правки, которая не ушла (нет сети) — чтобы не пропал
  final Set<String> _selected = <String>{}; // clientMsgId выбранных сообщений
  bool get _selecting => _selected.isNotEmpty;
  bool _searching = false;
  int _navigation = 0;
  bool _locating = false;
  final _checkedGaps = <int>{};
  String? _highlight; // clientMsgId оригинала, к которому перешли по цитате
  Timer? _highlightTimer;
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{}; // clientMsgId → ключ пузыря, для перехода к нему
  List<MessageRow> _cachedMsgs = const [];
  String _cachedChatId = '';
  String _cachedAccountId = '';
  final Map<String, MessageRow?> _extraReplies = {};
  final Set<String> _fetchingReplies = {};

  // Непрочитанные на момент входа в чат: над первым из них — плашка, и чат
  // открывается на ней (как в Telegram). null — ещё не знаем, -1 — непрочитанных не было.
  int? _unreadAfter;
  bool _jumpedToUnread = false;
  final _unreadKey = GlobalKey();
  String? _focus; // ждём, пока сообщение для «Показать в чате» попадёт в ленту
  bool _farFromBottom = false; // показать кнопку «вниз»
  final _keyFocus = FocusNode(debugLabel: 'chat');

  /// Аккаунт, в котором открыт чат: черновик пишется ему, даже если тем временем
  /// переключились на другой.
  AccountInfo? _account;

  void _cancelNotifications() =>
      unawaited(Notifications.cancelChat(widget.chatId, server: _account?.domain, userId: _account?.userId));

  bool _routeReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeReady = true;
    _syncActiveChat();
  }

  void _syncActiveChat([SyncEngine? current]) {
    final target = mounted ? (current ?? ref.read(engineProvider)) : null;
    if (!identical(_activeChatEngine, target)) {
      _activeChatEngine?.setActiveChat(null);
      _activeChatEngine = target;
    }
    final isCurrent = _routeReady && (ModalRoute.of(context)?.isCurrent ?? true);
    final active = mounted && isCurrent && appInForeground() && !_farFromBottom;
    _activeChatEngine?.setActiveChat(active ? widget.chatId : null);
  }

  void _loadInitialHistory(SyncEngine? engine) {
    final chatId = widget.chatId;
    if (engine == null) {
      _historyDone = true;
      return;
    }
    unawaited(
      engine
          .loadHistory(chatId, limit: _initialLimit)
          .then<void>((_) {
            if (mounted && widget.chatId == chatId) _historyFailed = false;
          })
          .catchError((Object e) {
            if (e is ApiException && e.isPermanent && mounted && widget.chatId == chatId) {
              setState(() => _historyFailed = true);
            }
          })
          .whenComplete(() {
            if (mounted && widget.chatId == chatId) setState(() => _historyDone = true);
          }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_keepFocus);
    DesktopTray.hiddenNotifier.addListener(_onTrayHiddenChanged);
    final engine = ref.read(engineProvider);
    _account = ref.read(sessionProvider).value;
    _cancelNotifications();
    _loadInitialHistory(engine);
    _scroll.addListener(_onScroll);
    _focusOn(widget.focusMessage);
    _typingSub = engine?.ephemeral.listen((e) {
      final user = e.data['user_id'];
      if (e.type != 'typing' || e.data['chat_id'] != widget.chatId || user is! String) return;
      _typing[user]?.cancel();
      final kind = e.data['kind'];
      _typingKind[user] = kind is String ? kind : null;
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

  void _onTrayHiddenChanged() {
    _syncActiveChat();
    if (!DesktopTray.isHidden && mounted) {
      _cancelNotifications();
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(ChatScreen old) {
    super.didUpdateWidget(old);
    if (widget.chatId != old.chatId) {
      for (final t in _typing.values) {
        t.cancel();
      }
      _typing.clear();
      _typingKind.clear();
      _selected.clear();
      _replyTo = null;
      _editing = null;
      _editText = null;
      _limit = _initialLimit;
      _loadingOlder = false;
      _noOlder = false;
      _olderFailed = false;
      _lastOlderBefore = null;
      _recheckOlderAfterExpand = false;
      _historyFailed = null;
      _historyDone = false;
      _hadChat = false;
      _lastChatType = null;
      _unreadAfter = null;
      _jumpedToUnread = false;
      _markedUpTo = 0;
      _farFromBottom = false;
      _focus = null;
      _navigation++;
      _locating = false;
      _searching = false;
      _checkedGaps.clear();
      _highlight = null;
      _highlightTimer?.cancel();
      _cachedMsgs = const [];
      _cachedChatId = '';
      _cachedAccountId = '';
      _extraReplies.clear();
      _fetchingReplies.clear();
      _keys.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _cancelNotifications();
      _loadInitialHistory(ref.read(engineProvider));
    }
    // Тот же чат открыли снова, но уже с переходом к сообщению.
    if (widget.focusMessage != old.focusMessage) _focusOn(widget.focusMessage);
  }

  /// Перейти к сообщению: расширить ленту, чтобы оно в неё попало; прокрутит build.
  void _focusOn(String? key) {
    final acc = _account ?? ref.read(sessionProvider).value;
    if (key == null || acc == null) return;
    final navigation = ++_navigation;
    _locating = false;
    _focus = key;
    _jumpedToUnread = true; // к непрочитанным в этот раз не прыгаем
    final chatId = widget.chatId;
    unawaited(() async {
      final db = ref.read(databaseProvider);
      final m = await db.messageByKey(acc.id, key);
      if (!mounted || navigation != _navigation || _focus != key) return;
      if (m == null || m.chatId != chatId) {
        _focus = null;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение не найдено')));
        return;
      }
      final need = await db.newerCount(m) + _pageStep ~/ 2 + 5;
      if (mounted && navigation == _navigation) {
        setState(() {
          if (need > _limit) _limit = need;
        });
      }
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncActiveChat();
    // Вернулись в приложение с открытым чатом — убрать его уведомления и отметить прочитанным.
    if (state == AppLifecycleState.resumed && mounted) {
      _cancelNotifications();
      setState(() {});
    }
  }

  /// Долистали почти до верха — показать больше из базы, а если там кончилось, догрузить с сервера.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    _olderFailed = false;
    final far = _scroll.offset > 600;
    if (far != _farFromBottom) {
      setState(() => _farFromBottom = far);
      _syncActiveChat();
    }
    _maybeLoadOlder(requireNearTop: true);
  }

  void _maybeLoadOlder({bool requireNearTop = true}) {
    if (_loadingOlder || _locating || _focus != null || !_scroll.hasClients) return;
    if (!requireNearTop && _olderFailed) return;
    final p = _scroll.position;
    if (requireNearTop && p.pixels < p.maxScrollExtent - 600) return;
    final msgsRes = ref.read(messagesProvider((widget.chatId, _limit)));
    if (!msgsRes.hasValue) return;
    final msgs = msgsRes.value!;
    if (msgs.isEmpty) return;
    if (msgs.length >= _limit) {
      _recheckOlderAfterExpand = true;
      setState(() => _limit += _pageStep);
      return;
    }
    if (_noOlder) return;
    final oldest = msgs.where((m) => m.chatSeq != null).firstOrNull?.chatSeq;
    if (oldest == null || oldest <= 1) {
      _noOlder = true;
      return;
    }
    if (oldest == _lastOlderBefore) return;
    final engine = ref.read(engineProvider);
    if (engine == null) return;
    final chatId = widget.chatId;
    setState(() => _loadingOlder = true);
    engine
        .loadHistory(chatId, before: oldest, limit: _pageStep)
        .then((n) {
          if (!mounted || widget.chatId != chatId) return;
          _olderFailed = false;
          _lastOlderBefore = oldest;
          if (n == 0) {
            _noOlder = true;
            return;
          }
          _extraReplies.removeWhere((_, row) => row == null);
          setState(() => _limit = math.max(_limit, msgs.length + n + _pageStep));
        })
        .catchError((Object _) {
          if (mounted && widget.chatId == chatId) _olderFailed = true;
        })
        .whenComplete(() {
          if (mounted && widget.chatId == chatId) setState(() => _loadingOlder = false);
        });
  }

  void _ensureRepliesLoaded(List<MessageRow> msgs, Set<String> deletedIds, Map<String, MessageRow> byId) {
    final acc = _account ?? ref.read(sessionProvider).value;
    if (acc == null) return;
    final missing = <String>[];
    for (final m in msgs) {
      final rid = m.replyTo;
      if (rid == null ||
          rid.isEmpty ||
          byId.containsKey(rid) ||
          deletedIds.contains(rid) ||
          _extraReplies.containsKey(rid) ||
          _fetchingReplies.contains(rid)) {
        continue;
      }
      _fetchingReplies.add(rid);
      missing.add(rid);
    }
    if (missing.isEmpty) return;
    final chatId = widget.chatId;
    final db = ref.read(databaseProvider);
    unawaited(() async {
      try {
        final found = await db.messagesByIds(acc.id, chatId, missing);
        if (!mounted || widget.chatId != chatId) return;
        setState(() {
          for (final id in missing) {
            _extraReplies[id] = found[id];
          }
        });
      } finally {
        if (mounted && widget.chatId == chatId) _fetchingReplies.removeAll(missing);
      }
    }());
  }

  @override
  void dispose() {
    _activeChatEngine?.setActiveChat(null);
    _activeChatEngine = null;
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_keepFocus);
    DesktopTray.hiddenNotifier.removeListener(_onTrayHiddenChanged);
    _keyFocus.dispose();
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
    // Окно свёрнуто, не в фокусе или экран перекрыт — пользователь не видит сообщений.
    final isCurrent = _routeReady && (ModalRoute.of(context)?.isCurrent ?? true);
    if (!appInForeground() || !mounted || !isCurrent) return;
    // Человек листает историю далеко наверху — новые внизу он ещё не видел: они ждут
    // со счётчиком на кнопке «вниз» и прочитаются, когда он туда вернётся.
    if (_farFromBottom) return;
    final top = msgs.lastWhere((m) => m.chatSeq != null, orElse: () => msgs.first).chatSeq ?? 0;
    if (top > chat.readUpTo && top > _markedUpTo) {
      _markedUpTo = top;
      unawaited(ref.read(engineProvider)?.markRead(widget.chatId, top));
    }
  }

  void _showProfile(String address) => context.push('/user/${Uri.encodeComponent(address)}');

  void _openPhotoGallery(MessageRow target, Attachment tapped, {String? Function(MessageRow m)? senderNameOf}) {
    if (target.deleted) return;
    final items = sharedItems(SharedKind.media, [target]).where((item) => item.attachment!.isPreviewableImage).toList();
    final targetIndex = items.indexWhere((item) => item.attachment!.id == tapped.id);
    if (targetIndex < 0) return;
    unawaited(
      openGallery(
        context,
        items: items,
        index: targetIndex,
        cache: ref.read(mediaCacheProvider),
        senderNameOf: senderNameOf,
      ),
    );
  }

  /// Имя автора для цитаты: «Вы», имя участника группы или собеседника.
  String _author(MessageRow m, Map<String, String> names, ChatRow? chat, String myId, String domain) {
    if (m.senderId == myId) return 'Вы';
    return names[m.senderId] ??
        (chat?.type == 'direct' && chat?.peerName != null ? chat!.peerName! : displayAddress(m.sender, domain));
  }

  /// Ответы и поиск используют один путь. На старых серверах читаем
  /// историю до совпадения или конца, пока курсор действительно движется.
  Future<void> _jumpTo(List<MessageRow> msgs, String messageId) async {
    final navigation = ++_navigation;
    _focus = null;
    _jumpedToUnread = true;
    _locating = false;
    final idx = msgs.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      await _revealAndHighlight(msgs, idx, navigation);
      return;
    }
    final acc = _account;
    if (acc == null) return;
    final db = ref.read(databaseProvider);
    final engine = ref.read(engineProvider);
    final direct = ref.read(activeSupportsProvider(ServerFeatures.messageSearch));
    final chatId = widget.chatId;
    bool current() => mounted && navigation == _navigation && _account?.id == acc.id;
    try {
      var found = await db.messageById(acc.id, messageId);
      if (!current()) return;
      if (found == null && engine != null) {
        if (direct) {
          await engine.loadHistory(chatId, around: messageId);
          if (!current()) return;
          found = await db.messageById(acc.id, messageId);
        } else {
          var before = await db.oldestChatSeq(acc.id, chatId);
          while (current() && found == null && before != null && before > 1) {
            if (await engine.loadHistory(chatId, before: before, limit: 200) == 0 || !current()) break;
            found = await db.messageById(acc.id, messageId);
            final oldest = await db.oldestChatSeq(acc.id, chatId);
            if (oldest == null || oldest >= before) break;
            before = oldest;
          }
        }
      }
      if (!current()) return;
      if (found != null && found.chatId == chatId) {
        _extraReplies[messageId] = found;
        _focusOn(found.clientMsgId);
        return;
      }
    } catch (e) {
      if (!current()) return;
      if (e is! ApiException || e.status != 404) {
        _jumpError('Не удалось загрузить сообщение');
        return;
      }
    }
    if (current()) _jumpError('Сообщение не найдено');
  }

  void _jumpError(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _revealAndHighlight(List<MessageRow> msgs, int idx, int navigation) async {
    if (!mounted || navigation != _navigation) return;
    final target = msgs[idx].clientMsgId;
    _locating = true;
    final visible = await _reveal(msgs, idx, navigation);
    if (!mounted || navigation != _navigation) return;
    _locating = false;
    if (!visible) {
      _jumpError('Не удалось перейти к сообщению');
      return;
    }
    setState(() => _highlight = target);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _highlight = null);
    });
  }

  /// В перевёрнутом списке расстояние от низа растёт с индексом.
  /// После каждого кадра сверяемся с индексами реально построенных пузырей.
  /// При перелёте сужаем интервал пополам, вместо повторения той же оценки.
  Future<bool> _reveal(List<MessageRow> msgs, int idx, int navigation, {bool unread = false}) async {
    final target = msgs[idx].clientMsgId;
    final fromBottom = msgs.length - 1 - idx;
    final indices = {for (var i = 0; i < msgs.length; i++) msgs[i].clientMsgId: msgs.length - 1 - i};
    double? below;
    double? above;
    var stalled = 0;
    var moved = false;
    while (mounted && navigation == _navigation && _scroll.hasClients) {
      final p = _scroll.position;
      final ctx = (unread ? _unreadKey : _keys[target])?.currentContext;
      if (ctx != null && ctx.mounted) {
        final tall = (ctx.size?.height ?? 0) > p.viewportDimension;
        final alignment = unread || tall ? 1.0 : 0.5;
        await Scrollable.ensureVisible(
          ctx,
          alignment: alignment,
          duration: moved || unread ? Duration.zero : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
        if (!mounted || navigation != _navigation || !ctx.mounted || !_scroll.hasClients) return false;
        // Уточняем после анимации и пересчёта высот медиа.
        await Scrollable.ensureVisible(ctx, alignment: alignment);
        return ctx.mounted;
      }
      var first = msgs.length;
      var last = -1;
      for (final entry in _keys.entries) {
        final index = indices[entry.key];
        if (index == null || entry.value.currentContext == null) continue;
        first = math.min(first, index);
        last = math.max(last, index);
      }
      if (last < 0 || (first <= fromBottom && fromBottom <= last)) return false;
      final older = fromBottom > last;
      if (older) {
        below = p.pixels;
      } else {
        above = p.pixels;
      }
      final average = (p.maxScrollExtent + p.viewportDimension) / msgs.length;
      final distance = (fromBottom - (first + last) / 2) * average;
      final estimate = below != null && above != null ? (below + above) / 2 : p.pixels + distance;
      final next = estimate.clamp(0.0, p.maxScrollExtent);
      stalled = (next - p.pixels).abs() < 0.5 ? stalled + 1 : 0;
      if (stalled > 2) return false;
      moved = true;
      _scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  }

  /// Переход в старую историю может оставить разрыв между двумя страницами
  /// кеша. Загружаем его от более нового края, не скрывая пропуск.
  Future<void> _fillGap(int before) async {
    final chatId = widget.chatId;
    final engine = ref.read(engineProvider);
    if (engine == null || !_checkedGaps.add(before)) return;
    try {
      final n = await engine.loadHistory(chatId, before: before, limit: _pageStep);
      if (!mounted || chatId != widget.chatId) return;
      setState(() {
        _limit += n;
        _extraReplies.removeWhere((_, row) => row == null);
      });
    } catch (_) {
      if (!mounted || chatId != widget.chatId) return;
      setState(() => _checkedGaps.remove(before));
      _jumpError('Не удалось загрузить историю');
    }
  }

  /// Первое непрочитанное (не своё) сообщение на момент входа.
  int _firstUnread(List<MessageRow> msgs, String myId) {
    final after = _unreadAfter ?? -1;
    if (after < 0) return -1;
    return msgs.indexWhere((m) => m.chatSeq != null && m.chatSeq! > after && m.senderId != myId);
  }

  void _openAtUnread(List<MessageRow> msgs, String myId, ChatRow chat) {
    if (_jumpedToUnread || msgs.isEmpty || _unreadAfter == null) return;
    if (_unreadAfter! < 0) {
      _jumpedToUnread = true;
      return;
    }
    // Непрочитанных больше, чем лента берёт из базы, — сначала расширить ленту.
    final need = math.min(chat.unread + 20, 2000);
    if (need > _limit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _limit = need);
      });
      return;
    }
    _jumpedToUnread = true;
    final i = _firstUnread(msgs, myId);
    if (i < 0) return;
    final navigation = _navigation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_reveal(msgs, i, navigation, unread: true));
    });
  }

  /// Esc на ПК: сначала отменяет ответ или правку, потом закрывает чат.
  /// Подсказки @имени и диалоги ловят Esc раньше — до сюда он не доходит.
  /// Фокус клавиатуры ушёл из чата в никуда — например, исчезла нажатая кнопка «вниз».
  /// Возвращаем его, иначе Esc и горячие клавиши перестанут работать.
  void _keepFocus() {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    // Фокус у живого поля или кнопки — всё в порядке; потерян — значит, остался у одной из областей.
    final f = FocusManager.instance.primaryFocus;
    if (f != null && f is! FocusScopeNode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) _keyFocus.requestFocus();
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return KeyEventResult.ignored;
    if (_searching) {
      _closeSearch();
    } else if (_selecting) {
      setState(() => _selected.clear());
    } else if (_replyTo != null || _editing != null) {
      setState(() {
        _replyTo = null;
        _editing = null;
      });
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
    return KeyEventResult.handled;
  }

  /// Тексты уходят строго по очереди: пока грузится картинка превью одного сообщения,
  /// следующее его не обгонит.
  Future<void> _sendQueue = Future.value();

  void _sendText(SyncEngine? engine, String text, LinkPreviewDraft? draft, String? replyTo) {
    if (engine == null) return;
    // Без связи картинку не грузим: превью уйдёт без неё через очередь отправки.
    final st = ref.read(connStateProvider).value;
    final online = st == null || st == ConnState.live || st == ConnState.syncing;
    final api = online ? ref.read(apiProvider) : null;
    _sendQueue = _sendQueue.then((_) async {
      try {
        final preview = draft == null ? null : await uploadPreview(draft, api);
        await engine.sendText(widget.chatId, text, replyTo: replyTo, preview: preview);
      } catch (e) {
        debugPrint('send: $e');
      }
    });
  }

  /// Действие с сообщением на сервере; ошибку показываем внизу.
  Future<void> _run(Future<void> Function() f, {VoidCallback? onError}) async {
    try {
      await f();
    } on ApiException catch (e) {
      onError?.call();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      onError?.call();
      debugPrint('message action: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
      }
    }
  }

  void _react(MessageRow m, String emoji, bool on) {
    final engine = ref.read(engineProvider);
    if (engine == null || m.id == null) return;
    final account = ref.read(sessionProvider).value?.id;
    _run(() async {
      await engine.react(m.id!, emoji, on: on);
      if (on && mounted && account != null && ref.read(sessionProvider).value?.id == account) {
        try {
          await ref.read(preferencesProvider(account).notifier).update((p) => p.withReaction(emoji));
        } catch (e) {
          debugPrint('recent reaction: $e');
        }
      }
    });
  }

  Future<void> _actions(MessageRow m, ChatRow? chat) async {
    if (m.deleted) return;
    final myId = ref.read(sessionProvider).value?.userId;
    final mine = m.senderId == myId;
    final sent = m.id != null;
    final content = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
    final atts = Attachment.listFromJson(jsonDecode(m.attachments));
    final photos = atts.where((a) => a.isImage).toList();
    // Править можно текст и подпись к фото/файлу.
    final editable = content.type == 'text' || content.type == 'media';
    final unsent = m.status != MsgStatus.sent;
    final admin = chat?.role == 'owner' || chat?.role == 'admin';
    final canPost = chat == null || chat.type != 'channel' || admin;
    // Администратор сервера удаляет у всех что угодно в группах и каналах (модерация).
    final moderator =
        (chat?.type == 'group' || chat?.type == 'channel') &&
        (ref.read(meProvider).value?.isAdmin ?? false) &&
        ref.read(activeSupportsProvider(ServerFeatures.chatDelete));
    final api = ref.read(apiProvider);
    final canReadReceipts =
        sent &&
        mine &&
        api != null &&
        (chat?.type == 'direct' || chat?.type == 'group') &&
        ref.read(activeSupportsProvider(ServerFeatures.messageReads));
    final canReport =
        sent &&
        !mine &&
        api != null &&
        chat?.type != 'saved' &&
        ref.read(activeSupportsProvider(ServerFeatures.reports));
    MessageReads? loadedReads;
    final mineReactions = parseReactedBy(jsonDecode(m.reactedBy)).entries
        .where((e) => e.value.contains(myId))
        .map((e) => e.key)
        .toSet();
    var expandedReactions = false;
    var expandedSave = false;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (sent)
                    ReactionPickerBar(
                      selected: mineReactions,
                      recent: ref.read(preferencesProvider(ref.read(sessionProvider).value?.id ?? "")).recent,
                      expanded: expandedReactions,
                      onToggleExpand: () => setSheetState(() => expandedReactions = !expandedReactions),
                      onPick: (e) => Navigator.pop(context, 'react:$e'),
                    ),
                  if (canReadReceipts)
                    ReadReceiptsMenuTile(
                      api: api,
                      messageId: m.id!,
                      direct: chat?.type == 'direct',
                      voice: content.type == 'voice',
                      videoNote: content.type == 'video_note',
                      onLoaded: (r) => loadedReads = r,
                      onTap: () => Navigator.pop(context, 'info'),
                    ),
                  if (sent && canPost)
                    ListTile(
                      leading: const Icon(Icons.reply_rounded),
                      title: const Text('Ответить'),
                      onTap: () => Navigator.pop(context, 'reply'),
                    ),
                  if (sent)
                    ListTile(
                      leading: const Icon(Icons.shortcut_rounded),
                      title: const Text('Переслать'),
                      onTap: () => Navigator.pop(context, 'forward'),
                    ),
                  ListTile(
                    leading: const Icon(Icons.check_circle_outline_rounded),
                    title: const Text('Выбрать'),
                    onTap: () => Navigator.pop(context, 'select'),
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
                  if (atts.isNotEmpty)
                    AttachmentSaveMenuSection(
                      attachments: atts,
                      mediaMeta: content.mediaMeta,
                      cache: ref.read(mediaCacheProvider),
                      expanded: expandedSave,
                      onToggleExpanded: () => setSheetState(() => expandedSave = !expandedSave),
                      onSaveOne: (i) => Navigator.pop(context, 'save:$i'),
                      onSaveAll: () => Navigator.pop(context, 'save:all'),
                    ),
                  for (var i = 0; i < photos.length; i++)
                    ListTile(
                      leading: const Icon(Icons.copy_rounded),
                      title: Text(photos.length == 1 ? 'Копировать фото' : 'Копировать фото ${i + 1}'),
                      onTap: () => Navigator.pop(context, 'photo:$i'),
                    ),
                  if (content.text.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.copy_rounded),
                      title: const Text('Копировать текст'),
                      onTap: () => Navigator.pop(context, 'copy'),
                    ),
                  if (canReport)
                    ListTile(
                      leading: Icon(Icons.flag_outlined, color: Theme.of(context).colorScheme.error),
                      title: Text('Пожаловаться', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      onTap: () => Navigator.pop(context, 'report'),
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
    if (action.startsWith('photo:')) {
      await copyPhoto(context, photos[int.parse(action.substring(6))], ref.read(mediaCacheProvider));
      return;
    }
    if (action == 'save:all') {
      await saveAllAttachments(context, atts, ref.read(mediaCacheProvider));
      return;
    }
    if (action.startsWith('save:')) {
      final i = int.parse(action.substring(5));
      await saveAttachment(context, atts[i], ref.read(mediaCacheProvider));
      return;
    }
    switch (action) {
      case 'info':
        if (api != null) {
          await showMessageInfoSheet(
            context,
            api: api,
            messageId: m.id!,
            direct: chat?.type == 'direct',
            voice: content.type == 'voice',
            videoNote: content.type == 'video_note',
            initial: loadedReads,
          );
        }
      case 'report':
        if (api != null) {
          final senderTitle =
              ref.read(memberNamesProvider(widget.chatId))[m.senderId] ??
              (chat?.type == 'channel' ? chatTitle(chat!) : m.sender);
          await showReportSheet(
            context,
            api: api,
            targetType: 'message',
            targetId: m.id!,
            targetTitle: senderTitle,
            targetSubtitle: chat != null ? chatTitle(chat) : '',
            avatarMedia: chat?.type == 'channel' ? chat?.avatarMedia : null,
            previewText: content.text.isNotEmpty ? content.text : SyncEngine.previewOf(content, atts),
          );
        }
      case 'reply':
        setState(() {
          _editing = null;
          _replyTo = m;
        });
      case 'forward':
        await _forward([m]);
      case 'select':
        setState(() => _selected.add(m.clientMsgId));
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = m;
          _editText = null;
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
        final members = ref.read(membersProvider(widget.chatId)).value ?? const <String, Member>{};
        final canDeleteOthers = admin || moderator || (chat?.hasPrivilege(ChatPrivileges.deleteMessages) ?? false);
        final canForAll = mine || admin || moderator || (canDeleteOthers && !(members[m.senderId]?.isAdmin ?? false));
        final forAll = await _confirmDelete(
          canForAll: canForAll,
          direct: chat?.type == 'direct',
          channel: chat?.type == 'channel',
          saved: chat?.type == 'saved',
        );
        if (forAll == null || engine == null) return;
        await _run(() => engine.deleteMessage(m.id!, forAll: forAll));
    }
  }

  Future<void> _forward(List<MessageRow> sources) async {
    final ordered = [...sources]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final acc = ref.read(sessionProvider).value;
    final api = ref.read(apiProvider);
    final engine = ref.read(engineProvider);
    if (ordered.isEmpty || acc == null || api == null || engine == null) return;
    final db = ref.read(databaseProvider);
    final cache = ref.read(mediaCacheProvider);
    final supportsForward = await api.supports(ServerFeatures.messageForward);
    final supportsAnon = supportsForward && await api.supports(ServerFeatures.messageForwardAnonymous);
    if (!mounted) return;
    final choice = await showForwardPickerSheet(
      context,
      accountId: acc.id,
      db: db,
      messages: ordered,
      cache: cache,
      supportsForward: supportsForward,
      supportsAnonymous: supportsAnon,
      myUserId: acc.userId,
    );
    if (choice == null || choice.targets.isEmpty || !mounted) return;
    String? singleOtherId;
    var ok = false;
    await _run(() async {
      for (final target in choice.targets) {
        final targetId = await resolveTargetChatId(target, api, engine: engine, myUsername: acc.username);
        if (choice.targets.length == 1 && targetId != widget.chatId) {
          singleOtherId = targetId;
        }
        await engine.forwardMessages(
          toChatId: targetId,
          sources: ordered,
          hideSender: choice.hideSender,
          anonymousForward: choice.anonymousForward,
          hideCaption: choice.hideCaption,
          comment: choice.comment.isEmpty ? null : choice.comment,
          mediaCache: cache,
        );
      }
      ok = true;
    });
    if (!mounted || !ok) return;
    setState(() => _selected.clear());
    final dest = singleOtherId;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          choice.targets.length == 1 ? 'Сообщение переслано' : 'Переслано в чаты: ${choice.targets.length}',
        ),
        action: dest != null
            ? SnackBarAction(
                label: 'Открыть',
                onPressed: () {
                  if (mounted) context.go('/chat/$dest');
                },
              )
            : null,
      ),
    );
  }

  void _onForwardTap(ForwardInfo info) {
    final acc = ref.read(sessionProvider).value;
    if (info.chatId.isNotEmpty && acc != null) {
      unawaited(() async {
        final c = await ref.read(databaseProvider).chatById(acc.id, info.chatId);
        if (!mounted) return;
        if (c != null) {
          if (c.id != widget.chatId) context.go('/chat/${c.id}');
          return;
        }
        if (info.chatPublicName.isNotEmpty) {
          await openBurrowLink(Uri.parse('burrow://${acc.domain}/c/${info.chatPublicName}'));
          return;
        }
        if (info.senderAddress.isNotEmpty) _showProfile(info.senderAddress);
      }());
      return;
    }
    if (info.chatPublicName.isNotEmpty && acc != null) {
      unawaited(openBurrowLink(Uri.parse('burrow://${acc.domain}/c/${info.chatPublicName}')));
      return;
    }
    if (info.senderAddress.isNotEmpty) _showProfile(info.senderAddress);
  }

  Future<void> _copySelected(List<MessageRow> items) async {
    final ordered = [...items]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final texts = <String>[
      for (final m in ordered)
        if ((Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>)).text.trim().isNotEmpty)
          (Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>)).text.trim(),
    ];
    if (texts.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: texts.join('\n\n')));
    if (!mounted) return;
    setState(() => _selected.clear());
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Скопировано')));
  }

  Future<void> _deleteSelected(List<MessageRow> items, ChatRow? chat, String myId, bool moderator) async {
    final engine = ref.read(engineProvider);
    if (engine == null || items.isEmpty) return;
    final admin = chat?.role == 'owner' || chat?.role == 'admin';
    final members = ref.read(membersProvider(widget.chatId)).value ?? const <String, Member>{};
    final canDeleteOthers = admin || moderator || (chat?.hasPrivilege(ChatPrivileges.deleteMessages) ?? false);
    final canForAll =
        admin ||
        moderator ||
        items.every((m) => m.senderId == myId || (canDeleteOthers && !(members[m.senderId]?.isAdmin ?? false)));
    final forAll = await _confirmDelete(
      canForAll: canForAll,
      direct: chat?.type == 'direct',
      channel: chat?.type == 'channel',
      saved: chat?.type == 'saved',
      count: items.length,
    );
    if (forAll == null || !mounted) return;
    await _run(() async {
      for (final m in items) {
        if (m.id != null) await engine.deleteMessage(m.id!, forAll: forAll);
      }
    });
    if (mounted) setState(() => _selected.clear());
  }

  /// null — передумали; true — у всех; false — только у себя.
  Future<bool?> _confirmDelete({
    required bool canForAll,
    required bool direct,
    bool channel = false,
    bool saved = false,
    int count = 1,
  }) => showDialog<bool>(
    context: context,
    builder: (context) {
      if (saved) {
        return AlertDialog(
          title: Text(count > 1 ? 'Удалить сообщения ($count)?' : 'Удалить сообщение?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: const Text('Удалить'),
            ),
          ],
        );
      }
      final title = channel
          ? (count > 1 ? 'Удалить посты ($count)?' : 'Удалить пост?')
          : (count > 1 ? 'Удалить сообщения ($count)?' : 'Удалить сообщение?');
      final content = canForAll
          ? (direct
                ? 'Можно удалить у себя или у обоих.'
                : (channel
                      ? 'Можно удалить у себя или у всех подписчиков.'
                      : 'Можно удалить у себя или у всех участников.'))
          : (channel ? 'Пост пропадёт только у вас.' : 'Сообщение пропадёт только у вас.');
      return AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('У себя')),
          if (canForAll)
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(direct ? 'У обоих' : 'У всех')),
        ],
      );
    },
  );

  /// Отправил — лента едет вниз, даже если листал историю.
  void _closeSearch() {
    _navigation++;
    _focus = null;
    _locating = false;
    setState(() => _searching = false);
  }

  void _toBottom() {
    _navigation++;
    _focus = null;
    _locating = false;
    if (_scroll.hasClients && _scroll.offset > 0) {
      final chatId = widget.chatId;
      unawaited(
        _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic).whenComplete(() {
          if (!mounted || widget.chatId != chatId || !_scroll.hasClients) return;
          if (_scroll.offset <= 2.0 && _limit > _collapseThreshold && !_selecting && !_loadingOlder && _focus == null) {
            setState(() {
              _limit = _initialLimit;
              _recheckOlderAfterExpand = false;
            });
          }
        }),
      );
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

  Future<void> _menu(ChatRow chat) async {
    final domain = ref.read(sessionProvider).value?.domain ?? '';
    final canReport =
        ref.read(activeSupportsProvider(ServerFeatures.reports)) &&
        chat.type != 'saved' &&
        (chat.type == 'direct' ? chat.peerId != null : chat.role != 'owner');
    final action = await showChatMenu(
      context,
      chat: chat,
      title: chatTitle(chat),
      subtitle: chat.type == 'direct'
          ? displayAddress(chat.peerAddress ?? '', domain)
          : membersLabel(chat.memberCount, channel: chat.type == 'channel'),
      address: chat.type == 'direct' ? chat.peerAddress : null,
      canReport: canReport,
    );
    final api = ref.read(apiProvider);
    if (action == null || api == null || !mounted) return;
    switch (action) {
      case ChangeWallpaper():
        await editWallpaper(context, ref, chat: widget.chatId);
      case OpenInfo():
        _openInfo(chat);
      case Mute(:final until):
        await _run(() => api.chatPrefs(widget.chatId, mutedUntil: until));
      case TogglePin():
        await _run(() => api.chatPrefs(widget.chatId, pinned: !chat.pinned));
      case ReportChat():
        if (chat.type == 'direct' && chat.peerId != null) {
          await showReportSheet(
            context,
            api: api,
            targetType: 'user',
            targetId: chat.peerId!,
            targetTitle: chatTitle(chat),
            targetSubtitle: displayAddress(chat.peerAddress ?? '', domain),
            avatarMedia: chat.peerAvatar,
          );
        } else if (chat.type == 'group' || chat.type == 'channel') {
          await showReportSheet(
            context,
            api: api,
            targetType: 'chat',
            targetId: chat.id,
            targetTitle: chatTitle(chat),
            targetSubtitle: membersLabel(chat.memberCount, channel: chat.type == 'channel'),
            avatarMedia: chat.avatarMedia,
          );
        }
      case Leave():
        final channel = chat.type == 'channel';
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(channel ? 'Покинуть канал?' : 'Выйти из группы?'),
            content: Text(
              chat.role == 'owner'
                  ? 'Вы создатель. После выхода управление перейдёт администратору, а если их нет — самому давнему участнику.'
                  : 'Переписка пропадёт с ваших устройств. Вернуться можно, только если вас снова добавят.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                child: const Text('Выйти'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        var left = false;
        await _run(() async {
          await api.removeMember(widget.chatId);
          left = true;
        });
        if (left && mounted) context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).value;
    if (session != null) {
      _account = session;
    } else {
      _cachedMsgs = const [];
      _cachedChatId = '';
      _cachedAccountId = '';
    }
    final db = ref.read(databaseProvider);
    final chatRes = ref.watch(chatProvider(widget.chatId));
    final chat = chatRes.value;
    final msgsRes = ref.watch(messagesProvider((widget.chatId, _limit)));
    if (msgsRes.hasValue && session != null) {
      _cachedMsgs = msgsRes.value!;
      _cachedChatId = widget.chatId;
      _cachedAccountId = session.id;
    }
    final canUseCache = session != null && _cachedAccountId == session.id && _cachedChatId == widget.chatId;
    final msgs = msgsRes.value ?? (canUseCache ? _cachedMsgs : const <MessageRow>[]);
    // Пусто, потому что ещё не прочитали базу или ждём историю с сервера — показываем заготовку.
    final timeline = chat?.type == 'group' ? ref.watch(groupActivityProvider(widget.chatId)).value : null;
    final events = timeline == null || timeline.isEmpty
        ? const <int, List<GroupEvent>>{}
        : GroupEvent.positions(timeline, [
            for (final m in msgs) m.createdAt,
          ], hasOlder: !_noOlder && msgs.length >= _limit);
    final warming = events.isEmpty && msgs.isEmpty && (!msgsRes.hasValue || !_historyDone);
    final engine = ref.watch(engineProvider);
    final conn = connLabel(ref.watch(connStateProvider).value);
    final t = Theme.of(context);

    if (chat != null) {
      // Запоминаем до отметки «прочитано», иначе плашке не над чем стоять.
      _unreadAfter ??= chat.unread > 0 ? chat.readUpTo : -1;
      if (msgsRes.hasValue) _openAtUnread(msgs, session?.userId ?? '', chat);
    }
    if (msgsRes.hasValue && _recheckOlderAfterExpand) {
      final got = msgsRes.value!.length;
      if (got < _limit) {
        _recheckOlderAfterExpand = false;
        if (!_olderFailed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _maybeLoadOlder(requireNearTop: false);
          });
        }
      } else if (_limit > _initialLimit) {
        _recheckOlderAfterExpand = false;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncActiveChat(engine);
      if (chat != null && msgs.isNotEmpty) _markRead(msgs, chat);
      if (_historyDone &&
          !_loadingOlder &&
          !_noOlder &&
          !_olderFailed &&
          msgsRes.hasValue &&
          msgs.isNotEmpty &&
          _scroll.hasClients) {
        if (_scroll.position.maxScrollExtent <= 120 && msgs.length < _limit) {
          _maybeLoadOlder(requireNearTop: false);
        }
      }
    });
    if (_focus != null) {
      final idx = msgs.indexWhere((m) => m.clientMsgId == _focus);
      if (idx >= 0) {
        _focus = null;
        final navigation = _navigation;
        WidgetsBinding.instance.addPostFrameCallback((_) => _revealAndHighlight(msgs, idx, navigation));
      }
    }

    // Чата нет в базе, а история не грузится — нас исключили или чат удалён.
    if (chat != null) {
      _hadChat = true;
      _lastChatType = chat.type;
    }
    // Пропал, пока экран открыт (исключили, вышли с другого устройства) — тоже «недоступен».
    final gone = chat == null && !chatRes.isLoading && (_historyFailed == true || _hadChat);
    final title = chat == null ? '' : chatTitle(chat);
    final group = chat?.type == 'group' || chat?.type == 'channel';
    final members = group
        ? ref.watch(membersProvider(widget.chatId)).value ?? const <String, Member>{}
        : const <String, Member>{};
    final people = ref.watch(personalProvider);
    final blocked = chat?.type == 'direct' && people[chat?.peerId]?.blocked == true;
    final names = {
      for (final e in members.entries)
        e.key: people[e.key]?.nickname.isNotEmpty == true ? people[e.key]!.nickname : e.value.user.title,
    };
    final peerLive = chat?.type == 'direct' && chat?.peerId != null
        ? ref.watch(presenceProvider(chat!.peerId!)).value
        : null;
    final String? typingLabel;
    if (_typing.isEmpty) {
      typingLabel = null;
    } else if (!group) {
      typingLabel = _doing(_typingKind[_typing.keys.first]);
    } else {
      final who = [for (final id in _typing.keys) names[id] ?? 'Кто-то'];
      typingLabel = who.length == 1
          ? '${who.first} ${_doing(_typingKind[_typing.keys.first])}'
          : who.length == 2
          ? '${who.first} и ${who.last} печатают…'
          : '${who.length} ${who.length % 10 >= 2 && who.length % 10 <= 4 && (who.length % 100 < 12 || who.length % 100 > 14) ? 'человека' : 'человек'} печатают…';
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
    final mediaCache = ref.watch(mediaCacheProvider);
    final searchApi = ref.watch(activeSupportsProvider(ServerFeatures.messageSearch)) ? ref.watch(apiProvider) : null;
    final supportsVoiceListened = ref.watch(activeSupportsProvider(ServerFeatures.voiceListened));
    final supportsVideoNotes = ref.watch(activeSupportsProvider(ServerFeatures.videoNotes));
    final peerOnline = conn == null && (peerLive?.online ?? false);
    final muted = isChatMuted(chat?.mutedUntil ?? 0, DateTime.now().millisecondsSinceEpoch);
    final canPost =
        !blocked && !gone && chat != null && (chat.type != 'channel' || chat.role == 'owner' || chat.role == 'admin');
    final byId = {for (final m in msgs) ?m.id: m};
    final deletedIds = ref.watch(deletedMessageIdsProvider(widget.chatId)).value ?? const <String>{};
    _ensureRepliesLoaded(msgs, deletedIds, byId);
    final liveKeys = <String, int>{};
    for (var idx = 0; idx < msgs.length; idx++) {
      liveKeys['item:${msgs[idx].clientMsgId}'] = msgs.length - 1 - idx;
    }
    if (_keys.length > msgs.length + 64) {
      _keys.removeWhere((k, _) => !liveKeys.containsKey('item:$k'));
    }
    final myId = session?.userId ?? '';
    final domain = session?.domain ?? '';
    final replyTo = _replyTo;
    // Фиксируем получателя до остановки микрофона/камеры. К моменту получения
    // файла экран уже может быть закрыт или показывать другой чат.
    final recordingChat = widget.chatId;
    Future<String?> queueRecording(Future<String> Function(SyncEngine) enqueue) async {
      if (engine == null) return 'аккаунт недоступен';
      try {
        await enqueue(engine);
      } catch (_) {
        return 'не удалось сохранить запись';
      }
      if (mounted && widget.chatId == recordingChat) {
        if (_replyTo?.id == replyTo?.id) setState(() => _replyTo = null);
        _toBottom();
      }
      return null;
    }

    final firstUnread = _firstUnread(msgs, myId);
    final selectedMsgs = _selecting
        ? [
            for (final m in msgs)
              if (_selected.contains(m.clientMsgId) && !m.deleted) m,
          ]
        : const <MessageRow>[];
    final canCopySelected = selectedMsgs.any((m) {
      final c = Content.fromJson(jsonDecode(m.content) as Map<String, dynamic>);
      return c.text.trim().isNotEmpty;
    });
    final canForwardSelected = selectedMsgs.any((m) => m.id != null);
    final moderator =
        (chat?.type == 'group' || chat?.type == 'channel') &&
        (me?.isAdmin ?? false) &&
        ref.watch(activeSupportsProvider(ServerFeatures.chatDelete));
    final canDeleteSelected =
        selectedMsgs.isNotEmpty &&
        selectedMsgs.every((m) => m.id != null) &&
        (chat?.role == 'owner' ||
            chat?.role == 'admin' ||
            moderator ||
            (chat?.hasPrivilege(ChatPrivileges.deleteMessages) ?? false) ||
            selectedMsgs.every((m) => m.senderId == myId));

    // Системная «назад» на телефоне сначала снимает выделение или отменяет ответ/правку.
    return PopScope(
      canPop: !_searching && !_selecting && _replyTo == null && _editing == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_searching) {
            _closeSearch();
            return;
          }
          setState(() {
            if (_selecting) {
              _selected.clear();
            } else {
              _replyTo = null;
              _editing = null;
            }
          });
        }
      },
      child: Focus(
        focusNode: _keyFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          appBar: _searching && searchApi != null
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(108),
                  child: MessageSearch(
                    key: ValueKey(widget.chatId),
                    search: (query, before) => searchApi.searchMessages(widget.chatId, query, before: before),
                    onSelect: (id) => _jumpTo(msgs, id),
                    onClose: _closeSearch,
                  ),
                )
              : _selecting
              ? AppBar(
                  leading: IconButton(
                    tooltip: 'Отменить выбор',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _selected.clear()),
                  ),
                  title: Text('Выбрано: ${_selected.length}'),
                  actions: [
                    if (canCopySelected)
                      IconButton(
                        tooltip: 'Копировать',
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () => _copySelected(selectedMsgs),
                      ),
                    IconButton(
                      tooltip: 'Переслать',
                      icon: const Icon(Icons.shortcut_rounded),
                      onPressed: canForwardSelected
                          ? () => _forward(selectedMsgs.where((m) => m.id != null).toList())
                          : null,
                    ),
                    if (canDeleteSelected)
                      IconButton(
                        tooltip: 'Удалить',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => _deleteSelected(selectedMsgs, chat, myId, moderator),
                      ),
                  ],
                )
              : AppBar(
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
                    if (searchApi != null && chat != null)
                      IconButton(
                        tooltip: 'Поиск по сообщениям',
                        icon: const Icon(Icons.search_rounded),
                        onPressed: () => setState(() => _searching = true),
                      ),
                    if (chat?.type == 'group' &&
                        session != null &&
                        ref.watch(activeSupportsProvider(ServerFeatures.voiceRooms)))
                      IconButton(
                        tooltip: 'Голосовая комната',
                        icon: const Icon(Icons.headset_rounded),
                        onPressed: () => openVoiceRoom(context, session, widget.chatId, title),
                      ),
                    if (chat != null && chat.type != 'saved')
                      IconButton(
                        tooltip: switch (chat.type) {
                          'channel' => 'Меню канала',
                          'group' => 'Меню группы',
                          _ => 'Меню чата',
                        },
                        icon: const Icon(Icons.more_vert_rounded),
                        onPressed: () => _menu(chat),
                      ),
                  ],
                ),
          body: Column(
            children: [
              if (!gone && chat?.type == 'group' && session != null)
                VoiceDock(widget.chatId, onOpen: () => openVoiceRoom(context, session, widget.chatId, title)),
              if (gone)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        (chat?.type ?? _lastChatType) == 'channel'
                            ? 'Канал недоступен: его удалили или вас исключили.'
                            : 'Чат недоступен: его удалили или вас исключили.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ChatWallpaper(chat: widget.chatId, scroll: _scroll),
                      ),
                      // Заготовка переписки, пока чат открывается; растворяется, когда пришли сообщения.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 280),
                            child: warming
                                ? ChatSkeleton(channel: (chat?.type ?? _lastChatType) == 'channel')
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      if (!warming && msgs.isEmpty && events.isEmpty && chat != null)
                        Positioned.fill(
                          child: _EmptyChat(type: chat.type, canPost: canPost),
                        ),
                      MiddleScroll(
                        controller: _scroll,
                        child: ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                          itemCount: msgs.isEmpty && events.isNotEmpty
                              ? events[0]!.length
                              : msgs.length + (_loadingOlder ? 1 : 0),
                          findChildIndexCallback: (key) {
                            if (key is ValueKey<String>) {
                              if (key.value == 'loading_older') return _loadingOlder ? msgs.length : null;
                              return liveKeys[key.value];
                            }
                            return null;
                          },
                          itemBuilder: (_, i) {
                            if (msgs.isEmpty && events.isNotEmpty) {
                              return EventPill(events[0]![events[0]!.length - 1 - i]);
                            }
                            if (i == msgs.length) {
                              return const KeyedSubtree(
                                key: ValueKey<String>('loading_older'),
                                child: Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Center(
                                    child: SizedBox.square(
                                      dimension: 22,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    ),
                                  ),
                                ),
                              );
                            }
                            final m = msgs[msgs.length - 1 - i];
                            final older = i + 1 < msgs.length ? msgs[msgs.length - 2 - i] : null;
                            final newer = i > 0 ? msgs[msgs.length - i] : null;
                            final mine = m.senderId == session?.userId;
                            final original = m.replyTo == null ? null : (byId[m.replyTo] ?? _extraReplies[m.replyTo]);
                            final replyDeleted = original?.deleted == true || deletedIds.contains(m.replyTo);
                            final newDay = older == null || !_sameDay(older.createdAt, m.createdAt);
                            final unreadHere = msgs.length - 1 - i == firstUnread;
                            final nextNewDay = newer == null || !_sameDay(m.createdAt, newer.createdAt);
                            final nextUnread = newer != null && msgs.length - i == firstUnread;
                            final sameAsOlder =
                                older != null &&
                                sameSenderGroup(
                                  older,
                                  m,
                                  separated: newDay || unreadHere || events.containsKey(msgs.length - 1 - i),
                                );
                            final sameAsNewer =
                                newer != null &&
                                sameSenderGroup(
                                  m,
                                  newer,
                                  separated: nextNewDay || nextUnread || events.containsKey(msgs.length - i),
                                );
                            final isGroupIncoming = chat?.type == 'group' && !mine;
                            final senderMember = members[m.senderId];
                            final senderAddr = senderMember?.user.address ?? m.sender;
                            final senderTitle = names[m.senderId] ?? displayAddress(m.sender, domain);
                            final senderAvatarTitle =
                                names[m.senderId] ?? displayAddress(m.sender, domain).replaceFirst('@', '');
                            ForwardInfo? forward;
                            if (m.forwardMetaJson != null) {
                              try {
                                forward = ForwardInfo.fromJson(jsonDecode(m.forwardMetaJson!) as Map<String, dynamic>);
                              } catch (_) {}
                            }
                            final bubble = _SwipeToReply(
                              key: _keys.putIfAbsent(m.clientMsgId, GlobalKey.new),
                              enabled: !_selecting && canPost && m.id != null && !m.deleted,
                              onReply: () => setState(() => _replyTo = m),
                              child: MessageBubble(
                                message: m,
                                voiceAccount: session?.id,
                                voiceTitle: mine
                                    ? 'Вы'
                                    : names[m.senderId] ??
                                          (chat?.type == 'direct'
                                              ? chatTitle(chat!)
                                              : displayAddress(m.sender, domain)),
                                voiceChat: chat == null ? '' : chatTitle(chat),
                                showOutgoingVoiceDot:
                                    chat?.type != 'saved' && chat?.type != 'channel' && supportsVoiceListened,
                                cache: mediaCache,
                                mine: mine,
                                highlighted: _highlight == m.clientMsgId,
                                readByPeer: m.chatSeq != null && m.chatSeq! <= (chat?.peerReadUpTo ?? 0),
                                // В канале реакции анонимны, как в Telegram: числа без лиц.
                                faces: chat?.type != 'channel',
                                // В группе имя автора — только у первого сообщения пачки; в канале — имя не нужно.
                                senderName: isGroupIncoming && !m.deleted && !sameAsOlder ? senderTitle : null,
                                senderTag: isGroupIncoming && !m.deleted && !sameAsOlder
                                    ? members[m.senderId]?.tag
                                    : null,
                                senderTagColor: isGroupIncoming && !m.deleted && !sameAsOlder
                                    ? (members[m.senderId]?.tagColor ?? '')
                                    : '',
                                showAvatarSlot: isGroupIncoming,
                                showAvatar: isGroupIncoming && !m.deleted && !sameAsNewer,
                                senderAvatarTitle: senderAvatarTitle,
                                senderAvatarMedia: senderMember?.user.avatarMedia,
                                onSenderTap: isGroupIncoming && !m.deleted ? () => _showProfile(senderAddr) : null,
                                hasTail: !sameAsNewer,
                                forward: forward,
                                onForwardTap:
                                    forward != null &&
                                        (forward.chatId.isNotEmpty ||
                                            forward.chatPublicName.isNotEmpty ||
                                            forward.senderAddress.isNotEmpty)
                                    ? () => _onForwardTap(forward!)
                                    : null,
                                selecting: _selecting,
                                selected: _selected.contains(m.clientMsgId),
                                onSelectToggle: m.deleted
                                    ? null
                                    : () => setState(() {
                                        if (_selected.contains(m.clientMsgId)) {
                                          _selected.remove(m.clientMsgId);
                                        } else {
                                          _selected.add(m.clientMsgId);
                                        }
                                      }),
                                reply: m.replyTo == null
                                    ? null
                                    : ReplyPreview(
                                        author: replyDeleted || original == null
                                            ? 'Сообщение'
                                            : _author(original, names, chat, myId, domain),
                                        text: replyDeleted ? 'Сообщение удалено' : ReplyPreview.snippet(original),
                                      ),
                                onReplyTap: replyDeleted ? null : () => _jumpTo(msgs, m.replyTo!),
                                onActions: m.deleted ? null : () => _actions(m, chat),
                                onOpenImage: (a) => _openPhotoGallery(
                                  m,
                                  a,
                                  senderNameOf: (msg) => _author(msg, names, chat, myId, domain),
                                ),
                                myUserId: myId,
                                people: {
                                  for (final e in members.entries) e.key: (names[e.key]!, e.value.user.avatarMedia),
                                  if (me != null) me.id: (me.title, me.avatarMedia),
                                  if (chat?.type == 'direct' && chat?.peerId != null)
                                    chat!.peerId!: (chat.peerName ?? '', chat.peerAvatar),
                                },
                                onReact: (e, on) => _react(m, e, on),
                                onReactors: (emoji, ids, count) async {
                                  final address = await showModalBottomSheet<String>(
                                    context: context,
                                    showDragHandle: true,
                                    builder: (ctx) => SafeArea(
                                      child: ListView.builder(
                                        shrinkWrap: true,
                                        itemCount: ids.length + 1,
                                        itemBuilder: (_, i) {
                                          if (i == 0) {
                                            return ListTile(
                                              title: Text('$emoji  $count'),
                                              subtitle: count > ids.length
                                                  ? Text('Показаны первые ${ids.length}')
                                                  : null,
                                            );
                                          }
                                          final id = ids[i - 1];
                                          final u = id == myId ? me : members[id]?.user;
                                          final addr = u?.address ?? (id == chat?.peerId ? chat?.peerAddress : null);
                                          final name =
                                              names[id] ?? u?.title ?? (id == chat?.peerId ? title : 'Участник');
                                          return ListTile(
                                            leading: Avatar(
                                              title: name,
                                              mediaId: u?.avatarMedia ?? (id == chat?.peerId ? chat?.peerAvatar : null),
                                              seed: id,
                                              size: 40,
                                            ),
                                            title: Text(name),
                                            subtitle: addr == null ? null : Text(displayAddress(addr, domain)),
                                            onTap: addr == null ? null : () => Navigator.pop(ctx, addr),
                                          );
                                        },
                                      ),
                                    ),
                                  );
                                  if (mounted && address != null) _showProfile(address);
                                },
                                onMention: _showProfile,
                                onRetry: () => engine?.retry(m.clientMsgId),
                              ),
                            );
                            final before = events[msgs.length - 1 - i];
                            final after = i == 0 ? events[msgs.length] : null;
                            final seq = m.chatSeq;
                            final gap =
                                seq != null &&
                                older?.chatSeq != null &&
                                seq - older!.chatSeq! > 1 &&
                                !_checkedGaps.contains(seq);
                            final itemWidget = !gap && !newDay && !unreadHere && before == null && after == null
                                ? bubble
                                : Column(
                                    children: [
                                      if (gap)
                                        TextButton(
                                          onPressed: () => _fillGap(seq),
                                          child: const Text('Загрузить пропущенные сообщения'),
                                        ),
                                      if (before != null)
                                        for (final e in before) EventPill(e),
                                      if (newDay) _DayPill(m.createdAt),
                                      if (unreadHere) _UnreadDivider(key: _unreadKey),
                                      bubble,
                                      if (after != null)
                                        for (final e in after) EventPill(e),
                                    ],
                                  );
                            return KeyedSubtree(key: ValueKey<String>('item:${m.clientMsgId}'), child: itemWidget);
                          },
                        ),
                      ),
                      if (_farFromBottom)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: _ToBottomButton(unread: chat?.unread ?? 0, onTap: _toBottom),
                        ),
                    ],
                  ),
                ),
              if (canPost)
                Composer(
                  key: ValueKey(widget.chatId),
                  chatId: widget.chatId,
                  api: ref.watch(apiProvider),
                  myUserId: session?.userId ?? '',
                  myDomain: session?.domain ?? '',
                  mentionsEnabled: chat.type != 'saved',
                  onTyping: () => engine?.sendTyping(widget.chatId),
                  loadDraft: _account == null ? null : () async => (await db.draft(_account!.id, widget.chatId))?.body,
                  saveDraft: _account == null ? null : (t) => db.saveDraft(_account!.id, widget.chatId, t),
                  reply: replyTo == null
                      ? null
                      : ReplyPreview(
                          author: _author(replyTo, names, chat, myId, domain),
                          text: ReplyPreview.snippet(replyTo),
                        ),
                  editing: _editing == null
                      ? null
                      : _editText ?? Content.fromJson(jsonDecode(_editing!.content) as Map<String, dynamic>).text,
                  onCancelReply: () => setState(() {
                    _replyTo = null;
                    _editing = null;
                  }),
                  onSend: (text, preview) {
                    final editing = _editing;
                    if (editing != null) {
                      if (engine != null) {
                        // Превью остаётся, только если его ссылку не стёрли из текста.
                        final old = Content.fromJson(jsonDecode(editing.content) as Map<String, dynamic>).preview;
                        final keep = old != null && containsWholeLink(text, old.url) ? old : null;
                        _run(
                          () => engine.edit(editing.id!, text, preview: keep),
                          onError: () {
                            // Правка не ушла — возвращаем её в поле, текст не теряется.
                            if (mounted && _editing == null) {
                              setState(() {
                                _editing = editing;
                                _editText = text;
                              });
                            }
                          },
                        );
                      }
                    } else {
                      _sendText(engine, text, preview, _replyTo?.id);
                      _toBottom();
                    }
                    setState(() {
                      _replyTo = null;
                      _editing = null;
                    });
                  },
                  onSendMediaWithMeta: (files, caption, meta) {
                    engine?.sendMedia(widget.chatId, files, caption: caption, replyTo: _replyTo?.id, mediaMeta: meta);
                    _toBottom();
                    setState(() => _replyTo = null);
                  },
                  onRecording: () => engine?.sendTyping(widget.chatId, kind: 'voice'),
                  onUploading: () => engine?.sendTyping(widget.chatId, kind: 'upload'),
                  onSendVoice: (r) => queueRecording(
                    (e) => e.queueRecording(
                      recordingChat,
                      r.file,
                      name: r.name,
                      mime: r.mime,
                      durationMs: r.durationMs,
                      waveform: r.waveform,
                      replyTo: replyTo?.id,
                    ),
                  ),
                  supportsVideoNotes: supportsVideoNotes,
                  onSendVideoNote: (r) => queueRecording(
                    (e) => e.queueRecording(
                      recordingChat,
                      r.videoFile,
                      name: 'videonote-${DateTime.now().millisecondsSinceEpoch}.mp4',
                      mime: 'video/mp4',
                      durationMs: r.durationMs,
                      thumbnail: r.thumbFile,
                      replyTo: replyTo?.id,
                    ),
                  ),
                  onRecordingVideoNote: () => engine?.sendTyping(widget.chatId, kind: 'video_note'),
                )
              else if (blocked)
                SafeArea(
                  top: false,
                  child: Center(
                    child: TextButton.icon(
                      onPressed: () => toggleBlock(context, ref, chat!.peerId!, title, true),
                      icon: const Icon(Icons.lock_open_rounded),
                      label: const Text('Разблокировать'),
                    ),
                  ),
                )
              else if (!gone && chat?.type == 'channel')
                // Подписчик писать не может: внизу — звук канала, как в Telegram.
                _ChannelBar(
                  muted: muted,
                  onTap: () {
                    final api = ref.read(apiProvider);
                    if (api != null) unawaited(_run(() => api.chatPrefs(widget.chatId, mutedUntil: muted ? 0 : -1)));
                  },
                ),
            ],
          ),
        ),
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

/// Плашка над первым непрочитанным сообщением.
class _UnreadDivider extends StatelessWidget {
  const _UnreadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(vertical: 6),
      color: t.colorScheme.surfaceContainerHigh,
      alignment: Alignment.center,
      child: Text(
        'Непрочитанные сообщения',
        style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// Кнопка «вниз», когда пролистали вверх; со счётчиком непрочитанных.
class _ToBottomButton extends StatelessWidget {
  const _ToBottomButton({required this.unread, required this.onTap});

  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Badge(
      isLabelVisible: unread > 0,
      label: Text(unread > 999 ? '999+' : '$unread'),
      backgroundColor: t.colorScheme.primary,
      textColor: t.colorScheme.onPrimary,
      child: FloatingActionButton.small(
        heroTag: null,
        tooltip: 'Вниз',
        onPressed: onTap,
        backgroundColor: t.colorScheme.surfaceContainerHigh,
        foregroundColor: t.colorScheme.onSurface,
        child: const Icon(Icons.keyboard_arrow_down_rounded),
      ),
    );
  }
}

String _doing(String? kind) => switch (kind) {
  'voice' => 'записывает голосовое…',
  'video_note' => 'записывает кружок…',
  'upload' => 'отправляет файл…',
  _ => 'печатает…',
};

/// Низ канала у подписчика: включить или выключить звук.
class _ChannelBar extends StatelessWidget {
  const _ChannelBar({required this.muted, required this.onTap});

  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return BottomBar(
      child: SizedBox(
        height: 56,
        width: double.infinity,
        child: TextButton.icon(
          onPressed: onTap,
          icon: Icon(muted ? Icons.notifications_none_rounded : Icons.notifications_off_outlined),
          label: Text(muted ? 'Включить звук' : 'Выключить звук', style: const TextStyle(fontSize: 16)),
        ),
      ),
    );
  }
}

/// Пустой чат после загрузки: логотип и подсказка вместо серой пустоты.
class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.type, required this.canPost});

  final String type;
  final bool canPost;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final (title, hint) = switch (type) {
      'saved' => ('Избранное', 'Сохраняйте сюда сообщения, файлы и заметки — они будут на всех ваших устройствах'),
      'channel' when !canPost => ('Постов пока нет', 'Новые посты канала появятся здесь'),
      'channel' => ('Постов пока нет', 'Напишите первый пост — его увидят все подписчики'),
      _ => ('Сообщений пока нет', 'Напишите первым'),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 300),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
          decoration: BoxDecoration(
            color: t.colorScheme.surfaceContainer.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(Radii.card),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BurrowLogo(size: 52),
              const SizedBox(height: 14),
              Text(title, style: t.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
