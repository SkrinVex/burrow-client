import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/db/shared_media.dart';
import '../../core/media/media_cache.dart';
import '../chat/attachments.dart';

/// Полноэкранный просмотр всех фото и видео чата: листание вбок, масштаб жестами.
/// [loadMore] догружает более старые, когда долистали до конца.
Future<void> openGallery(
  BuildContext context, {
  required List<SharedItem> items,
  required int index,
  required MediaCache? cache,
  Future<List<SharedItem>> Function()? loadMore,
  void Function(MessageRow m)? onShowInChat,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (_, _, _) =>
        MediaGallery(items: items, index: index, cache: cache, loadMore: loadMore, onShowInChat: onShowInChat),
    transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
  ),
);

class MediaGallery extends StatefulWidget {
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
  State<MediaGallery> createState() => _MediaGalleryState();
}

class _MediaGalleryState extends State<MediaGallery> {
  late final List<SharedItem> _items = [...widget.items];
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
    final a = item.attachment!;
    final when = DateTime.fromMillisecondsSinceEpoch(item.message.createdAt);
    // Список идёт от новых к старым: «вправо» — к более старым, как в ленте снизу вверх.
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
                Text(
                  _end || widget.loadMore == null ? '${_index + 1} из ${_items.length}' : '${_index + 1}',
                  style: const TextStyle(fontSize: 16),
                ),
                Text(
                  DateFormat('d MMMM y, HH:mm', 'ru').format(when),
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
            ),
            actions: [
              if (widget.onShowInChat != null)
                IconButton(
                  tooltip: 'Показать в чате',
                  onPressed: () => widget.onShowInChat!(item.message),
                  icon: const Icon(Icons.chat_outlined),
                ),
              IconButton(
                tooltip: 'Сохранить',
                onPressed: () => saveAs(context, a, widget.cache),
                icon: const Icon(Icons.download_rounded),
              ),
            ],
          ),
          body: PageView.builder(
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
              key: ValueKey('${_items[i].message.clientMsgId}/${_items[i].attachment!.id}'),
              a: _items[i].attachment!,
              cache: widget.cache,
              onZoom: (z) {
                if (z != _zoomed) setState(() => _zoomed = z);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Page extends StatefulWidget {
  const _Page({super.key, required this.a, required this.cache, required this.onZoom});

  final Attachment a;
  final MediaCache? cache;
  final ValueChanged<bool> onZoom;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _zoom = TransformationController();
  File? _file;
  double? _progress; // null — не качается
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() => widget.onZoom(_zoom.value.getMaxScaleOnAxis() > 1.01));
    // Фото качаем сразу (его и открыли посмотреть), видео — только по нажатию.
    widget.cache?.cached(widget.a.id).then((f) {
      if (!mounted) return;
      if (f != null) {
        setState(() => _file = f);
      } else if (widget.a.isImage) {
        unawaited(_load());
      }
    });
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<File?> _load() async {
    final c = widget.cache;
    if (c == null || _progress != null) return null;
    setState(() {
      _progress = 0;
      _failed = false;
    });
    try {
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      if (mounted) setState(() => _file = f);
      return f;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return null;
    } finally {
      if (mounted) setState(() => _progress = null);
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
    if (widget.a.isImage && f != null) {
      return InteractiveViewer(
        transformationController: _zoom,
        maxScale: 6,
        child: Center(
          child: Image.file(
            f,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded, color: Colors.white54, size: 48),
          ),
        ),
      );
    }
    const white = TextStyle(color: Colors.white70);
    return Center(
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
                onTap: widget.a.isVideo ? _play : _load,
                child: p != null
                    ? Padding(
                        padding: const EdgeInsets.all(18),
                        child: CircularProgressIndicator(value: p > 0 ? p : null, color: Colors.white),
                      )
                    : Icon(
                        widget.a.isVideo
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
          Text(_failed ? 'Не загрузилось' : formatSize(widget.a.size), style: white),
        ],
      ),
    );
  }
}
