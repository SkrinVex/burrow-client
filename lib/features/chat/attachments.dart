import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api/models.dart';
import '../../core/media/media_cache.dart';
import '../media/media_gallery.dart' show openAttachmentsGallery;
import '../voice/player.dart';
import 'video_screen.dart';

String formatSize(int b) {
  if (b < 1024) return '$b Б';
  if (b < 1 << 20) return '${(b / 1024).toStringAsFixed(b < 10 << 10 ? 1 : 0)} КБ';
  if (b < 1 << 30) return '${(b / (1 << 20)).toStringAsFixed(b < 10 << 20 ? 1 : 0)} МБ';
  return '${(b / (1 << 30)).toStringAsFixed(1)} ГБ';
}

IconData iconFor(String mime) => switch (mime) {
  _ when mime.startsWith('image/') => Icons.image_rounded,
  _ when mime.startsWith('video/') => Icons.movie_rounded,
  _ when mime.startsWith('audio/') => Icons.audiotrack_rounded,
  'application/pdf' => Icons.picture_as_pdf_rounded,
  'application/zip' || 'application/x-7z-compressed' || 'application/x-rar-compressed' => Icons.folder_zip_rounded,
  _ when mime.startsWith('text/') => Icons.description_rounded,
  _ => Icons.insert_drive_file_rounded,
};

/// Картинки до этого размера качаются сами, крупнее — по нажатию.
const autoDownloadBytes = 15 << 20;

/// Максимальный размер SVG для встроенного рендера в чате (2 МБ).
const maxInlineSvgBytes = 2 << 20;

/// Вложения сообщения: фото, видео, векторные SVG, аудиоплеер, PDF и компактные файлы.
class AttachmentsView extends StatelessWidget {
  const AttachmentsView({
    super.key,
    required this.items,
    required this.cache,
    required this.maxWidth,
    this.onOpenImage,
    this.edgeToEdge = false,
    this.mediaMeta = const {},
    this.accountId,
    this.chatId,
    this.messageKey,
    this.voiceTitle = '',
    this.voiceChat = '',
    this.createdAt = 0,
    this.mine = false,
    this.foreground,
  });

  final List<Attachment> items;
  final MediaCache? cache;
  final double maxWidth;
  final bool edgeToEdge;
  final void Function(Attachment a)? onOpenImage;
  final Map<String, MediaMeta> mediaMeta;
  final String? accountId;
  final String? chatId;
  final String? messageKey;
  final String voiceTitle;
  final String voiceChat;
  final int createdAt;
  final bool mine;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    bool isInlineVisual(Attachment a) => a.isImage || a.isVideo || (a.isSvg && a.size <= maxInlineSvgBytes);
    final visuals = [
      for (final a in items)
        if (isInlineVisual(a)) a,
    ];
    final imageGallery = [
      for (final a in items)
        if (a.isPreviewableImage) a,
    ];
    final files = [
      for (final a in items)
        if (!isInlineVisual(a)) a,
    ];

    double singleHeight(Attachment a, double width) {
      final meta = mediaMeta[a.id];
      if (meta != null && meta.width > 0 && meta.height > 0) {
        final aspect = (meta.width / meta.height).clamp(0.55, 2.2);
        return (width / aspect).clamp(110.0, 260.0);
      }
      return a.isVideo ? (width * 9 / 16).clamp(130.0, 240.0) : width * 0.75;
    }

    Widget grid(BuildContext context, BoxConstraints constraints) {
      final width = constraints.constrainWidth(maxWidth);
      final gap = edgeToEdge ? 2.0 : 4.0;
      final side = ((width - gap) / 2).clamp(0.0, width);
      final single = visuals.length == 1;

      Widget tile(int index, Attachment a) {
        final fullRow = single || (edgeToEdge && visuals.length.isOdd && index == visuals.length - 1);
        final w = fullRow ? width : side;
        final h = single ? singleHeight(a, width) : side;
        final meta = mediaMeta[a.id];
        final naturalHeight = single && edgeToEdge && a.isImage;
        return SizedBox(
          key: ValueKey((a.id, index)),
          width: w,
          height: naturalHeight ? null : h,
          child: a.isVideo
              ? _VideoPreviewCard(a: a, meta: meta, cache: cache)
              : a.isSvg
              ? _SvgPreviewTile(a: a, width: w, height: h, cache: cache, gallery: imageGallery, onOpen: onOpenImage)
              : _ImageTile(
                  a: a,
                  meta: meta,
                  cache: cache,
                  gallery: imageGallery,
                  onOpen: onOpenImage,
                  edgeToEdge: edgeToEdge,
                  singleWidth: naturalHeight ? width : null,
                ),
        );
      }

      return Wrap(spacing: gap, runSpacing: gap, children: [for (final (index, a) in visuals.indexed) tile(index, a)]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (visuals.isNotEmpty) LayoutBuilder(builder: grid),
        for (final a in files)
          if (a.isAudio && accountId != null && cache != null)
            _AudioFileCard(
              a: a,
              meta: mediaMeta[a.id],
              accountId: accountId!,
              chatId: chatId ?? '',
              messageKey: '${messageKey ?? 'att'}:${a.id}',
              createdAt: createdAt,
              mine: mine,
              subtitle: voiceChat,
              foreground: foreground,
            )
          else if (a.isPdf)
            _PdfPreviewCard(a: a, cache: cache, maxWidth: maxWidth, foreground: foreground)
          else
            _FileTile(a: a, cache: cache),
      ],
    );
  }
}

