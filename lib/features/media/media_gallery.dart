import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/media/media_cache.dart';
import '../chat/attachments.dart' show formatSize, maxInlineSvgBytes, openExternally, saveAs;

/// Элемент галереи: вложение и необязательный контекст сообщения.
class GalleryItem {
  const GalleryItem({required this.attachment, this.message, this.caption = '', this.createdAt, this.thumbMediaId});

  factory GalleryItem.fromShared(SharedItem item) => GalleryItem(
    attachment: item.attachment!,
    message: item.message,
    caption: item.content?.text ?? '',
    createdAt: item.message.createdAt,
    thumbMediaId: item.content?.thumbnail ?? item.content?.mediaMeta[item.attachment!.id]?.thumb,
  );

  final Attachment attachment;
  final MessageRow? message;
  final String caption;
  final int? createdAt;
  final String? thumbMediaId;
}

/// Полноэкранный просмотр всех фото и видео чата: листание вбок, масштаб жестами.
/// [loadMore] догружает более старые, когда долистали до конца.
Future<void> openGallery(
  BuildContext context, {
  required List<SharedItem> items,
  required int index,
  required MediaCache? cache,
  Future<List<SharedItem>> Function()? loadMore,
  void Function(MessageRow m)? onShowInChat,
}) => _pushGallery(
  context,
  items: [for (final item in items) GalleryItem.fromShared(item)],
  index: index,
  cache: cache,
  loadMore: loadMore == null ? null : () async => [for (final item in await loadMore()) GalleryItem.fromShared(item)],
  onShowInChat: onShowInChat,
);

/// Полноэкранный просмотр списка вложений без контекста сообщений.
Future<void> openAttachmentsGallery(
  BuildContext context, {
  required List<Attachment> items,
  required int index,
  required MediaCache? cache,
}) => _pushGallery(
  context,
  items: [for (final a in items) GalleryItem(attachment: a)],
  index: index,
  cache: cache,
);

Future<void> _pushGallery(
  BuildContext context, {
  required List<GalleryItem> items,
  required int index,
  required MediaCache? cache,
  Future<List<GalleryItem>> Function()? loadMore,
  void Function(MessageRow m)? onShowInChat,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (_, _, _) =>
        _GalleryView(items: items, index: index, cache: cache, loadMore: loadMore, onShowInChat: onShowInChat),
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
  });

  final List<SharedItem> items;
  final int index;
  final MediaCache? cache;
  final Future<List<SharedItem>> Function()? loadMore;
  final void Function(MessageRow m)? onShowInChat;

  @override
  Widget build(BuildContext context) => _GalleryView(
    items: [for (final item in items) GalleryItem.fromShared(item)],
    index: index,
    cache: cache,
    loadMore: loadMore == null
        ? null
        : () async => [for (final item in await loadMore!()) GalleryItem.fromShared(item)],
    onShowInChat: onShowInChat,
  );
}

class _GalleryView extends StatefulWidget {
  const _GalleryView({required this.items, required this.index, required this.cache, this.loadMore, this.onShowInChat});

  final List<GalleryItem> items;
  final int index;
  final MediaCache? cache;
  final Future<List<GalleryItem>> Function()? loadMore;
  final void Function(MessageRow m)? onShowInChat;

