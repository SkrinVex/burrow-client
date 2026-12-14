import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/media/media_cache.dart';
import '../../core/text/mentions.dart';
import '../../widgets/panel.dart';
import '../chat/attachments.dart';
import '../chat/message_text.dart' show openLink;
import '../voice/player.dart' show VoiceTrack;
import '../voice/voice_widgets.dart' show VoiceMessageView;
import 'media_gallery.dart';

/// Счётчики «Медиа, файлы, ссылки» чата открытого аккаунта.
final sharedCountsProvider = StreamProvider.autoDispose.family<SharedCounts, String>((ref, chatId) {
  final s = ref.watch(sessionProvider).value;
  if (s == null) return Stream.value(const SharedCounts());
  return ref.watch(databaseProvider).watchSharedCounts(s.id, chatId);
});

/// Личный чат открытого аккаунта с человеком, если переписка уже есть
/// (то же, что directChatWith, но из уже загруженного списка чатов и с обновлением).
final directChatIdProvider = Provider.autoDispose.family<String?, String>((ref, userId) {
  final chats = ref.watch(chatsProvider).value ?? const <ChatRow>[];
  for (final c in chats) {
    if (c.type == 'direct' && c.peerId == userId) return c.id;
  }
  return null;
});

const _pageSize = 60;

String _kindTitle(SharedKind k) => switch (k) {
  SharedKind.media => 'Медиа',
  SharedKind.files => 'Файлы',
  SharedKind.voice => 'Голосовые',
  SharedKind.links => 'Ссылки',
};

IconData _kindIcon(SharedKind k) => switch (k) {
  SharedKind.media => Icons.photo_library_outlined,
  SharedKind.files => Icons.insert_drive_file_outlined,
  SharedKind.voice => Icons.mic_none_rounded,
  SharedKind.links => Icons.link_rounded,
};

/// «3 фото и видео», «1 файл»: число со склонением, как в остальном интерфейсе.
String sharedCountLabel(SharedKind k, int n) {
  String pick(String one, String few, String many) {
    final m10 = n % 10, m100 = n % 100;
    if (m10 == 1 && m100 != 11) return one;
    if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
    return many;
  }

  return switch (k) {
    SharedKind.media => '$n фото и видео',
    SharedKind.files => '$n ${pick('файл', 'файла', 'файлов')}',
    SharedKind.voice => '$n ${pick('голосовое', 'голосовых', 'голосовых')}',
    SharedKind.links => '$n ${pick('ссылка', 'ссылки', 'ссылок')}',
  };
}

const _months = [
  'Январь',
  'Февраль',
  'Март',
  'Апрель',
  'Май',
  'Июнь',
  'Июль',
  'Август',
  'Сентябрь',
  'Октябрь',
  'Ноябрь',
  'Декабрь',
];

/// Заголовок месяца: «Март» в этом году, «Март 2025» — в прошлые.
String monthLabel(DateTime d, {DateTime? now}) {
  final y = (now ?? DateTime.now()).year;
  return d.year == y ? _months[d.month - 1] : '${_months[d.month - 1]} ${d.year}';
}

/// Элементы, разбитые по месяцам (список уже идёт от новых к старым).
List<(String, List<SharedItem>)> byMonth(List<SharedItem> items, {DateTime? now}) {
  final out = <(String, List<SharedItem>)>[];
  int? key;
  for (final i in items) {
    final d = DateTime.fromMillisecondsSinceEpoch(i.message.createdAt);
    final k = d.year * 12 + d.month;
    if (k != key) {
      out.add((monthLabel(d, now: now), <SharedItem>[]));
      key = k;
    }
    out.last.$2.add(i);
  }
  return out;
}

/// Секция в профиле и информации о группе: строки со счётчиками, ведущие на экран вкладок.
class SharedMediaSection extends ConsumerWidget {
  const SharedMediaSection({super.key, required this.chatId, required this.title});

  final String chatId;

  /// Название для шапки экрана (имя собеседника или группы).
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = ref.watch(sharedCountsProvider(chatId)).value;
    if (counts == null || counts.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Panel(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            for (final k in SharedKind.values)
              if (counts.of(k) > 0)
                ListTile(
                  leading: Icon(_kindIcon(k), color: t.colorScheme.primary),
                  title: Text(sharedCountLabel(k, counts.of(k))),
                  trailing: Icon(Icons.chevron_right_rounded, color: t.colorScheme.onSurfaceVariant),
                  onTap: () => openSharedMedia(context, ref, chatId: chatId, title: title, initial: k),
                ),
          ],
        ),
      ),
    );
  }
}

