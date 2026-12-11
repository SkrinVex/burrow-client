import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/api/models.dart';
import '../../core/media/media_cache.dart';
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

/// Вложения сообщения: фото — превью, остальное — плашки файлов.
class AttachmentsView extends StatelessWidget {
  const AttachmentsView({super.key, required this.items, required this.cache, required this.maxWidth});

  final List<Attachment> items;
  final MediaCache? cache;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final images = [
      for (final a in items)
        if (a.isImage) a,
    ];
    final files = [
      for (final a in items)
        if (!a.isImage) a,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (images.isNotEmpty)
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final a in images)
                SizedBox(
                  width: images.length == 1 ? maxWidth : (maxWidth - 4) / 2,
                  height: images.length == 1 ? maxWidth * 0.75 : (maxWidth - 4) / 2,
                  child: _ImageTile(a: a, cache: cache, gallery: images),
                ),
            ],
          ),
        for (final a in files) _FileTile(a: a, cache: cache),
      ],
    );
  }
}

class _ImageTile extends StatefulWidget {
  const _ImageTile({required this.a, required this.cache, required this.gallery});

  final Attachment a;
  final MediaCache? cache;
  final List<Attachment> gallery;

  @override
  State<_ImageTile> createState() => _ImageTileState();
}

class _ImageTileState extends State<_ImageTile> {
  File? _file;
  bool _loading = false;
  bool _failed = false;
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
    } else if (widget.a.size <= autoDownloadBytes) {
      await _load();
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
      if (mounted) setState(() => _file = f);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final f = _file;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Material(
        color: t.colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: f != null ? () => openViewer(context, widget.a, f, widget.cache) : _load,
          child: f != null
              ? Image.file(
                  f,
                  fit: BoxFit.cover,
                  cacheWidth: 900,
                  errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_rounded)),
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
  final r = await OpenFilex.open(f.path, type: a.mime);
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

/// Полноэкранный просмотр фото: масштаб жестами, сохранение.
void openViewer(BuildContext context, Attachment a, File f, MediaCache? cache) {
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (context, _, _) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
          actions: [
            IconButton(
              tooltip: 'Сохранить',
              onPressed: () => saveAs(context, a, cache, file: f),
              icon: const Icon(Icons.download_rounded),
            ),
          ],
        ),
        body: InteractiveViewer(
          maxScale: 6,
          child: Center(child: Image.file(f, fit: BoxFit.contain)),
        ),
      ),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}