  @override
  State<_GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<_GalleryView> {
  late final List<GalleryItem> _items = [...widget.items];
  late final PageController _pages = PageController(initialPage: widget.index);
  late int _index = widget.index;
  bool _zoomed = false; // пока фото увеличено, листать нельзя — двигается само фото
  bool _loading = false;
  bool _end = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final item = _items[_index];
    final a = item.attachment;
    final caption = item.caption.trim();
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final count = _end || widget.loadMore == null ? '${_index + 1} из ${_items.length}' : '${_index + 1}';
    final sub = item.createdAt != null
        ? DateFormat('d MMMM y, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(item.createdAt!))
        : a.name;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(count, style: const TextStyle(fontSize: 16)),
                if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12, color: Colors.white70)),
              ],
            ),
            actions: [
              if (widget.onShowInChat != null && item.message != null)
                IconButton(
                  tooltip: 'Показать в чате',
                  onPressed: () => widget.onShowInChat!(item.message!),
                  icon: const Icon(Icons.chat_outlined),
                ),
              IconButton(
                tooltip: 'Сохранить',
                onPressed: () => saveAs(context, a, widget.cache),
                icon: const Icon(Icons.download_rounded),
              ),
            ],
          ),
          body: Stack(
            children: [
              PageView.builder(
                controller: _pages,
                physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                itemCount: _items.length,
                onPageChanged: (i) {
                  setState(() {
                    _index = i;
                    _zoomed = false;
                  });
                  if (i >= _items.length - 5) unawaited(_more());
                },
                itemBuilder: (_, i) => _Page(
                  key: ValueKey('${_items[i].message?.clientMsgId ?? i}/${_items[i].attachment.id}'),
                  a: _items[i].attachment,
                  thumbMediaId: _items[i].thumbMediaId,
                  cache: widget.cache,
                  onZoom: (z) {
                    if (i == _index && z != _zoomed) setState(() => _zoomed = z);
                  },
                ),
              ),
              if (wide && !_zoomed && _index > 0)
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
              if (wide && !_zoomed && _index < _items.length - 1)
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
              if (caption.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      color: Colors.black54,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      child: SafeArea(
                        top: false,
                        child: Text(
                          caption,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 14),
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

class _Page extends StatefulWidget {
  const _Page({super.key, required this.a, this.thumbMediaId, required this.cache, required this.onZoom});

  final Attachment a;
  final String? thumbMediaId;
  final MediaCache? cache;
  final ValueChanged<bool> onZoom;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _zoom = TransformationController();
  TapDownDetails? _doubleTap;
  File? _file;
  File? _videoThumb;
  bool _svgOk = false;
  bool _svgTooLarge = false;
  double? _progress; // null — не качается
  bool _failed = false;
  int _loadGen = 0;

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
    _zoom.addListener(() => widget.onZoom(_zoom.value.getMaxScaleOnAxis() > 1.01));
    _startInitialLoad();
  }

  @override
  void didUpdateWidget(_Page old) {
    super.didUpdateWidget(old);
    if (old.a.id != widget.a.id || old.thumbMediaId != widget.thumbMediaId || old.cache != widget.cache) {
      _file = null;
      _videoThumb = null;
      _svgOk = false;
      _svgTooLarge = false;
      _progress = null;
      _failed = false;
      _zoom.value = Matrix4.identity();
      _startInitialLoad();
    }
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    if (_zoom.value.getMaxScaleOnAxis() > 1.05) {
      _zoom.value = Matrix4.identity();
      return;
    }
    final pos = _doubleTap?.localPosition;
    if (pos == null) return;
    const factor = 2.5;
    _zoom.value = Matrix4.diagonal3Values(factor, factor, 1)
      ..setTranslationRaw(-pos.dx * (factor - 1), -pos.dy * (factor - 1), 0);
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

  @override
  Widget build(BuildContext context) {
    final f = _file;
    final p = _progress;
    if (widget.a.isSvg && f != null && _svgOk) {
      return GestureDetector(
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _toggleZoom,
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: 6,
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(12)),
              child: SvgPicture.file(
                f,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.black54, size: 48),
              ),
            ),
          ),
        ),
      );
    }
    if (widget.a.isImage && f != null) {
      return GestureDetector(
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _toggleZoom,
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: 6,
          child: Center(
            child: Image.file(
              f,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.white54, size: 48),
            ),
          ),
        ),
      );
    }
    const white = TextStyle(color: Colors.white70);
    final tooLargeSvg = widget.a.isSvg && f != null && _svgTooLarge;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.a.isVideo && _videoThumb != null)
          Opacity(
            opacity: 0.45,
            child: Image.file(_videoThumb!, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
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
    );
  }
}