class _ImageTile extends StatefulWidget {
  const _ImageTile({
    required this.a,
    required this.cache,
    required this.gallery,
    this.meta,
    this.onOpen,
    this.edgeToEdge = false,
    this.singleWidth,
  });

  final bool edgeToEdge;
  final double? singleWidth;

  final Attachment a;
  final MediaMeta? meta;
  final MediaCache? cache;
  final List<Attachment> gallery;
  final void Function(Attachment a)? onOpen;

  @override
  State<_ImageTile> createState() => _ImageTileState();
}

class _ImageTileState extends State<_ImageTile> {
  File? _file;
  File? _thumb;
  bool _loading = false;
  bool _failed = false;
  bool _decodeFailed = false;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final c = widget.cache;
    if (c == null) return;
    final f = await c.cached(widget.a.id);
    if (!mounted) return;
    if (f != null) {
      setState(() => _file = f);
    } else {
      if (widget.meta?.thumb != null) {
        final th = await c.getThumb(widget.a.id, thumbMediaId: widget.meta?.thumb);
        if (mounted && th != null) setState(() => _thumb = th);
      }
      if (widget.a.size <= autoDownloadBytes) {
        await _load();
      }
    }
  }

  Future<void> _load() async {
    final c = widget.cache;
    if (c == null || _loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      if (mounted) {
        setState(() {
          _file = f;
          _decodeFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadThumbFallback() async {
    if (_decodeFailed) return;
    _decodeFailed = true;
    final c = widget.cache;
    if (c != null && _thumb == null) {
      final th = await c.getThumb(widget.a.id, thumbMediaId: widget.meta?.thumb);
      if (mounted && th != null) {
        setState(() => _thumb = th);
        return;
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final f = _file;
    void open() {
      if (widget.onOpen != null) {
        widget.onOpen!(widget.a);
        return;
      }
      final idx = widget.gallery.indexWhere((x) => x.id == widget.a.id);
      unawaited(openAttachmentsGallery(context, items: widget.gallery, index: idx < 0 ? 0 : idx, cache: widget.cache));
    }

    if (f != null && _decodeFailed && _thumb == null) {
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => unawaited(openExternally(context, widget.a, f)),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.image_rounded),
              const SizedBox(width: 8),
              Expanded(child: Text(widget.a.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      );
    }

    final display = f != null && !_decodeFailed ? f : _thumb;
    final width = widget.singleWidth;
    final tile = ClipRRect(
      borderRadius: widget.edgeToEdge ? BorderRadius.zero : BorderRadius.circular(12),
      child: Material(
        color: t.colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: f != null ? open : _load,
          child: display != null
              ? Image.file(
                  display,
                  fit: width == null ? BoxFit.cover : BoxFit.contain,
                  cacheWidth: 900,
                  errorBuilder: (_, _, _) {
                    if (display == f && !_decodeFailed) {
                      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_loadThumbFallback()));
                    }
                    return const Center(child: Icon(Icons.broken_image_rounded));
                  },
                )
              : Center(
                  child: _loading
                      ? CircularProgressIndicator(value: _progress > 0 ? _progress : null)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_failed ? Icons.refresh_rounded : Icons.download_rounded),
                            const SizedBox(height: 4),
                            Text(_failed ? 'Не загрузилось' : formatSize(widget.a.size), style: t.textTheme.labelSmall),
                          ],
                        ),
                ),
        ),
      ),
    );
    if (width == null) return tile;

    // Резервируем место до загрузки. У старых сообщений без размеров
    // высоту задаёт сама картинка после декодирования.
    final meta = widget.meta;
    final knownSize = meta != null && meta.width > 0 && meta.height > 0;
    final height = knownSize
        ? width * meta.height / meta.width
        : display == null
        ? width * 0.75
        : null;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: 80, maxHeight: (width * 2.5).clamp(80.0, 1200.0)),
      child: SizedBox(height: height, child: tile),
    );
  }
}

