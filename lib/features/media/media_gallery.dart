import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/media/media_cache.dart';
import '../chat/attachments.dart'
    show formatSize, iconFor, maxInlineSvgBytes, openExternally, saveAllAttachments, saveAttachment;

/// Минимальный и максимальный масштаб просмотра изображений в галерее.
const double galleryMinScale = 1.0;
const double galleryMaxScale = 6.0;

/// Ограничивает матрицу трансформации, не позволяя увеличенному кадру уйти за пределы [viewport].
Matrix4 clampZoomMatrix(Matrix4 matrix, Size viewport) {
  final scale = matrix.getMaxScaleOnAxis().clamp(galleryMinScale, galleryMaxScale);
  if (scale <= 1.001 || viewport.width <= 0 || viewport.height <= 0) {
    return Matrix4.identity();
  }
  final tr = matrix.getTranslation();
  final minX = viewport.width * (1.0 - scale);
  final minY = viewport.height * (1.0 - scale);
  final tx = tr.x.clamp(minX, 0.0);
  final ty = tr.y.clamp(minY, 0.0);
  return Matrix4.diagonal3Values(scale, scale, 1.0)..setTranslationRaw(tx, ty, 0.0);
}

/// Строит матрицу масштабирования к [targetScale] с сохранением точки [focalPoint] под курсором/пальцем.
Matrix4 zoomMatrixAt({
  required Matrix4 current,
  required double targetScale,
  required Offset focalPoint,
  required Size viewport,
}) {
  final nextScale = targetScale.clamp(galleryMinScale, galleryMaxScale);
  if (nextScale <= 1.001 || viewport.width <= 0 || viewport.height <= 0) {
    return Matrix4.identity();
  }
  final curScale = current.getMaxScaleOnAxis().clamp(galleryMinScale, galleryMaxScale);
  final tr = current.getTranslation();
  final sceneX = (focalPoint.dx - tr.x) / curScale;
  final sceneY = (focalPoint.dy - tr.y) / curScale;
  final tx = focalPoint.dx - sceneX * nextScale;
  final ty = focalPoint.dy - sceneY * nextScale;
  return clampZoomMatrix(Matrix4.diagonal3Values(nextScale, nextScale, 1.0)..setTranslationRaw(tx, ty, 0.0), viewport);
}

List<Attachment> _parseMessageAttachments(MessageRow m) {
  try {
    return Attachment.listFromJson(jsonDecode(m.attachments));
  } catch (_) {
    return const [];
  }
}

/// Элемент галереи: вложение и необязательный контекст сообщения.
class GalleryItem {
  const GalleryItem({
    required this.attachment,
    this.message,
    this.caption = '',
    this.createdAt,
    this.thumbMediaId,
    this.senderName,
    this.messageAttachments = const [],
  });

  factory GalleryItem.fromShared(SharedItem item, {String? senderName}) => GalleryItem(
    attachment: item.attachment!,
    message: item.message,
    caption: item.content?.text ?? '',
    createdAt: item.message.createdAt,
    thumbMediaId: item.content?.thumbnail ?? item.content?.mediaMeta[item.attachment!.id]?.thumb,
    senderName: senderName,
    messageAttachments: _parseMessageAttachments(item.message),
  );

  final Attachment attachment;
  final MessageRow? message;
  final String caption;
  final int? createdAt;
  final String? thumbMediaId;
  final String? senderName;
  final List<Attachment> messageAttachments;
}

/// Полноэкранный просмотр всех фото и видео чата: листание вбок, плавный зум, свайп для закрытия и лента миниатюр.
/// [loadMore] догружает более старые, когда долистали до конца.
Future<void> openGallery(
  BuildContext context, {
  required List<SharedItem> items,
  required int index,
  required MediaCache? cache,
  Future<List<SharedItem>> Function()? loadMore,
  void Function(MessageRow m)? onShowInChat,
  String? Function(MessageRow m)? senderNameOf,
  Future<void> Function(Attachment a)? onSave,
  Future<void> Function(List<Attachment> atts)? onSaveAll,
}) => _pushGallery(
  context,
  items: [for (final item in items) GalleryItem.fromShared(item, senderName: senderNameOf?.call(item.message))],
  index: index,
  cache: cache,
  loadMore: loadMore == null
      ? null
      : () async => [
          for (final item in await loadMore())
            GalleryItem.fromShared(item, senderName: senderNameOf?.call(item.message)),
        ],
  onShowInChat: onShowInChat,
  onSave: onSave,
  onSaveAll: onSaveAll,
);