void openSharedMedia(
  BuildContext context,
  WidgetRef ref, {
  required String chatId,
  required String title,
  SharedKind? initial,
}) {
  final s = ref.read(sessionProvider).value;
  if (s == null) return;
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SharedMediaScreen(accountId: s.id, chatId: chatId, title: title, initial: initial),
      ),
    ),
  );
}

/// «Медиа, файлы, ссылки» чата: вкладки только с тем, что в чате есть.
class SharedMediaScreen extends ConsumerStatefulWidget {
  const SharedMediaScreen({super.key, required this.accountId, required this.chatId, this.title = '', this.initial});

  final String accountId;
  final String chatId;
  final String title;
  final SharedKind? initial;

  @override
  ConsumerState<SharedMediaScreen> createState() => _SharedMediaScreenState();
}

class _SharedMediaScreenState extends ConsumerState<SharedMediaScreen> with TickerProviderStateMixin {
  late final Stream<SharedCounts> _counts = ref
      .read(databaseProvider)
      .watchSharedCounts(widget.accountId, widget.chatId);
  TabController? _tabs;
  List<SharedKind> _kinds = const [];
  late SharedKind? _selected = widget.initial;

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }

  /// Набор вкладок поменялся (появились первые файлы, удалили последнее голосовое) —
  /// новый контроллер, но на той же вкладке, что была открыта.
  void _sync(SharedCounts c) {
    final kinds = [
      for (final k in SharedKind.values)
        if (c.of(k) > 0) k,
    ];
    if (_tabs != null && listEquals(kinds, _kinds)) return;
    _kinds = kinds;
    // Старый контроллер ещё слушают TabBar и TabBarView этого кадра — освободить после него.
    final old = _tabs;
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _tabs = null;
    if (kinds.isEmpty) return;
    final at = kinds.indexOf(_selected ?? kinds.first);
    _tabs = TabController(length: kinds.length, vsync: this, initialIndex: at < 0 ? 0 : at)
      ..addListener(() {
        final tabs = _tabs;
        if (tabs != null && !tabs.indexIsChanging) _selected = _kinds[tabs.index];
      });
  }

  /// Перейти к сообщению в ленте чата.
  void _showInChat(MessageRow m) {
    // Чат другого аккаунта открыть нельзя: ссылки маршрутов — для открытого.
    if (ref.read(sessionProvider).value?.id != widget.accountId) return;
    context.go('/chat/${Uri.encodeComponent(m.chatId)}?msg=${Uri.encodeQueryComponent(m.clientMsgId)}');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SharedCounts>(
      stream: _counts,
      builder: (context, snap) {
        final c = snap.data;
        if (c != null) _sync(c);
        final tabs = _tabs;
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Медиа, файлы, ссылки'),
                if (widget.title.isNotEmpty)
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
            bottom: tabs == null
                ? null
                : TabBar(
                    controller: tabs,
                    isScrollable: _kinds.length > 3,
                    tabAlignment: _kinds.length > 3 ? TabAlignment.center : null,
                    dividerColor: Colors.transparent,
                    tabs: [for (final k in _kinds) Tab(text: _kindTitle(k))],
                  ),
          ),
          body: c == null
              ? const SizedBox.shrink()
              : tabs == null
              ? const _Empty(icon: Icons.perm_media_outlined, text: 'Здесь будут фото, видео, файлы и ссылки из чата')
              : TabBarView(
                  controller: tabs,
                  children: [
                    for (final k in _kinds)
                      _SharedTab(
                        key: PageStorageKey(k),
                        kind: k,
                        accountId: widget.accountId,
                        chatId: widget.chatId,
                        count: c.of(k),
                        chatTitle: widget.title,
                        onShowInChat: _showInChat,
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: t.colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Одна вкладка: читает из базы страницами по 60 сообщений по мере прокрутки.
class _SharedTab extends ConsumerStatefulWidget {
  const _SharedTab({
    super.key,
    required this.kind,
    required this.accountId,
    required this.chatId,
    required this.count,
    required this.chatTitle,
    required this.onShowInChat,
  });

  final SharedKind kind;
  final String accountId;
  final String chatId;
  final int count; // меняется — в чате что-то появилось или удалено: перечитать
  final String chatTitle;
  final void Function(MessageRow m) onShowInChat;

  @override
  ConsumerState<_SharedTab> createState() => _SharedTabState();
}

class _SharedTabState extends ConsumerState<_SharedTab> with AutomaticKeepAliveClientMixin {
  final _rows = <MessageRow>[];
  List<SharedItem> _items = const [];
  bool _loading = false;
  bool _end = false;
  bool _loaded = false;
  int _generation = 0; // ответы на устаревшие запросы отбрасываются

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  @override
  void didUpdateWidget(_SharedTab old) {
    super.didUpdateWidget(old);
    if (old.count != widget.count) unawaited(_reload());
  }

  AppDatabase get _db => ref.read(databaseProvider);

  /// Перечитать уже показанное (столько же сообщений, сколько было загружено).
  Future<void> _reload() async {
    final gen = ++_generation;
    final limit = _rows.length < _pageSize ? _pageSize : _rows.length;
    final page = await _db.sharedMessages(widget.accountId, widget.chatId, widget.kind, limit: limit);
    if (!mounted || gen != _generation) return;
    setState(() {
      _rows
        ..clear()
        ..addAll(page);
      _items = sharedItems(widget.kind, _rows);
      _end = page.length < limit;
      _loading = false;
      _loaded = true;
    });
  }

  /// Следующая страница; возвращает новые элементы (их же забирает просмотрщик).
  Future<List<SharedItem>> _more() async {
    if (_loading || _end) return const [];
    _loading = true;
    final gen = _generation;
    final page = await _db.sharedMessages(
      widget.accountId,
      widget.chatId,
      widget.kind,
      before: _rows.isEmpty ? null : SharedCursor.after(_rows.last),
      limit: _pageSize,
    );
    if (!mounted || gen != _generation) return const [];
    final fresh = sharedItems(widget.kind, page);
    setState(() {
      _rows.addAll(page);
      _items = [..._items, ...fresh];
      _end = page.length < _pageSize;
      _loading = false;
      _loaded = true;
    });
    return fresh;
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.extentAfter < 800) unawaited(_more());
    return false;
  }

  MediaCache? get _cache => ref.read(mediaCacheForProvider(widget.accountId));

  Future<void> _itemMenu(SharedItem item) async {
    final a = item.attachment;
    final link = item.link;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: const Text('Показать в чате'),
              onTap: () => Navigator.pop(context, 'chat'),
            ),
            if (a != null && widget.kind != SharedKind.voice)
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Сохранить как…'),
                onTap: () => Navigator.pop(context, 'save'),
              ),
            if (link != null)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Скопировать ссылку'),
                onTap: () => Navigator.pop(context, 'copy'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'chat':
        widget.onShowInChat(item.message);
      case 'save':
        await saveAttachment(context, a!, _cache);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: link!.url));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
    }
  }

  void _openGallery(SharedItem item) {
    final i = _items.indexOf(item);
    if (i < 0) return;
    unawaited(
      openGallery(
        context,
        items: _items,
        index: i,
        cache: _cache,
        loadMore: _more,
        onShowInChat: (m) {
          Navigator.of(context).pop();
          widget.onShowInChat(m);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_items.isEmpty) {
      return _Empty(
        icon: _kindIcon(widget.kind),
        text: switch (widget.kind) {
          SharedKind.media => 'Фото и видео пока нет',
          SharedKind.files => 'Файлов пока нет',
          SharedKind.voice => 'Голосовых пока нет',
          SharedKind.links => 'Ссылок пока нет',
        },
      );
    }
    final groups = byMonth(_items);
    final pad = readablePadding(context, top: 4, bottom: 24);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        slivers: [
          for (final (label, items) in groups) ...[
            SliverPadding(
              padding: EdgeInsets.only(left: pad.left, right: pad.right),
              sliver: SliverToBoxAdapter(child: SectionLabel(label)),
            ),
            SliverPadding(
              padding: EdgeInsets.only(left: pad.left, right: pad.right),
              sliver: widget.kind == SharedKind.media ? _grid(items) : _list(items),
            ),
          ],
          if (!_end)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: pad.bottom)),
        ],
      ),
    );
  }

  Widget _grid(List<SharedItem> items) => SliverLayoutBuilder(
    builder: (context, box) {
      final cols = box.crossAxisExtent >= 560 ? 4 : 3;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          final att = item.attachment!;
          final thumbId = item.content?.thumbnail ?? item.content?.mediaMeta[att.id]?.thumb;
          return MediaThumb(
            key: ValueKey('${item.message.clientMsgId}/${att.id}'),
            a: att,
            thumbMediaId: thumbId,
            cache: _cache,
            onTap: () => _openGallery(item),
            onMenu: () => _itemMenu(item),
          );
        },
      );
    },
  );

  Widget _list(List<SharedItem> items) => SliverToBoxAdapter(
    child: Panel(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (final item in items)
            switch (widget.kind) {
              SharedKind.files => SharedFileTile(
                key: ValueKey('${item.message.clientMsgId}/${item.attachment!.id}'),
                a: item.attachment!,
                at: item.message.createdAt,
                cache: _cache,
                onMenu: () => _itemMenu(item),
              ),
              SharedKind.voice => _VoiceTile(
                key: ValueKey(item.message.clientMsgId),
                item: item,
                accountId: widget.accountId,
                chatTitle: widget.chatTitle,
                onMenu: () => _itemMenu(item),
              ),
              _ => SharedLinkTile(item: item, onMenu: () => _itemMenu(item)),
            },
        ],
      ),
    ),
  );
}

