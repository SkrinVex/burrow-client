import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api/models.dart';
import '../../core/links/idn.dart';
import '../../core/links/link_previewer.dart';
import '../../core/links/og_parser.dart';
import '../../core/media/media_cache.dart';
import 'message_text.dart';

/// Карточка ссылки под текстом сообщения, как в Telegram: полоска акцента слева,
/// сайт, жирный заголовок, описание в три строки. Широкая картинка — сверху,
/// маленькая или квадратная — миниатюрой справа; у роликов — большая картинка со значком «play».
class LinkPreviewCard extends StatefulWidget {
  const LinkPreviewCard({
    super.key,
    required this.preview,
    required this.accent,
    required this.fg,
    required this.maxWidth,
    this.cache,
    this.mine = false,
  });

  final LinkPreview preview;
  final Color accent;
  final Color fg;
  final double maxWidth;
  final MediaCache? cache;
  final bool mine;

  @override
  State<LinkPreviewCard> createState() => _LinkPreviewCardState();
}

class _LinkPreviewCardState extends State<LinkPreviewCard> {
  File? _file;
  Size? _size; // настоящий размер картинки: от него зависит, сверху она или справа

  bool get _video {
    final u = Uri.tryParse(widget.preview.url);
    return u != null && youtubeId(u) != null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(LinkPreviewCard old) {
    super.didUpdateWidget(old);
    if (old.preview.image != widget.preview.image) {
      _file = null;
      _size = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final id = widget.preview.image;
    final c = widget.cache;
    if (id == null || c == null) return;
    try {
      final f = await c.cached(id) ?? await c.get(id);
      if (!mounted || widget.preview.image != id) return;
      final img = FileImage(f);
      final stream = img.resolve(createLocalImageConfiguration(context));
      late final ImageStreamListener l;
      l = ImageStreamListener((info, _) {
        stream.removeListener(l);
        if (!mounted) return;
        setState(() {
          _file = f;
          _size = Size(info.image.width.toDouble(), info.image.height.toDouble());
        });
      }, onError: (_, _) => stream.removeListener(l));
      stream.addListener(l);
    } catch (_) {
      // Картинка не скачалась — карточка остаётся без неё.
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    final accent = widget.accent;
    final size = _size;
    final big = _file != null && size != null && (_video || (size.width >= 400 && size.width / size.height >= 1.25));
    final thumb = _file != null && size != null && !big;
    final texts = <Widget>[
      if (p.siteName.isNotEmpty)
        Text(
          p.siteName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13),
        ),
      if (p.title.isNotEmpty)
        Text(
          p.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: widget.fg, fontWeight: FontWeight.w700, fontSize: 14, height: 1.3),
        ),
      if (p.description.isNotEmpty)
        Text(
          p.description,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: widget.fg.withValues(alpha: 0.85), fontSize: 13.5, height: 1.3),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Material(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => openLink(context, p.url, trusted: widget.mine),
            child: Container(
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: accent, width: 3)),
              ),
              padding: const EdgeInsets.fromLTRB(9, 6, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (big) ...[_bigImage(size), const SizedBox(height: 6)],
                  if (thumb)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: texts,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(_file!, width: 56, height: 56, fit: BoxFit.cover, cacheWidth: 168),
                        ),
                      ],
                    )
                  else
                    ...texts,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bigImage(Size size) {
    final ratio = (size.width / size.height).clamp(1.0, 2.2);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: widget.maxWidth - 20,
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.file(_file!, fit: BoxFit.cover, cacheWidth: 800),
              if (_video)
                Center(
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Превью ссылки над полем ввода: что уйдёт вместе с сообщением. × — отправить без него.
class ComposerLinkPreview extends StatelessWidget {
  const ComposerLinkPreview({super.key, required this.url, this.preview, required this.onClose});

  final String url;

  /// null — ещё грузится.
  final LinkPreviewDraft? preview;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final accent = context.burrow.link;
    final p = preview;
    final host = Uri.tryParse(url)?.host ?? '';
    final head = p == null
        ? 'Загрузка превью…'
        : (p.title.isNotEmpty ? p.title : (p.siteName.isNotEmpty ? p.siteName : displayHost(host)));
    final sub = p == null ? displayHost(host) : (p.description.isNotEmpty ? p.description : url);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 0),
      child: Row(
        children: [
          Icon(Icons.link_rounded, color: accent),
          const SizedBox(width: 12),
          Container(
            width: 3,
            height: 36,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          if (p?.image != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(p!.image!, width: 36, height: 36, fit: BoxFit.cover, cacheWidth: 108),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  head,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(tooltip: 'Без превью', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
        ],
      ),
    );
  }
}
