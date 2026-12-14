import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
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

    double singleHeight(Attachment a) {
      final meta = mediaMeta[a.id];
      if (meta != null && meta.width > 0 && meta.height > 0) {
        final aspect = (meta.width / meta.height).clamp(0.55, 2.2);
        return (maxWidth / aspect).clamp(110.0, 260.0);
      }
      return a.isVideo ? (maxWidth * 9 / 16).clamp(130.0, 240.0) : maxWidth * 0.75;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (visuals.isNotEmpty)
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final a in visuals)
                Builder(
                  builder: (_) {
                    final w = visuals.length == 1 ? maxWidth : (maxWidth - 4) / 2;
                    final h = visuals.length == 1 ? singleHeight(a) : (maxWidth - 4) / 2;
                    final meta = mediaMeta[a.id];
                    if (a.isVideo) {
                      return SizedBox(
                        width: w,
                        height: h,
                        child: _VideoPreviewCard(a: a, meta: meta, cache: cache),
                      );
                    }
                    if (a.isSvg) {
                      return ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: w, maxHeight: h),
                        child: _SvgPreviewTile(
                          a: a,
                          width: w,
                          height: h,
                          cache: cache,
                          gallery: imageGallery,
                          onOpen: onOpenImage,
                        ),
                      );
                    }
                    return SizedBox(
                      width: w,
                      height: h,
                      child: _ImageTile(a: a, meta: meta, cache: cache, gallery: imageGallery, onOpen: onOpenImage),
                    );
                  },
                ),
            ],
          ),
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
  const _ImageTile({required this.a, required this.cache, required this.gallery, this.meta, this.onOpen});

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
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Material(
        color: t.colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: f != null ? open : _load,
          child: display != null
              ? Image.file(
                  display,
                  fit: BoxFit.cover,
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
        builder: (_) => VideoScreen(file: f, title: a.name),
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
            onPressed: () => saveAs(context, a, null, file: f),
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
          onPressed: () => saveAs(context, a, null, file: f),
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

/// «Сохранить как…»: файл из кеша приложения — в выбранное пользователем место.
Future<void> saveAs(BuildContext context, Attachment a, MediaCache? cache, {File? file}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final f = file ?? await cache!.get(a.id);
    final clean = a.name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
    final name = clean.isEmpty || clean.startsWith('.') ? 'file$clean' : clean;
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
    if (saved != null) messenger.showSnackBar(const SnackBar(content: Text('Сохранено')));
  } catch (e) {
    messenger.showSnackBar(const SnackBar(content: Text('Не удалось сохранить файл')));
  }
}

/// Полноэкранный просмотр одного фото через общую галерею.
void openViewer(BuildContext context, Attachment a, File f, MediaCache? cache) =>
    unawaited(openAttachmentsGallery(context, items: [a], index: 0, cache: cache));
