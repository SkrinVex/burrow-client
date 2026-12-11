import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';

/// Системное «Поделиться» есть на Android, Windows и macOS; на Linux share_plus
/// умеет только письмо, там хватает «Скопировать» и «Сохранить».
bool get canSystemShare => Platform.isAndroid || Platform.isIOS || Platform.isWindows || Platform.isMacOS;

/// Поделиться ссылкой на профиль, публичный чат или приглашение: QR-код, адрес,
/// «Скопировать», «Поделиться» и «Сохранить QR».
/// [avatar] — аватарка рядом с названием на карточке, [subtitle] — @адрес или подпись.
Future<void> showShareLinkSheet(
  BuildContext context, {
  required String url,
  required String title,
  String? subtitle,
  Widget? avatar,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => ShareLinkSheet(url: url, title: title, subtitle: subtitle ?? '', avatar: avatar),
);

class ShareLinkSheet extends StatefulWidget {
  const ShareLinkSheet({super.key, required this.url, required this.title, this.subtitle = '', this.avatar});

  final String url;
  final String title;
  final String subtitle;
  final Widget? avatar;

  @override
  State<ShareLinkSheet> createState() => _ShareLinkSheetState();
}

class _ShareLinkSheetState extends State<ShareLinkSheet> {
  final _card = GlobalKey();
  bool _busy = false;

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    if (mounted) _snack('Ссылка скопирована');
  }

  Future<void> _shareLink() => SharePlus.instance.share(ShareParams(text: widget.url, subject: widget.title));

  /// Карточка картинкой PNG в тройном разрешении — чтобы печатать и показывать с экрана.
  Future<Uint8List?> _png() async {
    final boundary = _card.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  String get _fileName {
    final base = widget.title.replaceAll(RegExp(r'[^\p{L}\p{N}_\-]+', unicode: true), '-');
    final short = base.length > 40 ? base.substring(0, 40) : base;
    return 'burrow-qr-${short.isEmpty ? 'link' : short}.png';
  }

  Future<void> _withPng(Future<void> Function(Uint8List png) f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await _png();
      if (png != null) await f(png);
    } catch (e) {
      debugPrint('qr: $e');
      if (mounted) _snack('Не получилось сохранить картинку');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Сохранить: системное окно «Сохранить как» (на Android — выбор папки).
  Future<void> _saveQr() => _withPng((png) async {
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Сохранить QR-код',
      fileName: _fileName,
      bytes: png,
      mimeType: 'image/png',
    );
    if (saved != null && mounted) _snack('QR-код сохранён');
  });

  /// Поделиться картинкой QR (вместе со ссылкой текстом).
  Future<void> _shareQr() => _withPng((png) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$_fileName');
    await file.writeAsBytes(png);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: widget.url,
        subject: widget.title,
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 300),
                    child: RepaintBoundary(
                      key: _card,
                      child: BrandedQrCard(
                        url: widget.url,
                        title: widget.title,
                        subtitle: widget.subtitle,
                        avatar: widget.avatar,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Material(
                  color: t.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(Radii.field),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Icon(Icons.link_rounded, color: t.colorScheme.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SelectableText(
                            widget.url,
                            minLines: 1,
                            maxLines: 3,
                            style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _Action(icon: Icons.copy_rounded, label: 'Скопировать', onTap: _copy),
                    if (canSystemShare) _Action(icon: Icons.share_rounded, label: 'Поделиться', onTap: _shareLink),
                    _Action(icon: Icons.download_rounded, label: 'Сохранить QR', onTap: _busy ? null : _saveQr),
                    if (canSystemShare)
                      _Action(icon: Icons.qr_code_2_rounded, label: 'Отправить QR', onTap: _busy ? null : _shareQr),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final color = onTap == null ? t.disabledColor : t.colorScheme.primary;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: t.colorScheme.primary.withValues(alpha: 0.14),
                child: Icon(icon, color: color),
              ),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, maxLines: 1, style: t.textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// Фирменный QR: светлая карточка, скруглённые точки в оранжевом «Норы», логотип в центре,
/// под кодом — имя и @адрес. Карточка всегда светлая: тёмный код на светлом фоне читает любой сканер.
class BrandedQrCard extends StatelessWidget {
  const BrandedQrCard({super.key, required this.url, required this.title, this.subtitle = '', this.avatar});

  final String url;
  final String title;
  final String subtitle;
  final Widget? avatar;

  // Тёмные оттенки оранжевого: на белом их контраст достаточен для камер.
  static const _modules = Color(0xFFB8470B);
  static const _eyes = Color(0xFFE8620F);
  static const _ink = Color(0xFF1F1A16);
  static const _muted = Color(0xFF6B6058);

  @override
  Widget build(BuildContext context) {
    final caption = Column(
      crossAxisAlignment: avatar == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          textAlign: avatar == null ? TextAlign.center : TextAlign.start,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800, height: 1.2),
        ),
        if (subtitle.isNotEmpty)
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFF1E6), Colors.white],
          stops: [0, 0.45],
        ),
        border: Border.all(color: const Color(0xFFFFD2B0), width: 1.5),
      ),
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              alignment: Alignment.center,
              children: [
                QrImageView(
                  data: url,
                  padding: EdgeInsets.zero,
                  // Высокая коррекция ошибок: логотип в центре закрывает часть кода.
                  errorCorrectionLevel: QrErrorCorrectLevel.H,
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.circle, color: _eyes),
                  dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.circle, color: _modules),
                ),
                FractionallySizedBox(
                  widthFactor: 0.22,
                  heightFactor: 0.22,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6)],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.asset('assets/brand/icon-256.png', fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (avatar == null)
            caption
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(dimension: 40, child: FittedBox(child: avatar)),
                const SizedBox(width: 12),
                Flexible(child: caption),
              ],
            ),
          const SizedBox(height: 10),
          const Text(
            'BURROW',
            style: TextStyle(color: _eyes, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 2),
          ),
        ],
      ),
    );
  }
}
