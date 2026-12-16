import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/appearance.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/media/media_picker.dart';
import '../../widgets/panel.dart';

final _directory = FutureProvider.family<Directory, String>(
  (ref, id) => ref.watch(preferencesProvider(id).notifier).directory(),
);

class Wallpaper {
  const Wallpaper(this.name, this.aspect, {this.x = 0, this.y = 0, this.zoom = 1, this.blur = 0, this.motion = false});
  final String name;
  final double aspect, x, y, zoom, blur;
  final bool motion;
  Wallpaper adjust({double? x, double? y, double? zoom, double? blur, bool? motion}) => Wallpaper(
    name,
    aspect,
    x: (x ?? this.x).clamp(-1.0, 1.0),
    y: (y ?? this.y).clamp(-1.0, 1.0),
    zoom: (zoom ?? this.zoom).clamp(1.0, 4.0),
    blur: (blur ?? this.blur).clamp(0.0, 18.0),
    motion: motion ?? this.motion,
  );
  Options toJson() => {'name': name, 'aspect': aspect, 'x': x, 'y': y, 'zoom': zoom, 'blur': blur, 'motion': motion};
  static Wallpaper? from(Object? value) {
    if (value is! Options) return null;
    final name = value['name'];
    final ratio = value['aspect'];
    if (name is! String ||
        !RegExp(r'^wall-[0-9]+\.png$').hasMatch(name) ||
        ratio is! num ||
        ratio <= 0 ||
        ratio > 100) {
      return null;
    }
    double? field(String key) => value[key] is num ? (value[key] as num).toDouble() : null;
    return Wallpaper(
      name,
      ratio.toDouble(),
    ).adjust(x: field('x'), y: field('y'), zoom: field('zoom'), blur: field('blur'), motion: value['motion'] == true);
  }

  static Wallpaper? resolve(Options prefs, String? chat) => from(prefs[wallKey(chat)] ?? prefs[wallKey(null)]);

  Size fitted(Size area) {
    final w = math.max(area.width, area.height * aspect) * zoom;
    return Size(w, w / aspect);
  }
}

class ChatWallpaper extends ConsumerWidget {
  const ChatWallpaper({super.key, required this.chat, required this.scroll});
  final String? chat;
  final ScrollController? scroll;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(sessionProvider).value?.id;
    if (id == null) return const SizedBox.shrink();
    final wall = Wallpaper.resolve(ref.watch(preferencesProvider(id)), chat);
    if (wall == null) return const SizedBox.shrink();
    final dir = ref.watch(_directory(id)).value;
    if (dir == null) return const SizedBox.shrink();
    return IgnorePointer(child: _Picture(wall, FileImage(File('${dir.path}/${wall.name}')), scroll: scroll));
  }
}

class _Picture extends StatelessWidget {
  const _Picture(this.wall, this.image, {this.scroll});
  final Wallpaper wall;
  final ImageProvider image;
  final ScrollController? scroll;
  @override
  Widget build(BuildContext context) {
    final controller = scroll;
    final move = wall.motion && !MediaQuery.disableAnimationsOf(context);
    final picture = RepaintBoundary(
      child: ImageFiltered(
        enabled: wall.blur > 0,
        imageFilter: ui.ImageFilter.blur(sigmaX: wall.blur, sigmaY: wall.blur, tileMode: ui.TileMode.clamp),
        child: Image(
          image: image,
          fit: BoxFit.cover,
          alignment: Alignment(wall.x, wall.y),
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            top: move ? -22 : 0,
            bottom: move ? -22 : 0,
            child: Transform.scale(
              scale: wall.zoom,
              alignment: Alignment(wall.x, wall.y),
              child: move && controller != null
                  ? AnimatedBuilder(
                      animation: controller,
                      child: picture,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(0, controller.hasClients ? 20 * math.sin(controller.offset / 580) : 0),
                        child: child,
                      ),
                    )
                  : picture,
            ),
          ),
          ColoredBox(
            color: Colors.black.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.26 : 0.05),
          ),
        ],
      ),
    );
  }
}

class SampleMessages extends StatelessWidget {
  const SampleMessages({super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.burrow;
    Widget sample(bool mine, String text) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: mine ? c.bubbleOut : c.bubbleIn,
          borderRadius: c.corners(mine, true),
          boxShadow: const [BoxShadow(color: Color(0x15000000), blurRadius: 5)],
        ),
        child: Text(text, style: TextStyle(color: mine ? c.onBubbleOut : c.onBubbleIn, fontSize: 15)),
      ),
    );
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [sample(false, 'Как тебе новый фон?'), sample(true, 'Оставим так!')],
        ),
      ),
    );
  }
}

Future<void> editWallpaper(BuildContext context, WidgetRef ref, {String? chat}) async {
  final account = ref.read(sessionProvider).value?.id;
  if (account == null) return;
  try {
    final store = ref.read(preferencesProvider(account).notifier);
    final dir = await store.directory();
    await store.ready;
    if (!context.mounted || ref.read(sessionProvider).value?.id != account) return;
    final data = ref.read(preferencesProvider(account));
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => WallpaperEditor(account, chat, dir, Wallpaper.resolve(data, chat))),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось открыть настройки фона')));
    }
  }
}

class WallpaperEditor extends ConsumerStatefulWidget {
  const WallpaperEditor(this.account, this.chat, this.dir, this.initial, {super.key});
  final String account;
  final String? chat;
  final Directory dir;
  final Wallpaper? initial;
  @override
  ConsumerState<WallpaperEditor> createState() => _WallpaperEditorState();
}