/// Полноэкранный просмотр списка вложений без контекста сообщений.
Future<void> openAttachmentsGallery(
  BuildContext context, {
  required List<Attachment> items,
  required int index,
  required MediaCache? cache,
  Future<void> Function(Attachment a)? onSave,
  Future<void> Function(List<Attachment> atts)? onSaveAll,
}) => _pushGallery(
  context,
  items: [for (final a in items) GalleryItem(attachment: a, messageAttachments: items)],
  index: index,
  cache: cache,
  onSave: onSave,
  onSaveAll: onSaveAll,
);

Future<void> _pushGallery(
  BuildContext context, {
  required List<GalleryItem> items,
  required int index,
  required MediaCache? cache,
  Future<List<GalleryItem>> Function()? loadMore,
  void Function(MessageRow m)? onShowInChat,
  Future<void> Function(Attachment a)? onSave,
  Future<void> Function(List<Attachment> atts)? onSaveAll,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.transparent,
    pageBuilder: (_, _, _) => _GalleryView(
      items: items,
      index: index,
      cache: cache,
      loadMore: loadMore,
      onShowInChat: onShowInChat,
      onSave: onSave,
      onSaveAll: onSaveAll,
    ),
    transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
  ),
);

class MediaGallery extends StatelessWidget {
  const MediaGallery({
    super.key,
    required this.items,
    required this.index,
    required this.cache,
    this.loadMore,
    this.onShowInChat,
    this.senderNameOf,
    this.onSave,
    this.onSaveAll,
  });

  final List<SharedItem> items;
  final int index;
  final MediaCache? cache;
  final Future<List<SharedItem>> Function()? loadMore;
  final void Function(MessageRow m)? onShowInChat;
  final String? Function(MessageRow m)? senderNameOf;
  final Future<void> Function(Attachment a)? onSave;
  final Future<void> Function(List<Attachment> atts)? onSaveAll;

  @override
  Widget build(BuildContext context) => _GalleryView(
    items: [for (final item in items) GalleryItem.fromShared(item, senderName: senderNameOf?.call(item.message))],
    index: index,
    cache: cache,
    loadMore: loadMore == null
        ? null
        : () async => [
            for (final item in await loadMore!())
              GalleryItem.fromShared(item, senderName: senderNameOf?.call(item.message)),
          ],
    onShowInChat: onShowInChat,
    onSave: onSave,
    onSaveAll: onSaveAll,
  );
}

class _GalleryView extends StatefulWidget {
  const _GalleryView({
    required this.items,
    required this.index,
    required this.cache,
    this.loadMore,
    this.onShowInChat,
    this.onSave,
    this.onSaveAll,
  });

  final List<GalleryItem> items;
  final int index;
  final MediaCache? cache;
  final Future<List<GalleryItem>> Function()? loadMore;
  final void Function(MessageRow m)? onShowInChat;
  final Future<void> Function(Attachment a)? onSave;
  final Future<void> Function(List<Attachment> atts)? onSaveAll;