class _SvgPreviewTile extends StatefulWidget {
  const _SvgPreviewTile({
    required this.a,
    required this.width,
    required this.height,
    required this.cache,
    required this.gallery,
    this.onOpen,
  });

  final Attachment a;
  final double width;
  final double height;
  final MediaCache? cache;
  final List<Attachment> gallery;
  final void Function(Attachment a)? onOpen;

  @override
  State<_SvgPreviewTile> createState() => _SvgPreviewTileState();
}

class _SvgPreviewTileState extends State<_SvgPreviewTile> {
  File? _file;
  bool _loading = false;
  bool _failed = false;
  bool _fallbackTile = false;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    if (widget.a.size > maxInlineSvgBytes) {
      _fallbackTile = true;
    } else {
      unawaited(_init());
    }
  }

  Future<void> _init() async {
    final c = widget.cache;
    if (c == null) return;
    final f = await c.cached(widget.a.id);
    if (!mounted) return;
    if (f != null) {
      await _acceptFile(f);
    } else if (widget.a.size <= maxInlineSvgBytes) {
      await _load();
    }
  }

  Future<void> _acceptFile(File f) async {
    try {
      final len = await f.length();
      if (len > maxInlineSvgBytes || len == 0) {
        if (mounted) setState(() => _fallbackTile = true);
        return;
      }
      if (mounted) setState(() => _file = f);
    } catch (_) {
      if (mounted) setState(() => _fallbackTile = true);
    }
  }

  Future<void> _load() async {
    final c = widget.cache;
    if (c == null || _loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      await _acceptFile(f);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_fallbackTile) {
      return _FileTile(a: widget.a, cache: widget.cache);
    }
    final t = Theme.of(context);
    final f = _file;
    void open() {
      if (widget.onOpen != null) {
        widget.onOpen!(widget.a);
        return;
      }
      final idx = widget.gallery.indexWhere((x) => x.id == widget.a.id);
      unawaited(openAttachmentsGallery(context, items: widget.gallery, index: idx < 0 ? 0 : idx, cache: widget.cache));
    }

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Material(
          // Светлая подложка, чтобы тёмные штрихи SVG оставались читаемыми в тёмной теме.
          color: f != null ? const Color(0xFFF5F5F5) : t.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: f != null ? open : _load,
            child: f != null
                ? Padding(
                    padding: const EdgeInsets.all(8),
                    child: SvgPicture.file(
                      f,
                      fit: BoxFit.contain,
                      placeholderBuilder: (_) => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      errorBuilder: (_, _, _) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && !_fallbackTile) setState(() => _fallbackTile = true);
                        });
                        return const SizedBox.shrink();
                      },
                    ),
                  )
                : Center(
                    child: _loading
                        ? CircularProgressIndicator(value: _progress > 0 ? _progress : null)
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_failed ? Icons.refresh_rounded : Icons.download_rounded),
                              const SizedBox(height: 4),
                              Text(
                                _failed ? 'Не загрузилось' : formatSize(widget.a.size),
                                style: t.textTheme.labelSmall,
                              ),
                            ],
                          ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _VideoPreviewCard extends StatefulWidget {
  const _VideoPreviewCard({required this.a, this.meta, required this.cache});

  final Attachment a;
  final MediaMeta? meta;
  final MediaCache? cache;

  @override
  State<_VideoPreviewCard> createState() => _VideoPreviewCardState();
}