class _WallpaperEditorState extends ConsumerState<WallpaperEditor> {
  late Wallpaper? _wall = widget.initial;
  Uint8List? _bytes;
  bool _busy = false;
  double _scale = 1;
  void _fail(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final file = await pickOneImage();
      if (file == null) return;
      if (await file.xFile.length() > 50 * 1024 * 1024) throw const FormatException();
      final bytes = await file.xFile.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) throw const FormatException();
      // Сохраняем только один кадр без метаданных и ограничиваем размер текстуры.
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (w, h) {
          if (w * h > 100000000 || math.max(w / h, h / w) > 30) throw const FormatException();
          final factor = math.min(1.0, 2560 / math.max(w, h));
          return ui.TargetImageSize(width: (w * factor).round(), height: (h * factor).round());
        },
      );
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null) throw const FormatException();
          if (!mounted) return;
          _bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          _wall = Wallpaper('wall-${DateTime.now().microsecondsSinceEpoch}.png', image.width / image.height);
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      _fail('Не удалось открыть фото. Выберите изображение до 50 МБ.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({bool reset = false, bool plain = false}) async {
    if (_busy || ref.read(sessionProvider).value?.id != widget.account) return;
    setState(() => _busy = true);
    try {
      final store = ref.read(preferencesProvider(widget.account).notifier);
      final key = wallKey(widget.chat);
      final wall = _wall;
      final data = _bytes;
      String? old;
      await store.updateWithFiles((options, dir) async {
        old = Wallpaper.from(options[key])?.name;
        final next = {...options}..remove(key);
        if (plain && widget.chat != null) {
          next[key] = false;
        } else if (!reset && wall != null) {
          if (data != null) await File('${dir.path}/${wall.name}').writeAsBytes(data, flush: true);
          next[key] = wall.toJson();
        }
        return next;
      });
      if (mounted &&
          old != null &&
          !ref.read(preferencesProvider(widget.account)).values.any((v) => Wallpaper.from(v)?.name == old)) {
        try {
          await File('${widget.dir.path}/$old').delete();
        } on FileSystemException {
          /* Повторная очистка не нужна. */
        }
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      _fail('Не удалось сохранить фон');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wall = _wall;
    final t = Theme.of(context);
    final single = widget.chat != null;
    final bytes = _bytes;
    return Scaffold(
      appBar: AppBar(
        title: Text(single ? 'Фон этого чата' : 'Фон всех чатов'),
        actions: [TextButton(onPressed: _busy || wall == null ? null : () => _save(), child: const Text('Готово'))],
      ),
      body: SafeArea(
        child: ListView(
          padding: readablePadding(context),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: SizedBox(
                height: (MediaQuery.sizeOf(context).height * .43).clamp(225, 490),
                child: LayoutBuilder(
                  builder: (context, box) {
                    return Listener(
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent && wall != null) {
                          GestureBinding.instance.pointerSignalResolver.register(
                            event,
                            (_) => setState(
                              () => _wall = wall.adjust(zoom: wall.zoom * math.exp(-event.scrollDelta.dy / 800)),
                            ),
                          );
                        }
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: wall == null ? null : (e) => _scale = wall.zoom,
                        onScaleUpdate: wall == null
                            ? null
                            : (e) {
                                final next = _wall!.adjust(zoom: _scale * e.scale);
                                final area = box.biggest;
                                final size = next.fitted(area);
                                setState(
                                  () => _wall = next.adjust(
                                    x: size.width - area.width < 1
                                        ? 0
                                        : next.x - e.focalPointDelta.dx * 2 / (size.width - area.width),
                                    y: size.height - area.height < 1
                                        ? 0
                                        : next.y - e.focalPointDelta.dy * 2 / (size.height - area.height),
                                  ),
                                );
                              },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: t.colorScheme.surfaceContainerHigh),
                            if (wall != null)
                              _Picture(
                                wall,
                                bytes == null ? FileImage(File('${widget.dir.path}/${wall.name}')) : MemoryImage(bytes),
                              ),
                            const Center(child: SampleMessages()),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_busy)
              const Center(child: CircularProgressIndicator())
            else
              FilledButton.tonalIcon(
                onPressed: _pick,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(wall == null ? 'Выбрать фото' : 'Другое фото'),
              ),
            const SizedBox(height: 12),
            if (wall != null) ...[
              Text(
                'Перетащите фото, чтобы выбрать видимую область. Масштаб меняется двумя пальцами или колёсиком.',
                style: t.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Panel(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Text('Масштаб'),
                        Expanded(
                          child: Slider(
                            min: 1,
                            max: 4,
                            value: wall.zoom,
                            onChanged: (v) => setState(() => _wall = wall.adjust(zoom: v)),
                          ),
                        ),
                        Text('${(100 * wall.zoom).round()}%'),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('Размытие'),
                        Expanded(
                          child: Slider(
                            max: 18,
                            value: wall.blur,
                            onChanged: (v) => setState(() => _wall = wall.adjust(blur: v)),
                          ),
                        ),
                        Text('${wall.blur.round()}'),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Движение при прокрутке'),
                      value: wall.motion,
                      onChanged: (v) => setState(() => _wall = wall.adjust(motion: v)),
                    ),
                  ],
                ),
              ),
            ],
            if (single)
              TextButton(
                onPressed: _busy ? null : () => _save(reset: true),
                child: const Text('Использовать общий фон'),
              ),
            TextButton(
              onPressed: _busy ? null : () => _save(reset: true, plain: true),
              child: const Text('Без изображения'),
            ),
          ],
        ),
      ),
    );
  }
}