String _date(int at) => DateFormat('d MMM y', 'ru').format(DateTime.fromMillisecondsSinceEpoch(at));

/// Плитка сетки: фото — из кеша аккаунта (небольшие качаются сами, как в чате),
/// видео целиком ради превью не качается — значок и размер.
class MediaThumb extends StatefulWidget {
  const MediaThumb({
    super.key,
    required this.a,
    this.thumbMediaId,
    required this.cache,
    required this.onTap,
    required this.onMenu,
  });

  final Attachment a;
  final String? thumbMediaId;
  final MediaCache? cache;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  State<MediaThumb> createState() => _MediaThumbState();
}

class _MediaThumbState extends State<MediaThumb> {
  File? _file;
  bool _svgOk = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void didUpdateWidget(MediaThumb old) {
    super.didUpdateWidget(old);
    if (old.a.id != widget.a.id || old.thumbMediaId != widget.thumbMediaId || old.cache != widget.cache) {
      _loadGen++;
      _file = null;
      _svgOk = false;
      unawaited(_init());
    }
  }

  Future<void> _init() async {
    final gen = ++_loadGen;
    final c = widget.cache;
    if (c == null) return;
    if (widget.a.isVideo) {
      final th = await c.getThumb(widget.a.id, thumbMediaId: widget.thumbMediaId);
      if (mounted && gen == _loadGen && th != null) setState(() => _file = th);
      return;
    }
    if (!widget.a.isPreviewableImage) return;
    if (widget.a.isSvg && widget.a.size > maxInlineSvgBytes) return;
    var f = await c.cached(widget.a.id);
    if (f == null && widget.a.size <= autoDownloadBytes) {
      try {
        f = await c.get(widget.a.id);
      } catch (_) {
        // Без сети — остаётся заглушка; откроется по нажатию, когда связь появится.
      }
    }
    if (f == null) return;
    var svgOk = false;
    if (widget.a.isSvg) {
      try {
        final len = await f.length();
        svgOk = len > 0 && len <= maxInlineSvgBytes;
      } catch (_) {}
      if (!svgOk) return;
    }
    if (mounted && gen == _loadGen) {
      setState(() {
        _file = f;
        _svgOk = svgOk;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final f = _file;
    final video = widget.a.isVideo;
    final svg = widget.a.isSvg && f != null && _svgOk;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Material(
        color: svg ? const Color(0xFFF5F5F5) : t.colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onMenu,
          onSecondaryTap: widget.onMenu,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (svg)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: SvgPicture.file(
                    f,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_rounded)),
                  ),
                )
              else if (f != null)
                Image.file(
                  f,
                  fit: BoxFit.cover,
                  cacheWidth: 360,
                  errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_rounded)),
                )
              else
                Center(
                  child: Icon(
                    video ? Icons.movie_rounded : Icons.image_outlined,
                    size: 32,
                    color: t.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (video)
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(4, 2, 8, 2),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Radii.pill)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 16),
                        Text(formatSize(widget.a.size), style: const TextStyle(color: Colors.white, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Файл в списке: первое нажатие скачивает, следующее — открывает (как в чате).
class SharedFileTile extends StatefulWidget {
  const SharedFileTile({super.key, required this.a, required this.at, required this.cache, required this.onMenu});

  final Attachment a;
  final int at;
  final MediaCache? cache;
  final VoidCallback onMenu;

  @override
  State<SharedFileTile> createState() => _SharedFileTileState();
}

class _SharedFileTileState extends State<SharedFileTile> {
  double? _progress;
  bool _have = false;

  @override
  void initState() {
    super.initState();
    widget.cache?.cached(widget.a.id).then((f) {
      if (mounted && f != null) setState(() => _have = true);
    });
  }

  Future<void> _tap() async {
    final c = widget.cache;
    if (c == null || _progress != null) return;
    if (_have) {
      try {
        final f = await c.get(widget.a.id);
        if (mounted) await openExternally(context, widget.a, f);
      } catch (_) {
        if (mounted) setState(() => _have = false);
      }
      return;
    }
    setState(() => _progress = 0);
    try {
      await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      if (mounted) setState(() => _have = true);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось скачать файл')));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = _progress;
    return ListTile(
      onTap: _tap,
      onLongPress: widget.onMenu,
      leading: SizedBox.square(
        dimension: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              decoration: BoxDecoration(color: t.colorScheme.primary, borderRadius: BorderRadius.circular(14)),
              alignment: Alignment.center,
              child: p != null
                  ? null
                  : Icon(_have ? iconFor(widget.a.mime) : Icons.download_rounded, color: t.colorScheme.onPrimary),
            ),
            if (p != null)
              SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(
                  value: p > 0 ? p : null,
                  strokeWidth: 3,
                  color: t.colorScheme.onPrimary,
                ),
              ),
          ],
        ),
      ),
      title: Text(widget.a.name.isEmpty ? 'Файл' : widget.a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        p != null
            ? '${(p * 100).round()}% · ${formatSize(widget.a.size)}'
            : '${formatSize(widget.a.size)} · ${_date(widget.at)}',
        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
      ),
      trailing: IconButton(
        tooltip: 'Ещё',
        icon: const Icon(Icons.more_vert_rounded, size: 20),
        onPressed: widget.onMenu,
      ),
    );
  }
}