class _VideoPreviewCardState extends State<_VideoPreviewCard> {
  File? _thumb;
  bool _haveVideo = false;
  double? _progress;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final c = widget.cache;
    if (c == null) return;
    final cached = await c.cached(widget.a.id);
    if (mounted && cached != null) setState(() => _haveVideo = true);
    final th = await c.getThumb(widget.a.id, thumbMediaId: widget.meta?.thumb);
    if (mounted && th != null) setState(() => _thumb = th);
  }

  Future<void> _tap() async {
    final c = widget.cache;
    if (c == null || _progress != null) return;
    if (_haveVideo) {
      try {
        final f = await c.get(widget.a.id);
        if (mounted) await openExternally(context, widget.a, f);
      } catch (_) {
        if (mounted) setState(() => _haveVideo = false);
      }
      return;
    }
    setState(() => _progress = 0);
    try {
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      if (mounted) {
        setState(() {
          _haveVideo = true;
          _progress = null;
        });
        await openExternally(context, widget.a, f);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _progress = null);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось скачать видео')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _progress;
    final dur = widget.meta?.duration ?? 0;
    final pill = dur > 0 ? '${formatDuration(dur)} · ${formatSize(widget.a.size)}' : formatSize(widget.a.size);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Material(
        color: const Color(0xFF1A1F26),
        child: InkWell(
          onTap: _tap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_thumb != null)
                Image.file(
                  _thumb!,
                  fit: BoxFit.cover,
                  cacheWidth: 900,
                  errorBuilder: (_, _, _) =>
                      const Center(child: Icon(Icons.movie_rounded, size: 42, color: Colors.white38)),
                )
              else
                const Center(child: Icon(Icons.movie_rounded, size: 42, color: Colors.white38)),
              Center(
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: const BoxDecoration(color: Color(0x88000000), shape: BoxShape.circle),
                  padding: p != null ? const EdgeInsets.all(12) : EdgeInsets.zero,
                  child: p != null
                      ? CircularProgressIndicator(value: p > 0 ? p : null, strokeWidth: 2.5, color: Colors.white)
                      : Icon(
                          _haveVideo ? Icons.play_arrow_rounded : Icons.download_rounded,
                          color: Colors.white,
                          size: 32,
                        ),
                ),
              ),
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    pill,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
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

class _AudioFileCard extends StatelessWidget {
  const _AudioFileCard({
    required this.a,
    this.meta,
    required this.accountId,
    required this.chatId,
    required this.messageKey,
    required this.createdAt,
    required this.mine,
    required this.subtitle,
    this.foreground,
  });

  final Attachment a;
  final MediaMeta? meta;
  final String accountId;
  final String chatId;
  final String messageKey;
  final int createdAt;
  final bool mine;
  final String subtitle;
  final Color? foreground;

  VoiceTrack get _track => VoiceTrack(
    accountId: accountId,
    chatId: chatId,
    messageKey: messageKey,
    mine: mine,
    autoAdvance: false,
    mediaId: a.id,
    createdAt: createdAt,
    durationMs: meta?.duration ?? 0,
    title: a.name.isEmpty ? 'Аудиофайл' : a.name,
    subtitle: subtitle,
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final fg = foreground ?? t.colorScheme.onSurface;
    final subColor = fg.withValues(alpha: 0.72);
    final track = _track;

    return ListenableBuilder(
      listenable: VoicePlayer.instance,
      builder: (context, _) {
        final vp = VoicePlayer.instance;
        final isMineTrack = vp.current?.same(track) ?? false;
        final isPlaying = isMineTrack && vp.playing;
        final isLoading = isMineTrack && vp.loading;
        final durMs = isMineTrack && vp.duration.inMilliseconds > 0
            ? vp.duration.inMilliseconds
            : (meta?.duration ?? 0);
        final posMs = isMineTrack ? vp.position.inMilliseconds.clamp(0, durMs > 0 ? durMs : 1) : 0;
        final progress = isMineTrack && durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 42,
                child: Material(
                  color: t.colorScheme.primary,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (isMineTrack) {
                        unawaited(vp.toggle(track));
                      } else {
                        unawaited(vp.play(track));
                      }
                    },
                    child: isLoading
                        ? Padding(
                            padding: const EdgeInsets.all(11),
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: t.colorScheme.onPrimary),
                          )
                        : Icon(
                            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: t.colorScheme.onPrimary,
                            size: 24,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      a.name.isEmpty ? 'Аудио' : a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: isMineTrack ? progress : 0,
                        minHeight: 4,
                        backgroundColor: fg.withValues(alpha: 0.2),
                        valueColor: AlwaysStoppedAnimation(t.colorScheme.primary),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          durMs > 0
                              ? '${isMineTrack ? '${formatDuration(posMs)} / ' : ''}${formatDuration(durMs)} · ${formatSize(a.size)}'
                              : formatSize(a.size),
                          style: TextStyle(
                            color: subColor,
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (isMineTrack) ...[
                          const SizedBox(width: 8),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => vp.cycleSpeed(),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              child: Text(
                                '${vp.speed == vp.speed.roundToDouble() ? vp.speed.round() : vp.speed.toString().replaceAll('.', ',')}×',
                                style: TextStyle(
                                  color: t.colorScheme.primary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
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

class _PdfPreviewCard extends StatefulWidget {
  const _PdfPreviewCard({required this.a, required this.cache, required this.maxWidth, this.foreground});

  final Attachment a;
  final MediaCache? cache;
  final double maxWidth;
  final Color? foreground;

  @override
  State<_PdfPreviewCard> createState() => _PdfPreviewCardState();
}

class _PdfPreviewCardState extends State<_PdfPreviewCard> {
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
      final f = await c.get(
        widget.a.id,
        onProgress: (got, total) {
          if (mounted && total > 0) setState(() => _progress = got / total);
        },
      );
      if (mounted) {
        setState(() => _have = true);
        await openExternally(context, widget.a, f);
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось скачать PDF')));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final fg = widget.foreground ?? t.colorScheme.onSurface;
    final p = _progress;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _tap,
      child: Container(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: fg.withValues(alpha: 0.14)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 44,
              decoration: BoxDecoration(color: const Color(0xFFD93025), borderRadius: BorderRadius.circular(8)),
              alignment: Alignment.center,
              child: p != null
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(value: p > 0 ? p : null, strokeWidth: 2.5, color: Colors.white),
                    )
                  : const Text(
                      'PDF',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.a.name.isEmpty ? 'Документ.pdf' : widget.a.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  Text(
                    p != null
                        ? '${(p * 100).round()}% · ${formatSize(widget.a.size)}'
                        : _have
                        ? 'PDF · ${formatSize(widget.a.size)} · открыть'
                        : 'PDF · ${formatSize(widget.a.size)}',
                    style: TextStyle(color: fg.withValues(alpha: 0.72), fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileTile extends StatefulWidget {
  const _FileTile({required this.a, required this.cache});

  final Attachment a;
  final MediaCache? cache;

  @override
  State<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<_FileTile> {
  double? _progress; // null — не качается
  bool _have = false;

  @override
  void initState() {
    super.initState();
    widget.cache?.cached(widget.a.id).then((f) {
      if (mounted && f != null) setState(() => _have = true);
    });
  }

  /// Как в Telegram: первое нажатие скачивает, следующее — открывает.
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
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Сплошной круг: иконка видна и в своём (цветном), и в чужом пузыре.
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: t.colorScheme.primary,
                    child: p != null
                        ? null
                        : Icon(_have ? iconFor(widget.a.mime) : Icons.download_rounded, color: t.colorScheme.onPrimary),
                  ),
                  if (p != null)
                    SizedBox.square(
                      dimension: 30,
                      child: CircularProgressIndicator(
                        value: p > 0 ? p : null,
                        strokeWidth: 3,
                        color: t.colorScheme.onPrimary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.a.name.isEmpty ? 'Файл' : widget.a.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    p != null
                        ? '${(p * 100).round()}% · ${formatSize(widget.a.size)}'
                        : _have
                        ? '${formatSize(widget.a.size)} · открыть'
                        : formatSize(widget.a.size),
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Открыть файл программой системы (видео — плеером, PDF — просмотрщиком).
Future<void> openExternally(BuildContext context, Attachment a, File f) async {
  if (a.mime.startsWith('video/') && hasVideoPlayer) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => VideoScreen(
          file: f,
          title: a.name,
          onSave: () => unawaited(saveAttachment(routeContext, a, null, file: f)),
        ),
      ),
    );
    return;
  }
  final pathBase = f.path.split(RegExp(r'[/\\]')).last;
  if (Platform.isWindows && (isUnsafeWindowsOpenFile(a.name) || isUnsafeWindowsOpenFile(pathBase))) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Этот тип файла нельзя открыть напрямую — сохраните его на диск'),
          action: SnackBarAction(
            label: 'Сохранить',
            onPressed: () {
              if (context.mounted) unawaited(saveAttachment(context, a, null, file: f));
            },
          ),
        ),
      );
    }
    return;
  }
  final target = await _prepareExternalOpenFile(a, f);
  final r = await OpenFilex.open(target.path, type: a.mime);
  if (r.type != ResultType.done && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Нет программы, чтобы открыть этот файл'),
        action: SnackBarAction(
          label: 'Сохранить',
          onPressed: () {
            if (context.mounted) unawaited(saveAttachment(context, a, null, file: f));
          },
        ),
      ),
    );
  }
}

const _unsafeWindowsExts = <String>{
  '.exe',
  '.bat',
  '.cmd',
  '.com',
  '.msi',
  '.msp',
  '.ps1',
  '.psm1',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.wsf',
  '.wsh',
  '.scr',
  '.pif',
  '.hta',
  '.lnk',
  '.url',
  '.cpl',
  '.reg',
  '.jar',
  '.msc',
  '.inf',
  '.scf',
  '.chm',
  '.iso',
  '.img',
  '.vhd',
  '.vhdx',
  '.appx',
  '.msix',
  '.dll',
  '.sys',
};

const _safeWindowsExts = <String>{
  '.pdf',
  '.svg',
  '.jpg',
  '.jpeg',
  '.png',
  '.gif',
  '.webp',
  '.bmp',
  '.ico',
  '.heic',
  '.heif',
  '.avif',
  '.mp4',
  '.mov',
  '.webm',
  '.mkv',
  '.avi',
  '.mp3',
  '.wav',
  '.ogg',
  '.m4a',
  '.flac',
  '.aac',
  '.opus',
  '.txt',
  '.log',
  '.md',
  '.csv',
  '.json',
  '.xml',
  '.yaml',
  '.yml',
  '.zip',
  '.7z',
  '.rar',
  '.tar',
  '.gz',
  '.docx',
  '.xlsx',
  '.pptx',
  '.odt',
  '.ods',
  '.rtf',
};

/// Имя вложения оканчивается на исполняемое или опасное для Windows расширение.
bool isUnsafeWindowsOpenFile(String name) {
  final clean = name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
  final dot = clean.lastIndexOf('.');
  if (dot < 0 || dot >= clean.length - 1) return false;
  return _unsafeWindowsExts.contains(clean.substring(dot).toLowerCase());
}

Future<File> _prepareExternalOpenFile(Attachment a, File f) async {
  if (!Platform.isWindows) return f;
  final m = RegExp(r'\.[A-Za-z0-9]{1,8}$').firstMatch(f.path);
  if (m != null && _safeWindowsExts.contains(m.group(0)!.toLowerCase())) return f;
  final ext = resolveOpenExtension(a.name, a.mime);
  if (ext.isEmpty) return f;
  try {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}${Platform.pathSeparator}burrow-open');
    await dir.create(recursive: true);
    final rawId = a.id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final safeId = (rawId.isEmpty || rawId.startsWith('.')) ? 'f_$rawId' : rawId;
    final out = File('${dir.path}${Platform.pathSeparator}$safeId$ext');
    final srcLen = await f.length();
    if (!await out.exists() || await out.length() != srcLen) {
      await f.copy(out.path);
    }
    return out;
  } catch (_) {
    return f;
  }
}

/// Безопасное расширение для временной копии при открытии файла на Windows.
String resolveOpenExtension(String name, String mime) {
  if (isUnsafeWindowsOpenFile(name)) return '';
  final byMime = switch (mime.toLowerCase()) {
    'application/pdf' => '.pdf',
    'image/svg+xml' => '.svg',
    'image/jpeg' => '.jpg',
    'image/png' => '.png',
    'image/gif' => '.gif',
    'image/webp' => '.webp',
    'image/bmp' || 'image/x-ms-bmp' => '.bmp',
    'video/mp4' => '.mp4',
    'video/quicktime' => '.mov',
    'video/webm' => '.webm',
    'video/x-matroska' => '.mkv',
    'audio/mpeg' => '.mp3',
    'audio/wav' || 'audio/x-wav' => '.wav',
    'audio/ogg' => '.ogg',
    'audio/mp4' || 'audio/x-m4a' => '.m4a',
    'audio/flac' => '.flac',
    'text/plain' => '.txt',
    'application/json' => '.json',
    'application/zip' => '.zip',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document' => '.docx',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' => '.xlsx',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation' => '.pptx',
    _ => '',
  };
  if (byMime.isNotEmpty) return byMime;
  final clean = name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
  final dot = clean.lastIndexOf('.');
  if (dot > 0 && dot < clean.length - 1) {
    final ext = clean.substring(dot).toLowerCase();
    if (_safeWindowsExts.contains(ext)) return ext;
  }
  return '';
}

const _mediaStoreChannel = MethodChannel('burrow/media_store');

/// Очистить имя файла для сохранения на диск и в системные коллекции.
String sanitizeSaveFileName(String rawName, {String fallback = 'file'}) {
  final clean = rawName.replaceAll(RegExp(r'[/\\\x00-\x1f\x7f:*?"<>|]'), '_').trim().replaceFirst(RegExp(r'^\.+'), '');
  return clean.isEmpty ? fallback : clean;
}

/// Подобрать свободный путь в [dirPath], добавляя суффикс `(1)`, `(2)` при совпадении имён.
String uniqueSavePath(String dirPath, String fileName, {bool Function(String path)? exists}) {
  final check = exists ?? (p) => File(p).existsSync();
  final trimmedDir = dirPath.replaceFirst(RegExp(r'[/\\]+$'), '');
  final sep = dirPath.contains('\\') && !dirPath.contains('/') ? '\\' : Platform.pathSeparator;
  final prefix = trimmedDir.isEmpty ? sep : '$trimmedDir$sep';
  final safeName = sanitizeSaveFileName(fileName);
  final dot = safeName.lastIndexOf('.');
  final hasExt = dot > 0 && dot < safeName.length - 1;
  final stem = hasExt ? safeName.substring(0, dot) : safeName;
  final ext = hasExt ? safeName.substring(dot) : '';

  var candidate = '$prefix$safeName';
  var n = 1;
  while (check(candidate)) {
    candidate = '$prefix$stem ($n)$ext';
    n++;
  }
  return candidate;
}

String _resolvedSaveName(Attachment a) {
  var name = sanitizeSaveFileName(a.name.isEmpty ? a.id : a.name);
  if (!name.contains('.')) {
    final ext = resolveOpenExtension('', a.mime);
    if (ext.isNotEmpty) name = '$name$ext';
  }
  return name;
}

/// «Сохранить как…»: файл из кеша приложения — в выбранное пользователем место.
Future<bool> saveAs(BuildContext context, Attachment a, MediaCache? cache, {File? file}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (file == null && cache == null) {
    if (messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файл')));
    }
    return false;
  }
  try {
    final f = file ?? await cache!.get(a.id);
    final name = _resolvedSaveName(a);
    final Uri? saved;
    if (FilePicker.supportsSaveFileFromStream) {
      saved = await FilePicker.saveFileFromStream(
        fileName: name,
        mimeType: a.mime,
        data: f.openRead().map(Uint8List.fromList),
      );
    } else {
      saved = await FilePicker.saveFile(fileName: name, mimeType: a.mime, bytes: await f.readAsBytes());
    }
    if (saved != null) {
      if (messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Сохранено')));
      }
      return true;
    }
    return false;
  } catch (e) {
    if (messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файл')));
    }
    return false;
  }
}

/// Сохранить вложение: на Android в галерею/Загрузки через MediaStore, на ПК — через «Сохранить как…».
Future<bool> saveAttachment(BuildContext context, Attachment a, MediaCache? cache, {File? file}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!Platform.isAndroid) {
    return saveAs(context, a, cache, file: file);
  }
  File? resolved = file;
  if (resolved == null) {
    if (cache == null) {
      if (messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файл')));
      }
      return false;
    }
    try {
      resolved = await cache.get(a.id);
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файл')));
      }
      return false;
    }
  }
  try {
    final name = _resolvedSaveName(a);
    final savedUri = await _mediaStoreChannel.invokeMethod<String>('saveToMediaStore', {
      'sourcePath': resolved.path,
      'fileName': name,
      'mimeType': a.mime,
    });
    if (savedUri != null && savedUri.isNotEmpty) {
      final isMedia = (a.isImage && !a.isSvg) || a.isVideo;
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(isMedia ? 'Сохранено в галерею' : 'Сохранено в Загрузки')));
      }
      return true;
    }
  } catch (_) {
    // На старых устройствах или при ошибке MediaStore откатываемся на диалог сохранения.
  }
  if (!context.mounted) return false;
  return saveAs(context, a, cache, file: resolved);
}

/// Пакетное сохранение вложений: на Android — в MediaStore, на ПК — в выбранную папку.
Future<int> saveAllAttachments(BuildContext context, List<Attachment> atts, MediaCache? cache) async {
  if (atts.isEmpty) return 0;
  if (atts.length == 1) {
    return await saveAttachment(context, atts.first, cache) ? 1 : 0;
  }
  final messenger = ScaffoldMessenger.of(context);
  if (cache == null) {
    if (messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файлы')));
    }
    return 0;
  }
  if (Platform.isAndroid) {
    var saved = 0;
    for (var i = 0; i < atts.length; i++) {
      if (!context.mounted) return saved;
      final a = atts[i];
      try {
        final f = await cache.get(a.id);
        final savedUri = await _mediaStoreChannel.invokeMethod<String>('saveToMediaStore', {
          'sourcePath': f.path,
          'fileName': _resolvedSaveName(a),
          'mimeType': a.mime,
        });
        if (savedUri != null && savedUri.isNotEmpty) {
          saved++;
          continue;
        }
        // На Android ниже Q откатываемся на стандартное сохранение.
        if (!context.mounted) return saved;
        if (await saveAs(context, a, cache, file: f)) saved++;
      } catch (_) {
        // Пропускаем отдельный сбой, чтобы сохранить остальные файлы пачки.
      }
    }
    final allMedia = atts.every((a) => (a.isImage && !a.isSvg) || a.isVideo);
    final msg = saved == 0
        ? 'Не удалось сохранить файлы'
        : saved < atts.length
        ? 'Сохранено $saved из ${atts.length}'
        : allMedia
        ? 'Сохранено в галерею: $saved'
        : 'Сохранено файлов: $saved';
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    }
    return saved;
  }

  try {
    final dirUri = await FilePicker.pickDirectory(dialogTitle: 'Выберите папку для сохранения');
    if (dirUri == null) return 0;
    final dirPath = dirUri.scheme == 'file' ? dirUri.toFilePath() : dirUri.path;
    if (dirPath.isEmpty || !await Directory(dirPath).exists()) {
      if (messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Не удалось открыть выбранную папку')));
      }
      return 0;
    }
    var saved = 0;
    for (final a in atts) {
      try {
        final src = await cache.get(a.id);
        final dest = uniqueSavePath(dirPath, _resolvedSaveName(a));
        await src.copy(dest);
        saved++;
      } catch (_) {
        // Ошибка одного файла не прерывает сохранение остальных.
      }
    }
    final msg = saved == 0
        ? 'Не удалось сохранить файлы'
        : saved < atts.length
        ? 'Сохранено $saved из ${atts.length}'
        : 'Сохранено файлов: $saved';
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    }
    return saved;
  } catch (_) {
    if (messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файлы')));
    }
    return 0;
  }
}

/// Пункт контекстного меню для сохранения одного или пачки вложений с превью.
class AttachmentSaveMenuSection extends StatelessWidget {
  const AttachmentSaveMenuSection({
    super.key,
    required this.attachments,
    this.mediaMeta = const {},
    required this.cache,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onSaveOne,
    required this.onSaveAll,
  });

  final List<Attachment> attachments;
  final Map<String, MediaMeta> mediaMeta;
  final MediaCache? cache;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final ValueChanged<int> onSaveOne;
  final VoidCallback onSaveAll;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    if (attachments.length == 1) {
      return ListTile(
        leading: const Icon(Icons.save_alt_rounded),
        title: const Text('Сохранить как…'),
        onTap: () => onSaveOne(0),
      );
    }
    final allImages = attachments.every((a) => a.isPreviewableImage);
    final label = allImages ? 'Сохранить фото (${attachments.length})' : 'Сохранить вложения (${attachments.length})';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.save_alt_rounded),
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: onSaveAll,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('Скачать все'),
              ),
              Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded),
            ],
          ),
          onTap: onToggleExpanded,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: expanded
              ? ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 4),
                    itemCount: attachments.length,
                    itemBuilder: (context, i) {
                      final a = attachments[i];
                      final title = a.isPreviewableImage
                          ? 'Фото ${i + 1}'
                          : (a.name.isNotEmpty ? a.name : 'Файл ${i + 1}');
                      final subtitle = a.isPreviewableImage && a.name.isNotEmpty
                          ? '${a.name} · ${formatSize(a.size)}'
                          : formatSize(a.size);
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => onSaveOne(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          child: Row(
                            children: [
                              _SaveAttachmentThumb(attachment: a, thumbMediaId: mediaMeta[a.id]?.thumb, cache: cache),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.download_rounded, size: 20),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _SaveAttachmentThumb extends StatefulWidget {
  const _SaveAttachmentThumb({required this.attachment, this.thumbMediaId, required this.cache});

  final Attachment attachment;
  final String? thumbMediaId;
  final MediaCache? cache;

  @override
  State<_SaveAttachmentThumb> createState() => _SaveAttachmentThumbState();
}

class _SaveAttachmentThumbState extends State<_SaveAttachmentThumb> {
  File? _file;
  bool _svgOk = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_SaveAttachmentThumb old) {
    super.didUpdateWidget(old);
    if (old.attachment.id != widget.attachment.id ||
        old.thumbMediaId != widget.thumbMediaId ||
        old.cache != widget.cache) {
      _file = null;
      _svgOk = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final c = widget.cache;
    final a = widget.attachment;
    if (c == null) return;
    if (a.isVideo) {
      final th = await c.getThumb(a.id, thumbMediaId: widget.thumbMediaId);
      if (mounted && gen == _loadGen && th != null) setState(() => _file = th);
      return;
    }
    if (!a.isPreviewableImage) return;
    if (a.isSvg && a.size > maxInlineSvgBytes) return;
    var f = await c.cached(a.id);
    if (f == null && a.size <= autoDownloadBytes) {
      try {
        f = await c.get(a.id);
      } catch (_) {}
    }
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
    final t = Theme.of(context);
    final f = _file;
    Widget inner;
    if (widget.attachment.isSvg && f != null && _svgOk) {
      inner = SvgPicture.file(
        f,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Center(child: Icon(iconFor(widget.attachment.mime), size: 22)),
      );
    } else if (f != null && (widget.attachment.isImage || widget.attachment.isVideo)) {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            f,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            cacheWidth: 120,
            errorBuilder: (_, _, _) => Icon(iconFor(widget.attachment.mime), size: 22),
          ),
          if (widget.attachment.isVideo)
            const ColoredBox(
              color: Color(0x4D000000),
              child: Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20)),
            ),
        ],
      );
    } else {
      inner = Center(child: Icon(iconFor(widget.attachment.mime), size: 22));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(width: 44, height: 44, color: t.colorScheme.surfaceContainerHighest, child: inner),
    );
  }
}

/// Полноэкранный просмотр одного фото через общую галерею.
void openViewer(BuildContext context, Attachment a, File f, MediaCache? cache) =>
    unawaited(openAttachmentsGallery(context, items: [a], index: 0, cache: cache));
