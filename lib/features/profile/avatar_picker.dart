import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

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

/// Есть фото — спросить, заменить его или удалить: true — удалить, false — выбрать новое,
/// null — передумали. Фото нет — сразу false.
Future<bool?> askAvatarAction(BuildContext context, {required bool hasPhoto}) async {
  if (!hasPhoto) return false;
  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_outlined),
            title: const Text('Выбрать фото'),
            onTap: () => Navigator.pop(context, false),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
            title: Text('Удалить фото', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ),
  );
}

/// Значок камеры в углу аватарки, которую можно сменить.
class AvatarEditBadge extends StatelessWidget {
  const AvatarEditBadge({super.key, this.radius = 18});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: radius,
      backgroundColor: s.primary,
      child: Icon(Icons.photo_camera_rounded, size: radius, color: s.onPrimary),
    );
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
  Size? _image; // размер превью в пикселях
  ui.Image? _preview; // уменьшенная копия для экрана (поворот из EXIF уже учтён)
  double _ratio = 1; // во сколько раз оригинал больше превью
  double? _centeredFor; // для какой рамки уже выставили картинку по центру
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Длинная сторона превью: фото с камеры на 50–200 Мп целиком в память не тащим.
  static const _previewSide = 2048;

  /// Раскодировать системным декодером сразу в нужном размере: быстро и без
  /// гигабайтов памяти (раньше фото разбиралось на Dart и грузилось минуту).
  static Future<ui.Image> _decode(Uint8List bytes, int maxSide) async {
    final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buf,
      getTargetSize: (w, h) {
        final long = w > h ? w : h;
        if (long <= maxSide) return ui.TargetImageSize(width: w, height: h);
        final k = maxSide / long;
        return ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
      },
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _load() async {
    try {
      final buf = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
      final d = await ui.ImageDescriptor.encoded(buf);
      final fullLong = d.width > d.height ? d.width : d.height;
      d.dispose();
      buf.dispose();
      final im = await _decode(widget.bytes, _previewSide);
      if (!mounted) {
        im.dispose();
        return;
      }
      final long = im.width > im.height ? im.width : im.height;
      setState(() {
        _preview = im;
        _ratio = fullLong / long;
        _image = Size(im.width.toDouble(), im.height.toDouble());
      });
    } catch (e) {
      debugPrint('avatar decode: $e');
      if (mounted) setState(() => _error = 'Не удалось открыть картинку');
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    _preview?.dispose();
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
    final w = (side / scale).clamp(1.0, im.width < im.height ? im.width : im.height);
    setState(() => _busy = true);
    try {
      final out = await _crop(x, y, w);
      if (!mounted) return;
      Navigator.of(context).pop(out);
    } catch (e) {
      debugPrint('avatar crop: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Не удалось обработать картинку';
      });
    }
  }

  /// В изолят — только данные: статический метод не захватывает State.
  static Uint8List _jpeg(Uint8List rgba, int side) {
    final im = img.Image.fromBytes(width: side, height: side, bytes: rgba.buffer, numChannels: 4);
    return Uint8List.fromList(img.encodeJpg(im, quality: 85));
  }

  /// Вырезать квадрат (x, y, w в пикселях превью) и сжать в JPEG [avatarSide]².
  Future<Uint8List> _crop(double x, double y, double w) async {
    var src = _preview!;
    var k = 1.0; // пиксели превью → пиксели src
    ui.Image? hi;
    // Сильно увеличили маленький кусок: превью для него мало — берём оригинал покрупнее.
    if (w < avatarSide && _ratio > 1) {
      final need = (avatarSide / w).clamp(1.0, _ratio);
      final long = (_image!.width > _image!.height ? _image!.width : _image!.height) * need;
      hi = await _decode(widget.bytes, long.round());
      src = hi;
      k = src.width / _image!.width;
    }
    try {
      final rect = Rect.fromLTWH(x * k, y * k, w * k, w * k);
      final side = rect.width.clamp(1.0, avatarSide.toDouble()).round();
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      final dst = Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble());
      c.drawRect(dst, Paint()..color = Colors.white); // прозрачный PNG — на белом
      c.drawImageRect(src, rect, dst, Paint()..filterQuality = FilterQuality.high);
      final pic = rec.endRecording();
      final out = await pic.toImage(side, side);
      pic.dispose();
      final raw = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
      out.dispose();
      if (raw == null) throw StateError('no pixels');
      final rgba = raw.buffer.asUint8List();
      // JPEG из 512×512 — доли секунды, но всё равно не на UI-потоке.
      return await Isolate.run(() => _jpeg(rgba, side));
    } finally {
      hi?.dispose();
    }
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
                                child: RawImage(
                                  image: _preview,
                                  width: _image!.width * base,
                                  height: _image!.height * base,
                                  fit: BoxFit.fill,
                                  filterQuality: FilterQuality.medium,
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