  @override
  State<_GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<_GalleryView> with SingleTickerProviderStateMixin {
  late final List<GalleryItem> _items = [...widget.items];
  late final PageController _pages = PageController(initialPage: widget.index);
  late final ScrollController _thumbsScroll = ScrollController();
  late final AnimationController _dragResetAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Animation<double>? _dragAnim;

  final Map<int, GlobalKey<_PageState>> _pageKeys = {};
  final Set<int> _activePointers = {};

  late int _index = widget.index;
  bool _zoomed = false; // пока фото увеличено, горизонтальное листание отключено
  double _scale = 1.0;
  bool _chrome = true;
  bool _captionExpanded = false;
  bool _loading = false;
  bool _end = false;
  double _dragDy = 0.0;
  bool _verticalDragging = false;

  @override
  void initState() {
    super.initState();
    _dragResetAnim.addListener(() {
      if (!mounted || _dragAnim == null) return;
      setState(() => _dragDy = _dragAnim!.value);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollThumbIntoView(_index, jump: true));
  }

  @override
  void dispose() {
    _dragResetAnim.dispose();
    _thumbsScroll.dispose();
    _pages.dispose();
    super.dispose();
  }

  GlobalKey<_PageState> _keyFor(int i) => _pageKeys.putIfAbsent(i, GlobalKey<_PageState>.new);
  _PageState? get _currentPage => _pageKeys[_index]?.currentState;

  void _scrollThumbIntoView(int i, {bool jump = false}) {
    if (!mounted || !_thumbsScroll.hasClients || _items.length <= 1) return;
    const itemExtent = 52.0;
    final viewport = _thumbsScroll.position.viewportDimension;
    final maxScroll = _thumbsScroll.position.maxScrollExtent;
    final target = (i * itemExtent - (viewport - itemExtent) / 2).clamp(0.0, maxScroll);
    if (jump) {
      _thumbsScroll.jumpTo(target);
    } else {
      unawaited(
        _thumbsScroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic),
      );
    }
  }

  Future<void> _more() async {
    final f = widget.loadMore;
    if (f == null || _loading || _end) return;
    _loading = true;
    try {
      final more = await f();
      if (!mounted) return;
      setState(() {
        _end = more.isEmpty;
        _items.addAll(more);
      });
    } finally {
      _loading = false;
    }
  }

  void _go(int delta) {
    final i = _index + delta;
    if (i < 0 || i >= _items.length) return;
    unawaited(_pages.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic));
  }

