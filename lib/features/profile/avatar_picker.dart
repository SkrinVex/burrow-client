import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';

/// Сторона готовой аватарки: хватает и для профиля во весь экран, а весит ~50 КБ.
const avatarSide = 512;

/// Выбрать картинку, обрезать по кругу, сжать и загрузить. Возвращает media_id
/// или null, если пользователь передумал.
Future<String?> pickAvatar(BuildContext context, ApiClient api) async {
  final List<PlatformFile> picked;
  try {
    picked = await FilePicker.pickFiles(type: FileType.image);
  } catch (e) {
    debugPrint('avatar picker: $e');
    return null;
  }
  if (picked.isEmpty || !context.mounted) return null;
  final pf = picked.first;
  final tmp = await getTemporaryDirectory();
  var path = pf.path;
  if (path == null) {
    path = '${tmp.path}/avatar-src-${DateTime.now().microsecondsSinceEpoch}';
    await pf.xFile.saveTo(path);
  }
  final bytes = await File(path).readAsBytes();
  if (!context.mounted) return null;
  final jpeg = await Navigator.of(context)
      .push<Uint8List>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => AvatarCropScreen(bytes: bytes)));
  if (jpeg == null) return null;
  final out = File('${tmp.path}/avatar-${DateTime.now().microsecondsSinceEpoch}.jpg');
  await out.writeAsBytes(jpeg, flush: true);
  try {
    final a = await api.upload(out, name: 'avatar.jpg', mime: 'image/jpeg');
    return a.id;
  } finally {
    await out.delete().catchError((_) => out);
  }
}

/// Обрезка: картинку двигают и увеличивают под круглой рамкой.
class AvatarCropScreen extends StatefulWidget {
  const AvatarCropScreen({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  final _ctl = TransformationController();
  Size? _image; // размер картинки в пикселях
  double? _centeredFor; // для какой рамки уже выставили картинку по центру
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    decodeImageFromList(widget.bytes).then(
      (im) {
        if (mounted) setState(() => _image = Size(im.width.toDouble(), im.height.toDouble()));
        im.dispose();
      },
      onError: (Object _) {
        if (mounted) setState(() => _error = 'Не удалось открыть картинку');
      },
    );
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  /// Картинка вписана так, чтобы короткая сторона закрывала рамку целиком.
  double _fit(double side) => side / (_image!.width < _image!.height ? _image!.width : _image!.height);

  Future<void> _done(double side) async {
    final im = _image!;
    final base = _fit(side);
    final m = _ctl.value;
    final scale = m.getMaxScaleOnAxis() * base;
    final t = m.getTranslation();
    // Рамка — квадрат (0,0)-(side,side) в координатах вьюпорта. Переводим в пиксели картинки.
    final x = (-t.x) / scale;
    final y = (-t.y) / scale;
    final w = side / scale;
    setState(() => _busy = true);
    // В изолят — только данные: замыкание не должно захватить State.
    final bytes = widget.bytes;
    final cx = x.round(), cy = y.round(), cw = w.round().clamp(1, im.width.round());
    final out = await Isolate.run(() => _crop(bytes, cx, cy, cw, im));
    if (!mounted) return;
    if (out == null) {
      setState(() {
        _busy = false;
        _error = 'Не удалось обработать картинку';
      });
      return;
    }
    Navigator.of(context).pop(out);
  }

  static Uint8List? _crop(Uint8List bytes, int x, int y, int w, Size size) {
    final src = img.decodeImage(bytes);
    if (src == null) return null;
    final im = img.bakeOrientation(src)..exif = img.ExifData();
    final cx = x.clamp(0, im.width - 1);
    final cy = y.clamp(0, im.height - 1);
    final cw = w.clamp(1, im.width - cx).clamp(1, im.height - cy);
    var out = img.copyCrop(im, x: cx, y: cy, width: cw, height: cw);
    if (cw > avatarSide) {
      out = img.copyResize(out, width: avatarSide, height: avatarSide, interpolation: img.Interpolation.average);
    }
    if (out.hasAlpha) {
      final bg = img.Image(width: out.width, height: out.height)..clear(img.ColorRgb8(255, 255, 255));
      out = img.compositeImage(bg, out);
    }
    return Uint8List.fromList(img.encodeJpg(out, quality: 85));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Аватарка')),
      body: _error != null
          ? Center(
              child: Text(_error!, style: const TextStyle(color: Colors.white)),
            )
          : _image == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, c) {
                final side = (c.maxWidth < c.maxHeight - 120 ? c.maxWidth : c.maxHeight - 120) - 48;
                final base = _fit(side);
                if (_centeredFor != side) {
                  _centeredFor = side;
                  _ctl.value = Matrix4.translationValues(
                    -(_image!.width * base - side) / 2,
                    -(_image!.height * base - side) / 2,
                    0,
                  );
                }
                return Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: SizedBox(
                          width: side,
                          height: side,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              InteractiveViewer(
                                transformationController: _ctl,
                                constrained: false,
                                clipBehavior: Clip.none,
                                minScale: 1,
                                maxScale: 8,
                                boundaryMargin: EdgeInsets.zero,
                                child: Image.memory(
                                  widget.bytes,
                                  width: _image!.width * base,
                                  height: _image!.height * base,
                                  fit: BoxFit.fill,
                                ),
                              ),
                              const IgnorePointer(child: _RingMask()),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text('Двигайте и увеличивайте', style: TextStyle(color: Colors.white70)),
                          ),
                          FilledButton(
                            onPressed: _busy ? null : () => _done(side),
                            child: _busy
                                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Text('Готово'),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

/// Затемнение вокруг круга: видно, что попадёт в аватарку.
class _RingMask extends StatelessWidget {
  const _RingMask();

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.infinite, painter: _MaskPainter());
}

class _MaskPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(0, 0, size.width, size.height);
    final outer = Path()..addRect(r.inflate(2000));
    final hole = Path()..addOval(r);
    canvas.drawPath(
      Path.combine(PathOperation.difference, outer, hole),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );
    canvas.drawOval(
      r,
      Paint()
        ..color = Colors.white70
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_MaskPainter old) => false;
}

/// Понятный текст ошибки загрузки аватарки.
String avatarError(Object e) => e is ApiException ? e.message : 'Не удалось загрузить аватарку';
