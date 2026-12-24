import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/media/media_cache.dart';
import '../../core/media/clipboard_files.dart';
import '../chat/attachments.dart'
    show formatSize, iconFor, maxInlineSvgBytes, openExternally, saveAllAttachments, saveAttachment;

Future<void> copyPhoto(BuildContext context, Attachment photo, MediaCache? cache) async {
  var copied = false;
  try {
    if (cache != null && photo.isImage) {
      final file = await cache.get(photo.id);
      if (!context.mounted) return;
      copied = await ClipboardFiles.writeImage(file, photo.mime);
    }
  } catch (_) {
    // Ошибка загрузки, декодирования или доступа к буферу.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(copied ? 'Фото скопировано' : 'Не удалось скопировать фото')));
}

/// Минимальный и максимальный масштаб просмотра изображений в галерее.
const double galleryMinScale = 1.0;
const double galleryMaxScale = 6.0;
const double galleryMinElasticScale = 0.45;
const double galleryMaxElasticScale = 7.5;

/// Применяет мягкое «резиновое» сопротивление при выходе щипка за пределы [galleryMinScale..galleryMaxScale].
double rubberBandScale(double rawScale) {
  if (rawScale < galleryMinScale) {
    return (galleryMinScale - (galleryMinScale - rawScale) * 0.65).clamp(galleryMinElasticScale, galleryMinScale);
  }
  if (rawScale > galleryMaxScale) {
    return (galleryMaxScale + (rawScale - galleryMaxScale) * 0.35).clamp(galleryMaxScale, galleryMaxElasticScale);
  }
  return rawScale;
}

({double minX, double maxX, double minY, double maxY}) _translationBounds(
  double scale,
  Size viewport, {
  Size? imageSize,
}) {
  if (viewport.width <= 0 || viewport.height <= 0 || scale <= 1.0) {
    return (minX: 0.0, maxX: 0.0, minY: 0.0, maxY: 0.0);
  }
  final Size fitted;
  if (imageSize != null && imageSize.width > 0 && imageSize.height > 0) {
    fitted = applyBoxFit(BoxFit.contain, imageSize, viewport).destination;
  } else {
    fitted = viewport;
  }
  final left0 = (viewport.width - fitted.width) / 2.0;
  final top0 = (viewport.height - fitted.height) / 2.0;

  final double minX;
  final double maxX;
  if (fitted.width * scale <= viewport.width) {
    final centeredX = viewport.width * (1.0 - scale) / 2.0;
    minX = centeredX;
    maxX = centeredX;
  } else {
    minX = viewport.width - (left0 + fitted.width) * scale;
    maxX = -left0 * scale;
  }

  final double minY;
  final double maxY;
  if (fitted.height * scale <= viewport.height) {
    final centeredY = viewport.height * (1.0 - scale) / 2.0;
    minY = centeredY;
    maxY = centeredY;
  } else {
    minY = viewport.height - (top0 + fitted.height) * scale;
    maxY = -top0 * scale;
  }

  return (minX: minX, maxX: maxX, minY: minY, maxY: maxY);
}

/// Возвращает фактический 2D-масштаб матрицы без влияния единичной оси Z.
double zoomScaleOf(Matrix4 matrix) {
  final s = matrix.storage;
  final sx = math.sqrt(s[0] * s[0] + s[1] * s[1]);
  final sy = math.sqrt(s[4] * s[4] + s[5] * s[5]);
  return math.max(sx, sy);
}

/// Ограничивает матрицу трансформации, не позволяя увеличенному кадру уйти за пределы [viewport].
Matrix4 clampZoomMatrix(Matrix4 matrix, Size viewport, {Size? imageSize}) {
  final scale = zoomScaleOf(matrix).clamp(galleryMinScale, galleryMaxScale);
  if (scale <= 1.001 || viewport.width <= 0 || viewport.height <= 0) {
    return Matrix4.identity();
  }
  final tr = matrix.getTranslation();
  final b = _translationBounds(scale, viewport, imageSize: imageSize);
  final tx = tr.x.clamp(b.minX, b.maxX);
  final ty = tr.y.clamp(b.minY, b.maxY);
  return Matrix4.diagonal3Values(scale, scale, 1.0)..setTranslationRaw(tx, ty, 0.0);
}

/// Строит матрицу масштабирования к [targetScale] с сохранением точки [focalPoint] под курсором/пальцем.
Matrix4 zoomMatrixAt({
  required Matrix4 current,
  required double targetScale,
  required Offset focalPoint,
  required Size viewport,
  Size? imageSize,
}) {
  final nextScale = targetScale.clamp(galleryMinScale, galleryMaxScale);
  if (nextScale <= 1.001 || viewport.width <= 0 || viewport.height <= 0) {
    return Matrix4.identity();
  }
  final curScale = zoomScaleOf(current).clamp(galleryMinElasticScale, galleryMaxElasticScale);
  final tr = current.getTranslation();
  final sceneX = (focalPoint.dx - tr.x) / curScale;
  final sceneY = (focalPoint.dy - tr.y) / curScale;
  final tx = focalPoint.dx - sceneX * nextScale;
  final ty = focalPoint.dy - sceneY * nextScale;
  return clampZoomMatrix(
    Matrix4.diagonal3Values(nextScale, nextScale, 1.0)..setTranslationRaw(tx, ty, 0.0),
    viewport,
    imageSize: imageSize,
  );
}

/// Строит матрицу для активного щипка, допуская эластичное отдаление ниже 1.0× и перелёт выше maxScale.
Matrix4 elasticZoomMatrix({
  required double scale,
  required Offset sceneFocal,
  required Offset screenFocal,
  required Size viewport,
  Size? imageSize,
}) {
  final s = scale.clamp(galleryMinElasticScale, galleryMaxElasticScale);
  if (viewport.width <= 0 || viewport.height <= 0) {
    return Matrix4.identity();
  }
  final rawTx = screenFocal.dx - sceneFocal.dx * s;
  final rawTy = screenFocal.dy - sceneFocal.dy * s;
  if (s < galleryMinScale) {
    final centerX = viewport.width * (1.0 - s) / 2.0;
    final centerY = viewport.height * (1.0 - s) / 2.0;
    final blendedX = (rawTx * 0.85 + centerX * 0.15).clamp(
      centerX - viewport.width * 0.25,
      centerX + viewport.width * 0.25,
    );
    final blendedY = (rawTy * 0.85 + centerY * 0.15).clamp(
      centerY - viewport.height * 0.25,
      centerY + viewport.height * 0.25,
    );
    return Matrix4.diagonal3Values(s, s, 1.0)..setTranslationRaw(blendedX, blendedY, 0.0);
  }
  if (s <= 1.001) return Matrix4.identity();
  final b = _translationBounds(s, viewport, imageSize: imageSize);
  final tx = rawTx.clamp(b.minX, b.maxX);
  final ty = rawTy.clamp(b.minY, b.maxY);
  return Matrix4.diagonal3Values(s, s, 1.0)..setTranslationRaw(tx, ty, 0.0);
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
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push(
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
}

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
  bool _zoomed = false; // при масштабе != 1.0 горизонтальное листание отключено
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

  /// Индексы фотографий, относящихся к тому же сообщению-альбому (как лента миниатюр в Telegram).
  List<int> _albumIndicesFor(GalleryItem item) {
    final mid = item.message?.clientMsgId;
    if (mid != null) {
      return [
        for (var i = 0; i < _items.length; i++)
          if (_items[i].message?.clientMsgId == mid) i,
      ];
    }
    if (item.message == null && _items.length > 1) {
      return [for (var i = 0; i < _items.length; i++) i];
    }
    return const [];
  }

  void _scrollThumbIntoView(int pageIndex, {bool jump = false}) {
    if (!mounted || !_thumbsScroll.hasClients || pageIndex < 0 || pageIndex >= _items.length) return;
    final albumIndices = _albumIndicesFor(_items[pageIndex]);
    if (albumIndices.length <= 1) return;
    final pos = albumIndices.indexOf(pageIndex);
    if (pos < 0) return;
    const itemExtent = 52.0;
    final viewport = _thumbsScroll.position.viewportDimension;
    final maxScroll = _thumbsScroll.position.maxScrollExtent;
    final target = (pos * itemExtent - (viewport - itemExtent) / 2).clamp(0.0, maxScroll);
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

  void _onVerticalDragDelta(double dy) {
    if (_zoomed || _activePointers.length > 1) return;
    _dragResetAnim.stop();
    setState(() {
      _verticalDragging = true;
      _dragDy = (_dragDy + dy).clamp(-420.0, 420.0);
    });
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

  void _onVerticalDragEnd(double velocityY) {
    if (!_verticalDragging && _dragDy == 0.0) return;
    if (_dragDy.abs() > 110 || velocityY.abs() > 750) {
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
    final albumIndices = _albumIndicesFor(item);
    final showThumbs = albumIndices.length > 1;
    final caption = item.caption.trim();
    final mqSize = MediaQuery.sizeOf(context);
    final width = mqSize.width;
    final wide = width >= 600;
    final isDesktop = Platform.isLinux || Platform.isWindows || Platform.isMacOS;
    final count = _end || widget.loadMore == null ? '${_index + 1} из ${_items.length}' : '${_index + 1}';

    final pad = MediaQuery.paddingOf(context);
    final viewPad = MediaQuery.viewPaddingOf(context);
    final topInset = pad.top;
    final bottomInset = math.max(pad.bottom, viewPad.bottom);
    final leftInset = math.max(pad.left, viewPad.left);
    final rightInset = math.max(pad.right, viewPad.right);
    final safeContentPadding = EdgeInsets.fromLTRB(leftInset, topInset, rightInset, bottomInset);

    final timeText = item.createdAt != null
        ? DateFormat('d MMMM y, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(item.createdAt!))
        : a.name;
    final sender = item.senderName?.trim() ?? '';
    final sub = sender.isNotEmpty && timeText.isNotEmpty ? '$sender · $timeText' : timeText;

    final showChrome = _chrome && !_verticalDragging && _dragDy.abs() < 8;
    final dragProgress = (_dragDy.abs() / 320.0).clamp(0.0, 1.0);
    final bgOpacity = (1.0 - dragProgress * 0.65).clamp(0.2, 1.0);
    final dragScale = 1.0 - dragProgress * 0.12;
    final swipePhysics = (_items.length == 1 || _zoomed || _activePointers.length >= 2 || _verticalDragging)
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

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
      child: CallbackShortcuts(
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
            resizeToAvoidBottomInset: false,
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
                          contentPadding: safeContentPadding,
                          onTap: () => setState(() => _chrome = !_chrome),
                          onScaleChanged: (s) {
                            if (i != _index) return;
                            final settled = (s - 1.0).abs() < 0.001;
                            final norm = settled ? 1.0 : s;
                            final zoomed = (norm - 1.0).abs() > 0.01;
                            final pctChanged = (norm * 100).round() != (_scale * 100).round();
                            if (zoomed != _zoomed || pctChanged || (settled && _scale != 1.0)) {
                              setState(() {
                                _zoomed = zoomed;
                                _scale = norm;
                              });
                            }
                          },
                          onVerticalDragUpdate: _onVerticalDragDelta,
                          onVerticalDragEnd: _onVerticalDragEnd,
                          onVerticalDragCancel: _resetDrag,
                        ),
                      ),
                    ),
                  ),
                ),
                if (wide && showChrome && !_zoomed && _index > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: leftInset + 12),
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
                      padding: EdgeInsets.only(right: rightInset + 12),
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
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(leftInset + 4, topInset + 6, rightInset + 6, 12),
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
                              ] else if (a.isPreviewableImage && (_scale - 1.0).abs() > 0.03) ...[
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
                              if (a.isImage)
                                IconButton(
                                  tooltip: 'Копировать фото',
                                  style: compactStyle,
                                  onPressed: () => copyPhoto(context, a, widget.cache),
                                  icon: const Icon(Icons.copy_rounded, color: Colors.white, size: 21),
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
                if (caption.isNotEmpty || showThumbs)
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
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(leftInset, 0, rightInset, bottomInset + 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (caption.isNotEmpty)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => setState(() => _captionExpanded = !_captionExpanded),
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(16, 14, 16, showThumbs ? 6 : 14),
                                      child: Text(
                                        caption,
                                        maxLines: _captionExpanded ? 12 : 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Colors.white, fontSize: 14),
                                      ),
                                    ),
                                  ),
                                if (showThumbs)
                                  SizedBox(
                                    height: 58,
                                    child: Center(
                                      child: ListView.builder(
                                        controller: _thumbsScroll,
                                        scrollDirection: Axis.horizontal,
                                        shrinkWrap: true,
                                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                                        itemCount: albumIndices.length,
                                        itemBuilder: (_, j) {
                                          final targetIdx = albumIndices[j];
                                          return _ThumbStripTile(
                                            item: _items[targetIdx],
                                            cache: widget.cache,
                                            selected: targetIdx == _index,
                                            onTap: () => _jumpTo(targetIdx),
                                          );
                                        },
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
    File? f;
    try {
      if (a.isVideo) {
        f = await c.getThumb(a.id, thumbMediaId: widget.item.thumbMediaId);
      } else {
        f = await c.cached(a.id);
        if (f == null && (a.isImage || (a.isSvg && a.size <= maxInlineSvgBytes))) {
          f = await c.get(a.id);
        }
      }
    } catch (_) {}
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

enum _GestureMode { none, zoomPan, verticalDismiss }

/// Распознаватель жестов без конфликта с PageView: немедленно забирает щипок от 2 пальцев,
/// панорамирует при увеличении до края картинки и отдаёт вертикальный свайп для закрытия на 1.0×.
class _GalleryScaleGestureRecognizer extends ScaleGestureRecognizer {
  _GalleryScaleGestureRecognizer({
    required this.isZoomed,
    required this.supportsZoom,
    required this.canPanHorizontally,
  });

  final bool Function() isZoomed;
  final bool Function() supportsZoom;
  final bool Function(double dx) canPanHorizontally;

  final Map<int, Offset> _pointers = {};
  Offset? _initialPos;
  bool _decided = false;

  // Flutter завершает сегмент масштабирования при каждой смене числа
  // пальцев. Скорость последнего пальца после щипка не является свайпом.
  bool hadMultiplePointers = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    hadMultiplePointers = _pointers.isNotEmpty;
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 1) {
      _initialPos = event.position;
      _decided = false;
    }
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerDownEvent) {
      _pointers[event.pointer] = event.position;
      if (_pointers.length == 1) {
        _initialPos = event.position;
        _decided = false;
      }
    } else if (event is PointerMoveEvent) {
      _pointers[event.pointer] = event.position;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointers.remove(event.pointer);
      if (_pointers.isEmpty) {
        _initialPos = null;
        _decided = false;
      }
    }

    super.handleEvent(event);

    if (_pointers.isEmpty || _decided) return;

    if (_pointers.length >= 2) {
      if (supportsZoom()) {
        _decided = true;
        resolve(GestureDisposition.accepted);
      }
      return;
    }

    if (event is PointerMoveEvent && _pointers.length == 1 && _initialPos != null) {
      final delta = event.position - _initialPos!;
      if (delta.distance < 8.0) return;
      final dx = delta.dx;
      final dy = delta.dy;
      if (isZoomed()) {
        if (dx.abs() > dy.abs() * 1.15 && !canPanHorizontally(dx)) {
          _decided = true;
          resolve(GestureDisposition.rejected);
        } else {
          _decided = true;
          resolve(GestureDisposition.accepted);
        }
      } else {
        if (dy.abs() > dx.abs() * 1.15) {
          _decided = true;
          resolve(GestureDisposition.accepted);
        } else if (dx.abs() >= dy.abs() * 1.15) {
          _decided = true;
          resolve(GestureDisposition.rejected);
        }
      }
    }
  }

  @override
  void acceptGesture(int pointer) {
    _decided = true;
    super.acceptGesture(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.isEmpty) {
      _initialPos = null;
      _decided = false;
    }
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointers.clear();
    _initialPos = null;
    _decided = false;
    super.didStopTrackingLastPointer(pointer);
  }
}

class _Page extends StatefulWidget {
  const _Page({
    super.key,
    required this.a,
    this.thumbMediaId,
    required this.cache,
    required this.contentPadding,
    required this.onScaleChanged,
    required this.onTap,
    required this.onVerticalDragUpdate,
    required this.onVerticalDragEnd,
    required this.onVerticalDragCancel,
  });

  final Attachment a;
  final String? thumbMediaId;
  final MediaCache? cache;
  final EdgeInsets contentPadding;
  final ValueChanged<double> onScaleChanged;
  final VoidCallback onTap;
  final ValueChanged<double> onVerticalDragUpdate;
  final ValueChanged<double> onVerticalDragEnd;
  final VoidCallback onVerticalDragCancel;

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
  Size? _imageSize;
  ImageStream? _imgStream;
  ImageStreamListener? _imgListener;
  TapDownDetails? _doubleTap;
  File? _file;
  File? _videoThumb;
  bool _svgOk = false;
  bool _svgTooLarge = false;
  double? _progress; // null — не качается
  bool _failed = false;
  int _loadGen = 0;
  bool _resettingZoom = false;

  double _startScale = 1.0;
  Offset _startTr = Offset.zero;
  Offset _startSceneFocal = Offset.zero;
  _GestureMode _gestureMode = _GestureMode.none;
  int _lastPointerCount = 0;

  bool get _supportsZoom => (widget.a.isSvg && _file != null && _svgOk) || (widget.a.isImage && _file != null);

  bool get _isZoomed => (zoomScaleOf(_zoom.value) - 1.0).abs() > 0.01;

  void _clearImageStream() {
    final s = _imgStream;
    final l = _imgListener;
    _imgStream = null;
    _imgListener = null;
    if (s != null && l != null) s.removeListener(l);
  }

  void _resolveImageSize(File f) {
    _clearImageStream();
    if (!widget.a.isImage) return;
    final stream = FileImage(f).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (mounted) {
          setState(() {
            _imageSize = Size(info.image.width.toDouble(), info.image.height.toDouble());
          });
        }
        if (identical(_imgStream, stream)) {
          _imgStream = null;
          _imgListener = null;
        }
        stream.removeListener(listener);
      },
      onError: (_, _) {
        if (identical(_imgStream, stream)) {
          _imgStream = null;
          _imgListener = null;
        }
        stream.removeListener(listener);
      },
    );
    _imgStream = stream;
    _imgListener = listener;
    stream.addListener(listener);
  }

  bool _canPanHorizontally(double dx) {
    final s = zoomScaleOf(_zoom.value);
    if (s < 0.99) return true;
    if (s <= 1.01 || _viewport.isEmpty) return false;
    final tr = _zoom.value.getTranslation();
    final b = _translationBounds(s, _viewport, imageSize: _imageSize);
    if (b.maxX - b.minX < 2.0) return false;
    return dx > 0 ? tr.x < b.maxX - 1.5 : tr.x > b.minX + 1.5;
  }

  void resetZoomImmediate() {
    if (!mounted) return;
    _zoomAnim.stop();
    _matrixAnim = null;
    _gestureMode = _GestureMode.none;
    _resettingZoom = true;
    _zoom.value = Matrix4.identity();
    _resettingZoom = false;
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
    if (widget.a.isImage) _resolveImageSize(f);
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
      if (_resettingZoom) return;
      final scale = zoomScaleOf(_zoom.value).clamp(galleryMinElasticScale, galleryMaxElasticScale);
      widget.onScaleChanged(scale);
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
      _clearImageStream();
      _zoomAnim.stop();
      _matrixAnim = null;
      _gestureMode = _GestureMode.none;
      _imageSize = null;
      _file = null;
      _videoThumb = null;
      _svgOk = false;
      _svgTooLarge = false;
      _progress = null;
      _failed = false;
      _resettingZoom = true;
      _zoom.value = Matrix4.identity();
      _resettingZoom = false;
      _startInitialLoad();
    }
  }

  @override
  void dispose() {
    _clearImageStream();
    _zoomAnim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _animateTo(
    Matrix4 target, {
    Duration duration = const Duration(milliseconds: 220),
    Curve curve = Curves.easeOutCubic,
  }) {
    _zoomAnim.stop();
    _zoomAnim.duration = duration;
    _matrixAnim = Matrix4Tween(
      begin: _zoom.value.clone(),
      end: target,
    ).animate(CurvedAnimation(parent: _zoomAnim, curve: curve));
    _zoomAnim.forward(from: 0.0);
  }

  void zoomIn() {
    if (!_supportsZoom || _viewport.isEmpty) return;
    final targetScale = (zoomScaleOf(_zoom.value) * 1.35).clamp(galleryMinScale, galleryMaxScale);
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(
      zoomMatrixAt(
        current: _zoom.value,
        targetScale: targetScale,
        focalPoint: center,
        viewport: _viewport,
        imageSize: _imageSize,
      ),
    );
  }

  void zoomOut() {
    if (!_supportsZoom || _viewport.isEmpty) return;
    final targetScale = zoomScaleOf(_zoom.value) / 1.35;
    if (targetScale <= 1.05) {
      _animateTo(Matrix4.identity());
      return;
    }
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(
      zoomMatrixAt(
        current: _zoom.value,
        targetScale: targetScale,
        focalPoint: center,
        viewport: _viewport,
        imageSize: _imageSize,
      ),
    );
  }

  void resetZoom() {
    if (!_supportsZoom) return;
    _animateTo(Matrix4.identity());
  }

  void _toggleZoom() {
    if (!_supportsZoom) return;
    if (zoomScaleOf(_zoom.value) > 1.05) {
      _animateTo(Matrix4.identity());
      return;
    }
    final pos = _doubleTap?.localPosition ?? Offset(_viewport.width / 2, _viewport.height / 2);
    _animateTo(
      zoomMatrixAt(current: _zoom.value, targetScale: 2.5, focalPoint: pos, viewport: _viewport, imageSize: _imageSize),
    );
  }

  void _onScaleStart(ScaleStartDetails d) {
    _zoomAnim.stop();
    _captureScaleAnchor(d.localFocalPoint);
    _lastPointerCount = d.pointerCount;
    final curScale = zoomScaleOf(_zoom.value);
    _gestureMode = ((d.pointerCount >= 2 || (curScale - 1.0).abs() > 0.01) && _supportsZoom)
        ? _GestureMode.zoomPan
        : _GestureMode.none;
  }

  void _captureScaleAnchor(Offset localFocalPoint) {
    _startScale = zoomScaleOf(_zoom.value);
    final tr = _zoom.value.getTranslation();
    _startTr = Offset(tr.x, tr.y);
    _startSceneFocal = _startScale > 0 ? (localFocalPoint - _startTr) / _startScale : localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2 && _supportsZoom) {
      if (_gestureMode == _GestureMode.verticalDismiss) {
        widget.onVerticalDragCancel();
      }
      if (_gestureMode != _GestureMode.zoomPan || _lastPointerCount != d.pointerCount) {
        _captureScaleAnchor(d.localFocalPoint);
      }
      _gestureMode = _GestureMode.zoomPan;
      _lastPointerCount = d.pointerCount;
      final nextScale = rubberBandScale(_startScale * d.scale);
      _zoom.value = elasticZoomMatrix(
        scale: nextScale,
        sceneFocal: _startSceneFocal,
        screenFocal: d.localFocalPoint,
        viewport: _viewport,
        imageSize: _imageSize,
      );
      return;
    }
    _lastPointerCount = d.pointerCount;

    if (_gestureMode == _GestureMode.zoomPan && _supportsZoom) {
      if ((d.scale - 1.0).abs() > 0.001) {
        final nextScale = rubberBandScale(_startScale * d.scale);
        _zoom.value = elasticZoomMatrix(
          scale: nextScale,
          sceneFocal: _startSceneFocal,
          screenFocal: d.localFocalPoint,
          viewport: _viewport,
          imageSize: _imageSize,
        );
      } else {
        final s = zoomScaleOf(_zoom.value);
        final tr = _zoom.value.getTranslation();
        final next = Matrix4.diagonal3Values(s, s, 1.0)
          ..setTranslationRaw(tr.x + d.focalPointDelta.dx, tr.y + d.focalPointDelta.dy, 0.0);
        _zoom.value = s < galleryMinScale ? next : clampZoomMatrix(next, _viewport, imageSize: _imageSize);
      }
      return;
    }

    if (d.focalPointDelta.dy != 0) {
      if (_gestureMode == _GestureMode.none) {
        _gestureMode = _GestureMode.verticalDismiss;
      }
      if (_gestureMode == _GestureMode.verticalDismiss) {
        widget.onVerticalDragUpdate(d.focalPointDelta.dy);
      }
    }
  }

  void _onScaleEnd(ScaleEndDetails d, {required bool afterPinch}) {
    final mode = _gestureMode;
    _gestureMode = _GestureMode.none;
    _lastPointerCount = 0;

    if (mode == _GestureMode.verticalDismiss) {
      widget.onVerticalDragEnd(d.velocity.pixelsPerSecond.dy);
      return;
    }

    final s = zoomScaleOf(_zoom.value);
    if (s < 1.02) {
      if ((s - 1.0).abs() > 0.001) {
        _animateTo(Matrix4.identity(), duration: const Duration(milliseconds: 240));
      } else {
        _zoom.value = Matrix4.identity();
      }
      return;
    }
    if (s > galleryMaxScale) {
      final center = Offset(_viewport.width / 2, _viewport.height / 2);
      _animateTo(
        zoomMatrixAt(
          current: _zoom.value,
          targetScale: galleryMaxScale,
          focalPoint: center,
          viewport: _viewport,
          imageSize: _imageSize,
        ),
        duration: const Duration(milliseconds: 240),
      );
      return;
    }
    if (!afterPinch && mode == _GestureMode.zoomPan && d.velocity.pixelsPerSecond.distance > 120) {
      final tr = _zoom.value.getTranslation();
      final glide = Offset(tr.x, tr.y) + d.velocity.pixelsPerSecond * 0.14;
      final target = clampZoomMatrix(
        Matrix4.diagonal3Values(s, s, 1.0)..setTranslationRaw(glide.dx, glide.dy, 0.0),
        _viewport,
        imageSize: _imageSize,
      );
      _animateTo(target, duration: const Duration(milliseconds: 240), curve: Curves.decelerate);
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!_supportsZoom || _viewport.isEmpty) return;
    if (event is PointerScaleEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
        if (!mounted) return;
        final ps = ev as PointerScaleEvent;
        _zoomAnim.stop();
        final focal = ps.localPosition;
        final curScale = zoomScaleOf(_zoom.value);
        final nextScale = (curScale * ps.scale).clamp(galleryMinScale, galleryMaxScale);
        if (nextScale <= 1.03) {
          _zoom.value = Matrix4.identity();
        } else {
          _zoom.value = zoomMatrixAt(
            current: _zoom.value,
            targetScale: nextScale,
            focalPoint: focal,
            viewport: _viewport,
            imageSize: _imageSize,
          );
        }
      });
      return;
    }
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
      if (!mounted) return;
      final scroll = ev as PointerScrollEvent;
      if (scroll.scrollDelta.dy == 0) return;
      _zoomAnim.stop();
      final focal = scroll.localPosition;
      final factor = scroll.scrollDelta.dy < 0 ? 1.18 : (1.0 / 1.18);
      final curScale = zoomScaleOf(_zoom.value);
      final nextScale = (curScale * factor).clamp(galleryMinScale, galleryMaxScale);
      if (nextScale <= 1.03) {
        _zoom.value = Matrix4.identity();
      } else {
        _zoom.value = zoomMatrixAt(
          current: _zoom.value,
          targetScale: nextScale,
          focalPoint: focal,
          viewport: _viewport,
          imageSize: _imageSize,
        );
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

  Widget _buildInteractiveSurface(Widget child, {required bool zoomable, Size? viewport}) {
    final gestures = <Type, GestureRecognizerFactory>{
      _GalleryScaleGestureRecognizer: GestureRecognizerFactoryWithHandlers<_GalleryScaleGestureRecognizer>(
        () => _GalleryScaleGestureRecognizer(
          isZoomed: () => _isZoomed,
          supportsZoom: () => _supportsZoom,
          canPanHorizontally: _canPanHorizontally,
        ),
        (r) {
          r
            ..onStart = _onScaleStart
            ..onUpdate = _onScaleUpdate
            ..onEnd = (d) => _onScaleEnd(d, afterPinch: r.hadMultiplePointers);
        },
      ),
      TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
        () => TapGestureRecognizer(),
        (r) => r.onTap = widget.onTap,
      ),
      if (zoomable)
        DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
          () => DoubleTapGestureRecognizer(),
          (r) {
            r
              ..onDoubleTapDown = ((d) => _doubleTap = d)
              ..onDoubleTap = _toggleZoom;
          },
        ),
    };

    final inner = zoomable && viewport != null
        ? ValueListenableBuilder<Matrix4>(
            valueListenable: _zoom,
            builder: (_, matrix, body) => Transform(transform: matrix, child: body),
            child: SizedBox.fromSize(
              size: viewport,
              child: Center(child: child),
            ),
          )
        : child;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: _onPointerSignal,
      child: RawGestureDetector(behavior: HitTestBehavior.translucent, gestures: gestures, child: inner),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = _file;
    final p = _progress;
    return Padding(
      padding: widget.contentPadding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.biggest;
          _viewport = viewport;
          if (widget.a.isSvg && f != null && _svgOk) {
            return _buildInteractiveSurface(
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(12)),
                child: SvgPicture.file(
                  f,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.black54, size: 48),
                ),
              ),
              zoomable: true,
              viewport: viewport,
            );
          }
          if (widget.a.isImage && f != null) {
            return _buildInteractiveSurface(
              Image.file(
                f,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.white54, size: 48),
              ),
              zoomable: true,
              viewport: viewport,
            );
          }
          const white = TextStyle(color: Colors.white70);
          final tooLargeSvg = widget.a.isSvg && f != null && _svgTooLarge;
          return _buildInteractiveSurface(
            Stack(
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
            zoomable: false,
          );
        },
      ),
    );
  }
}