class _VoiceTile extends ConsumerWidget {
  const _VoiceTile({
    super.key,
    required this.item,
    required this.accountId,
    required this.chatTitle,
    required this.onMenu,
  });

  final SharedItem item;
  final String accountId;
  final String chatTitle;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final s = ref.watch(sessionProvider).value;
    final m = item.message;
    final mine = m.senderId == s?.userId;
    final names = ref.watch(memberNamesProvider(m.chatId));
    final author = mine ? 'Вы' : names[m.senderId] ?? displayAddress(m.sender, s?.domain ?? '');
    final c = item.content!;
    return InkWell(
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Flexible(
              child: Align(
                alignment: Alignment.centerLeft,
                child: VoiceMessageView(
                  track: VoiceTrack(
                    accountId: accountId,
                    chatId: m.chatId,
                    messageKey: m.clientMsgId,
                    messageId: m.id,
                    mine: mine,
                    mediaId: item.attachment!.id,
                    createdAt: m.createdAt,
                    durationMs: c.duration,
                    title: author,
                    subtitle: chatTitle,
                  ),
                  levels: c.levels,
                  color: t.colorScheme.primary,
                  background: t.colorScheme.surfaceContainer,
                  mine: mine,
                  listened: m.voiceListened,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(author, maxLines: 1, style: t.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                Text(_date(m.createdAt), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ],
            ),
            IconButton(tooltip: 'Ещё', icon: const Icon(Icons.more_vert_rounded, size: 20), onPressed: onMenu),
          ],
        ),
      ),
    );
  }
}

/// Ссылка: буква домена, домен и текст сообщения вокруг неё.
class SharedLinkTile extends StatelessWidget {
  const SharedLinkTile({super.key, required this.item, required this.onMenu});

  final SharedItem item;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final l = item.link!;
    final text = item.content?.text.replaceAll('\n', ' ').trim() ?? '';
    return ListTile(
      onTap: () => openLink(context, l.url),
      onLongPress: onMenu,
      leading: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: t.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(14)),
        child: Text(
          l.domain.isEmpty ? '?' : l.domain.characters.first.toUpperCase(),
          style: TextStyle(color: t.colorScheme.onPrimaryContainer, fontWeight: FontWeight.w700, fontSize: 18),
        ),
      ),
      title: Text(l.domain, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.burrow.link),
          ),
          if (text.isNotEmpty && text != l.shown) Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(_date(item.message.createdAt), style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 12)),
        ],
      ),
      trailing: IconButton(tooltip: 'Ещё', icon: const Icon(Icons.more_vert_rounded, size: 20), onPressed: onMenu),
    );
  }
}