  void _jumpTo(int i) {
    if (i < 0 || i >= _items.length || i == _index) return;
    unawaited(_pages.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic));
  }

  List<Attachment> _sameMessageAttachments(GalleryItem item) {
    if (item.messageAttachments.length > 1) return item.messageAttachments;
    final mid = item.message?.clientMsgId;
    if (mid != null) {
      final sameMsg = [
        for (final x in _items)
          if (x.message?.clientMsgId == mid) x.attachment,
      ];
      if (sameMsg.length > 1) return sameMsg;
    }
    if (item.message == null && _items.length > 1) {
      return [for (final x in _items) x.attachment];
    }
    return [item.attachment];
  }

  Future<void> _handleSave(Attachment a) async {
    if (widget.onSave != null) {
      await widget.onSave!(a);
      return;
    }
    await saveAttachment(context, a, widget.cache);
  }

  Future<void> _handleSaveAll(List<Attachment> atts) async {
    if (widget.onSaveAll != null) {
      await widget.onSaveAll!(atts);
      return;
    }
    await saveAllAttachments(context, atts, widget.cache);
  }

  void _onDragStart(DragStartDetails details) {
    if (_zoomed || _activePointers.length > 1) return;
    _dragResetAnim.stop();
    setState(() => _verticalDragging = true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_verticalDragging || _zoomed || _activePointers.length > 1) return;
    setState(() => _dragDy = (_dragDy + details.delta.dy).clamp(-420.0, 420.0));
  }

  void _resetDrag() {
    if (_dragDy == 0.0) {
      if (_verticalDragging) setState(() => _verticalDragging = false);
      return;
    }
    _dragAnim = Tween<double>(
      begin: _dragDy,
      end: 0.0,
    ).animate(CurvedAnimation(parent: _dragResetAnim, curve: Curves.easeOutCubic));
    setState(() => _verticalDragging = false);
    _dragResetAnim.forward(from: 0.0);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_verticalDragging) return;
    final speedY = details.velocity.pixelsPerSecond.dy.abs();
    if (_dragDy.abs() > 110 || speedY > 750) {
      Navigator.maybePop(context);
      return;
    }
    _resetDrag();
  }

  @override
  Widget build(BuildContext context) {
    final item = _items[_index];
    final a = item.attachment;
    final sameMsgAtts = _sameMessageAttachments(item);
    final caption = item.caption.trim();
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 600;
    final isDesktop = Platform.isLinux || Platform.isWindows || Platform.isMacOS;
    final count = _end || widget.loadMore == null ? '${_index + 1} из ${_items.length}' : '${_index + 1}';

    final timeText = item.createdAt != null
        ? DateFormat('d MMMM y, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(item.createdAt!))
        : a.name;
    final sender = item.senderName?.trim() ?? '';
    final sub = sender.isNotEmpty && timeText.isNotEmpty ? '$sender · $timeText' : timeText;

    final showChrome = _chrome && !_verticalDragging && _dragDy.abs() < 8;
    final dragProgress = (_dragDy.abs() / 320.0).clamp(0.0, 1.0);
    final bgOpacity = (1.0 - dragProgress * 0.65).clamp(0.2, 1.0);
    final dragScale = 1.0 - dragProgress * 0.12;
    final swipePhysics = (_zoomed || _activePointers.length >= 2 || _verticalDragging)
        ? const NeverScrollableScrollPhysics()
        : const PageScrollPhysics();
    final scaleText = '${(_scale * 100).round()}%';
    final mobileScaleText = '${_scale.toStringAsFixed(1).replaceAll('.', ',')}×';
    const compactBtn = BoxConstraints.tightFor(width: 34, height: 34);
    final compactStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(34, 34),
      padding: EdgeInsets.zero,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        const SingleActivator(LogicalKeyboardKey.equal): () => _currentPage?.zoomIn(),
        const SingleActivator(LogicalKeyboardKey.add): () => _currentPage?.zoomIn(),
        const SingleActivator(LogicalKeyboardKey.numpadAdd): () => _currentPage?.zoomIn(),
        const SingleActivator(LogicalKeyboardKey.minus): () => _currentPage?.zoomOut(),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract): () => _currentPage?.zoomOut(),
        const SingleActivator(LogicalKeyboardKey.digit0): () => _currentPage?.resetZoom(),
        const SingleActivator(LogicalKeyboardKey.numpad0): () => _currentPage?.resetZoom(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: ColoredBox(color: Colors.black.withValues(alpha: bgOpacity)),
              ),
              Listener(
                onPointerDown: (e) {
                  _activePointers.add(e.pointer);
                  if (_activePointers.length >= 2 && (_verticalDragging || _dragDy != 0)) {
                    _resetDrag();
                  } else if (_activePointers.length == 2) {
                    setState(() {});
                  }
                },
                onPointerUp: (e) {
                  if (_activePointers.remove(e.pointer) && mounted) setState(() {});
                },
                onPointerCancel: (e) {
                  if (_activePointers.remove(e.pointer) && mounted) setState(() {});
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragStart: _onDragStart,
                  onVerticalDragUpdate: _onDragUpdate,
                  onVerticalDragEnd: _onDragEnd,
                  onVerticalDragCancel: _resetDrag,
                  child: Transform.translate(
                    offset: Offset(0, _dragDy),
                    child: Transform.scale(
                      scale: dragScale,
                      child: PageView.builder(
                        controller: _pages,
                        physics: swipePhysics,
                        itemCount: _items.length,
                        onPageChanged: (i) {
                          final prev = _index;
                          if (prev != i) {
                            _pageKeys[prev]?.currentState?.resetZoomImmediate();
                          }
                          _pageKeys[i]?.currentState?.resetZoomImmediate();
                          setState(() {
                            _index = i;
                            _zoomed = false;
                            _scale = 1.0;
                            _captionExpanded = false;
                          });
                          WidgetsBinding.instance.addPostFrameCallback((_) => _scrollThumbIntoView(i));
                          if (i >= _items.length - 5) unawaited(_more());
                        },
                        itemBuilder: (_, i) => _Page(
                          key: _keyFor(i),
                          a: _items[i].attachment,
                          thumbMediaId: _items[i].thumbMediaId,
                          cache: widget.cache,
                          onTap: () => setState(() => _chrome = !_chrome),
                          onScaleChanged: (s) {
                            if (i != _index) return;
                            final zoomed = s > 1.01;
                            if (zoomed != _zoomed || (s - _scale).abs() > 0.02) {
                              setState(() {
                                _zoomed = zoomed;
                                _scale = s;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (wide && showChrome && !_zoomed && _index > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: IconButton.filledTonal(
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                      tooltip: 'Предыдущее',
                      onPressed: () => _go(-1),
                      icon: const Icon(Icons.chevron_left_rounded, size: 28),
                    ),
                  ),
                ),
              if (wide && showChrome && !_zoomed && _index < _items.length - 1)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: IconButton.filledTonal(
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                      tooltip: 'Следующее',
                      onPressed: () => _go(1),
                      icon: const Icon(Icons.chevron_right_rounded, size: 28),
                    ),
                  ),
                ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !showChrome,
                  child: AnimatedOpacity(
                    opacity: showChrome ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xD9000000), Color(0x66000000), Colors.transparent],
                        ),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 6, 12),
                          child: Row(
                            children: [
                              IconButton(
                                tooltip: 'Назад',
                                style: compactStyle,
                                onPressed: () => Navigator.maybePop(context),
                                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                                constraints: compactBtn,
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      count,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (sub.isNotEmpty)
                                      Text(
                                        sub,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12, color: Colors.white70),
                                      ),
                                  ],
                                ),
                              ),
                              if (a.isPreviewableImage && (wide || (isDesktop && width >= 430))) ...[
                                IconButton(
                                  tooltip: 'Отдалить',
                                  style: compactStyle,
                                  onPressed: _scale > 1.02 ? () => _currentPage?.zoomOut() : null,
                                  icon: Icon(
                                    Icons.remove_rounded,
                                    size: 20,
                                    color: _scale > 1.02 ? Colors.white : Colors.white38,
                                  ),
                                  constraints: compactBtn,
                                ),
                                Tooltip(
                                  message: 'Сбросить масштаб',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: _scale > 1.02 ? () => _currentPage?.resetZoom() : null,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white12,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(scaleText, style: const TextStyle(color: Colors.white, fontSize: 12)),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Приблизить',
                                  style: compactStyle,
                                  onPressed: _scale < galleryMaxScale - 0.05 ? () => _currentPage?.zoomIn() : null,
                                  icon: Icon(
                                    Icons.add_rounded,
                                    size: 20,
                                    color: _scale < galleryMaxScale - 0.05 ? Colors.white : Colors.white38,
                                  ),
                                  constraints: compactBtn,
                                ),
                              ] else if (a.isPreviewableImage && _scale > 1.05) ...[
                                Tooltip(
                                  message: 'Сбросить масштаб',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => _currentPage?.resetZoom(),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.white12,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        mobileScaleText,
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              if (widget.onShowInChat != null && item.message != null)
                                IconButton(
                                  tooltip: 'Показать в чате',
                                  style: compactStyle,
                                  onPressed: () => widget.onShowInChat!(item.message!),
                                  icon: const Icon(Icons.chat_outlined, color: Colors.white, size: 22),
                                  constraints: compactBtn,
                                ),
                              IconButton(
                                tooltip: 'Сохранить',
                                style: compactStyle,
                                onPressed: () => unawaited(_handleSave(a)),
                                icon: const Icon(Icons.download_rounded, color: Colors.white, size: 22),
                                constraints: compactBtn,
                              ),
                              if (sameMsgAtts.length > 1)
                                IconButton(
                                  tooltip: 'Сохранить все (${sameMsgAtts.length})',
                                  style: compactStyle,
                                  onPressed: () => unawaited(_handleSaveAll(sameMsgAtts)),
                                  icon: const Icon(Icons.file_download_done_rounded, color: Colors.white, size: 22),
                                  constraints: compactBtn,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (caption.isNotEmpty || _items.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    ignoring: !showChrome,
                    child: AnimatedOpacity(
                      opacity: showChrome ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xE6000000), Color(0x88000000), Colors.transparent],
                          ),
                        ),
                        child: SafeArea(
                          top: false,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (caption.isNotEmpty)
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(() => _captionExpanded = !_captionExpanded),
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(16, 14, 16, _items.length > 1 ? 6 : 14),
                                    child: Text(
                                      caption,
                                      maxLines: _captionExpanded ? 12 : 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 14),
                                    ),
                                  ),
                                ),
                              if (_items.length > 1)
                                SizedBox(
                                  height: 58,
                                  child: ListView.builder(
                                    controller: _thumbsScroll,
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                                    itemCount: _items.length,
                                    itemBuilder: (_, i) => _ThumbStripTile(
                                      item: _items[i],
                                      cache: widget.cache,
                                      selected: i == _index,
                                      onTap: () => _jumpTo(i),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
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

class _ThumbStripTile extends StatefulWidget {
  const _ThumbStripTile({required this.item, required this.cache, required this.selected, required this.onTap});

  final GalleryItem item;
  final MediaCache? cache;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ThumbStripTile> createState() => _ThumbStripTileState();
}

class _ThumbStripTileState extends State<_ThumbStripTile> {
  File? _file;
  bool _svgOk = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_ThumbStripTile old) {
    super.didUpdateWidget(old);
    if (old.item.attachment.id != widget.item.attachment.id ||
        old.item.thumbMediaId != widget.item.thumbMediaId ||
        old.cache != widget.cache) {
      _file = null;
      _svgOk = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final c = widget.cache;
    final a = widget.item.attachment;
    if (c == null) return;
    if (a.isVideo || widget.item.thumbMediaId != null) {
      final th = await c.getThumb(a.id, thumbMediaId: widget.item.thumbMediaId);
      if (mounted && gen == _loadGen && th != null) {
        setState(() => _file = th);
        return;
      }
    }
    if (!a.isPreviewableImage) return;
    if (a.isSvg && a.size > maxInlineSvgBytes) return;
    final f = await c.cached(a.id);
    if (f == null || !mounted || gen != _loadGen) return;
    var svgOk = false;
    if (a.isSvg) {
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
    final a = widget.item.attachment;
    final f = _file;
    Widget inner;
    if (a.isSvg && f != null && _svgOk) {
      inner = SvgPicture.file(
        f,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Center(child: Icon(iconFor(a.mime), color: Colors.white54, size: 18)),
      );
    } else if (f != null && (a.isImage || a.isVideo)) {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            f,
            fit: BoxFit.cover,
            cacheWidth: 140,
            errorBuilder: (_, _, _) => Center(child: Icon(iconFor(a.mime), color: Colors.white54, size: 18)),
          ),
          if (a.isVideo) const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18)),
        ],
      );
    } else {
      inner = Center(child: Icon(iconFor(a.mime), color: Colors.white54, size: 18));
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: widget.selected ? 50 : 44,
          height: 44,
          decoration: BoxDecoration(
            color: Colors.white10,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: widget.selected ? Colors.white : Colors.white24, width: widget.selected ? 2 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Opacity(opacity: widget.selected ? 1.0 : 0.72, child: inner),
          ),
        ),
      ),
    );
  }
}

class _Page extends StatefulWidget {
  const _Page({
    super.key,
    required this.a,
    this.thumbMediaId,
    required this.cache,
    required this.onScaleChanged,
    required this.onTap,
  });

  final Attachment a;
  final String? thumbMediaId;
  final MediaCache? cache;
  final ValueChanged<double> onScaleChanged;
  final VoidCallback onTap;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  late final AnimationController _zoomAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _matrixAnim;
  Size _viewport = Size.zero;
  TapDownDetails? _doubleTap;
  File? _file;
  File? _videoThumb;
  bool _svgOk = false;
  bool _svgTooLarge = false;
  double? _progress; // null — не качается
  bool _failed = false;
  int _loadGen = 0;
  bool _wasZoomed = false;
  bool _resettingZoom = false;
  bool _handlingScroll = false;

  bool get _supportsZoom => (widget.a.isSvg && _file != null && _svgOk) || (widget.a.isImage && _file != null);

  bool get _isZoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;

  void resetZoomImmediate() {
    if (!mounted) return;
    _zoomAnim.stop();
    _matrixAnim = null;
    _resettingZoom = true;
    _zoom.value = Matrix4.identity();
    _resettingZoom = false;
    if (_wasZoomed) {
      setState(() => _wasZoomed = false);
    }
  }

  Future<void> _setLoadedFile(File f, int gen) async {
    var svgOk = false;
    var svgTooLarge = false;
    if (widget.a.isSvg) {
      try {
        final len = await f.length();
        svgOk = len > 0 && len <= maxInlineSvgBytes;
        svgTooLarge = len > maxInlineSvgBytes;
      } catch (_) {}
    }
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _file = f;
      _svgOk = svgOk;
      _svgTooLarge = svgTooLarge;
    });
  }

  void _startInitialLoad() {
    final gen = ++_loadGen;
    // Фото и SVG качаем сразу, видео — только миниатюру (сам файл по нажатию).
    widget.cache?.cached(widget.a.id).then((f) {
      if (!mounted || gen != _loadGen) return;
      if (f != null) {
        unawaited(_setLoadedFile(f, gen));
      } else if (widget.a.isImage || (widget.a.isSvg && widget.a.size <= maxInlineSvgBytes)) {
        unawaited(_load());
      }
    });
    if (widget.a.isVideo && widget.cache != null) {
      unawaited(
        widget.cache!.getThumb(widget.a.id, thumbMediaId: widget.thumbMediaId).then((t) {
          if (mounted && gen == _loadGen && t != null) setState(() => _videoThumb = t);
        }),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      if (_resettingZoom || _handlingScroll) return;
      final scale = _zoom.value.getMaxScaleOnAxis().clamp(galleryMinScale, galleryMaxScale);
      widget.onScaleChanged(scale);
      final nowZoomed = scale > 1.01;
      if (mounted && nowZoomed != _wasZoomed) {
        setState(() => _wasZoomed = nowZoomed);
      }
    });
    _zoomAnim.addListener(() {
      if (!mounted || _matrixAnim == null) return;
      _zoom.value = _matrixAnim!.value;
    });
    _startInitialLoad();
  }

  @override
  void didUpdateWidget(_Page old) {
    super.didUpdateWidget(old);
    if (old.a.id != widget.a.id || old.thumbMediaId != widget.thumbMediaId || old.cache != widget.cache) {
      _zoomAnim.stop();
      _matrixAnim = null;
      _file = null;
      _videoThumb = null;
      _svgOk = false;
      _svgTooLarge = false;
      _progress = null;
      _failed = false;
      _wasZoomed = false;
      _resettingZoom = true;
      _zoom.value = Matrix4.identity();
      _resettingZoom = false;
      _startInitialLoad();
    }
  }

  @override
  void dispose() {
    _zoomAnim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _animateTo(Matrix4 target) {
    _zoomAnim.stop();
    _matrixAnim = Matrix4Tween(
      begin: _zoom.value.clone(),
      end: target,
    ).animate(CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic));
    _zoomAnim.forward(from: 0.0);
  }

  void zoomIn() {
    if (!_supportsZoom || _viewport.isEmpty) return;
    final targetScale = (_zoom.value.getMaxScaleOnAxis() * 1.35).clamp(galleryMinScale, galleryMaxScale);
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(zoomMatrixAt(current: _zoom.value, targetScale: targetScale, focalPoint: center, viewport: _viewport));
  }

  void zoomOut() {
    if (!_supportsZoom || _viewport.isEmpty) return;
    final targetScale = _zoom.value.getMaxScaleOnAxis() / 1.35;
    if (targetScale <= 1.05) {
      _animateTo(Matrix4.identity());
      return;
    }
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(zoomMatrixAt(current: _zoom.value, targetScale: targetScale, focalPoint: center, viewport: _viewport));
  }

  void resetZoom() {
    if (!_supportsZoom) return;
    _animateTo(Matrix4.identity());
  }

  void _toggleZoom() {
    if (!_supportsZoom) return;
    if (_zoom.value.getMaxScaleOnAxis() > 1.05) {
      _animateTo(Matrix4.identity());
      return;
    }
    final pos = _doubleTap?.localPosition ?? Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(zoomMatrixAt(current: _zoom.value, targetScale: 2.5, focalPoint: pos, viewport: _viewport));
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_supportsZoom || _viewport.isEmpty) return;
    if (event.scrollDelta.dy == 0) return;
    final box = context.findRenderObject() as RenderBox?;
    final focal = box != null ? box.globalToLocal(event.position) : event.localPosition;
    final baseMatrix = _zoom.value.clone();
    _handlingScroll = true;
    scheduleMicrotask(() {
      if (_handlingScroll) _handlingScroll = false;
    });
    GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
      _handlingScroll = false;
      if (!mounted) return;
      final scroll = ev as PointerScrollEvent;
      if (scroll.scrollDelta.dy == 0) return;
      _zoomAnim.stop();
      final factor = scroll.scrollDelta.dy < 0 ? 1.18 : (1.0 / 1.18);
      final curScale = baseMatrix.getMaxScaleOnAxis();
      final nextScale = (curScale * factor).clamp(galleryMinScale, galleryMaxScale);
      if (nextScale <= 1.03) {
        _zoom.value = Matrix4.identity();
      } else {
        _zoom.value = zoomMatrixAt(current: baseMatrix, targetScale: nextScale, focalPoint: focal, viewport: _viewport);
      }
    });
  }

  Future<File?> _load() async {
    final c = widget.cache;
    if (c == null || _progress != null) return null;
    final gen = ++_loadGen;
    setState(() {
      _progress = 0;
      _failed = false;
    });
    try {
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && gen == _loadGen && total > 0) setState(() => _progress = got / total);
        },
      );
      if (!mounted || gen != _loadGen) return null;
      await _setLoadedFile(f, gen);
      return f;
    } catch (_) {
      if (mounted && gen == _loadGen) setState(() => _failed = true);
      return null;
    } finally {
      if (mounted && gen == _loadGen) setState(() => _progress = null);
    }
  }

  Future<void> _play() async {
    final f = _file ?? await _load();
    if (f != null && mounted) await openExternally(context, widget.a, f);
  }

  Widget _buildZoomable(Size viewport, Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTap,
      onDoubleTapDown: (d) => _doubleTap = d,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        minScale: galleryMinScale,
        maxScale: galleryMaxScale,
        panEnabled: _isZoomed,
        scaleEnabled: true,
        clipBehavior: Clip.none,
        onInteractionStart: (_) => _zoomAnim.stop(),
        onInteractionEnd: (_) {
          if (_handlingScroll) return;
          final scale = _zoom.value.getMaxScaleOnAxis();
          if (scale <= 1.02) {
            _animateTo(Matrix4.identity());
          } else {
            setState(() {});
          }
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerSignal: _onPointerSignal,
          child: SizedBox.fromSize(
            size: viewport,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = _file;
    final p = _progress;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        _viewport = viewport;
        if (widget.a.isSvg && f != null && _svgOk) {
          return _buildZoomable(
            viewport,
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(12)),
              child: SvgPicture.file(
                f,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.black54, size: 48),
              ),
            ),
          );
        }
        if (widget.a.isImage && f != null) {
          return _buildZoomable(
            viewport,
            Image.file(
              f,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.white54, size: 48),
            ),
          );
        }
        const white = TextStyle(color: Colors.white70);
        final tooLargeSvg = widget.a.isSvg && f != null && _svgTooLarge;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.a.isVideo && _videoThumb != null)
                Opacity(
                  opacity: 0.45,
                  child: Image.file(
                    _videoThumb!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 72,
                      child: Material(
                        color: Colors.white12,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: tooLargeSvg
                              ? () => unawaited(openExternally(context, widget.a, f))
                              : (widget.a.isVideo ? _play : _load),
                          child: p != null
                              ? Padding(
                                  padding: const EdgeInsets.all(18),
                                  child: CircularProgressIndicator(value: p > 0 ? p : null, color: Colors.white),
                                )
                              : Icon(
                                  tooLargeSvg
                                      ? Icons.open_in_new_rounded
                                      : widget.a.isVideo
                                      ? Icons.play_arrow_rounded
                                      : (_failed ? Icons.refresh_rounded : Icons.download_rounded),
                                  color: Colors.white,
                                  size: 40,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (widget.a.name.isNotEmpty) Text(widget.a.name, style: white, textAlign: TextAlign.center),
                    Text(
                      _failed
                          ? 'Не загрузилось'
                          : tooLargeSvg
                          ? 'Векторное изображение слишком большое для предпросмотра · ${formatSize(widget.a.size)}'
                          : formatSize(widget.a.size),
                      style: white,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
