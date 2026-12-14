import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/media/desktop_video.dart';

/// Встроенный плеер есть на Android, iOS, macOS, Linux и Windows.
bool get hasVideoPlayer =>
    Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isLinux || Platform.isWindows;

bool get _useDesktopPlayer => Platform.isLinux || Platform.isWindows;

/// Полноэкранный плеер для скачанного видео.
class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key, required this.file, required this.title, this.onSave});

  final File file;
  final String title;
  final VoidCallback? onSave;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  VideoPlayerController? _mobile;
  DesktopVideoController? _desktop;
  bool _failed = false;
  bool _chrome = true;
  double _speed = 1.0;
  Timer? _hide;

  static const _speeds = [0.5, 1.0, 1.5, 2.0];

  bool get _ready => _desktop != null ? _desktop!.initialized : (_mobile?.value.isInitialized ?? false);
  bool get _playing => _desktop != null ? _desktop!.playing : (_mobile?.value.isPlaying ?? false);
  Duration get _position => _desktop != null ? _desktop!.position : (_mobile?.value.position ?? Duration.zero);
  Duration get _duration => _desktop != null ? _desktop!.duration : (_mobile?.value.duration ?? Duration.zero);
  double get _aspect => _desktop != null ? _desktop!.aspectRatio : (_mobile?.value.aspectRatio ?? (16 / 9));

  @override
  void initState() {
    super.initState();
    if (_useDesktopPlayer) {
      final d = DesktopVideoController(widget.file);
      _desktop = d..addListener(_changed);
      d
          .initialize()
          .then((_) {
            if (!mounted) return;
            setState(() {});
            unawaited(d.play());
            _scheduleHide();
          })
          .catchError((Object _) {
            if (mounted) setState(() => _failed = true);
          });
    } else {
      final c = VideoPlayerController.file(widget.file);
      _mobile = c..addListener(_changed);
      c
          .initialize()
          .then((_) {
            if (!mounted) return;
            setState(() {});
            unawaited(c.play());
            _scheduleHide();
          })
          .catchError((Object _) {
            if (mounted) setState(() => _failed = true);
          });
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _mobile?.removeListener(_changed);
    _mobile?.dispose();
    _desktop?.removeListener(_changed);
    _desktop?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (_desktop?.error != null) _failed = true;
    setState(() {});
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing) setState(() => _chrome = false);
    });
  }

  void _toggleChrome() {
    setState(() => _chrome = !_chrome);
    if (_chrome) _scheduleHide();
  }

  void _togglePlay() {
    if (_desktop != null) {
      final d = _desktop!;
      if (d.playing) {
        unawaited(d.pause());
      } else {
        if (d.completed || (d.duration > Duration.zero && d.position >= d.duration)) {
          unawaited(d.seekTo(Duration.zero));
        }
        unawaited(d.play());
      }
    } else if (_mobile != null) {
      final v = _mobile!.value;
      if (v.isPlaying) {
        unawaited(_mobile!.pause());
      } else {
        if (v.position >= v.duration) unawaited(_mobile!.seekTo(Duration.zero));
        unawaited(_mobile!.play());
      }
    }
    _scheduleHide();
  }

  void _seekMs(double ms) {
    final to = Duration(milliseconds: ms.round());
    if (_desktop != null) {
      unawaited(_desktop!.seekTo(to));
    } else {
      unawaited(_mobile?.seekTo(to));
    }
    _scheduleHide();
  }

  void _cycleSpeed() {
    final idx = _speeds.indexOf(_speed);
    final next = _speeds[(idx + 1) % _speeds.length];
    setState(() => _speed = next);
    if (_desktop != null) {
      unawaited(_desktop!.setPlaybackSpeed(next));
    } else {
      unawaited(_mobile?.setPlaybackSpeed(next));
    }
    _scheduleHide();
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  static String _speedLabel(double v) => v == 0.5 ? '0,5×' : (v == 1.5 ? '1,5×' : '${v.round()}×');

  @override
  Widget build(BuildContext context) {
    final ready = _ready;
    final total = _duration.inMilliseconds;
    final pos = _position.inMilliseconds.clamp(0, total == 0 ? 0 : total);
    final Widget videoWidget;
    if (_desktop != null && _desktop!.textureId != null) {
      videoWidget = Texture(textureId: _desktop!.textureId!);
    } else if (_mobile != null) {
      videoWidget = VideoPlayer(_mobile!);
    } else {
      videoWidget = const SizedBox.shrink();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _togglePlay,
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          extendBodyBehindAppBar: true,
          appBar: _chrome
              ? AppBar(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                  title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  actions: [
                    if (widget.onSave != null)
                      IconButton(
                        tooltip: 'Сохранить',
                        onPressed: widget.onSave,
                        icon: const Icon(Icons.download_rounded),
                      ),
                  ],
                )
              : null,
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleChrome,
            onDoubleTap: _togglePlay,
            child: Stack(
              children: [
                Center(
                  child: _failed
                      ? const Text('Не удалось воспроизвести видео', style: TextStyle(color: Colors.white70))
                      : ready
                      ? AspectRatio(aspectRatio: _aspect, child: videoWidget)
                      : const CircularProgressIndicator(color: Colors.white),
                ),
                if (ready && _chrome)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(
                      top: false,
                      child: Container(
                        color: Colors.black54,
                        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                        child: Row(
                          children: [
                            IconButton(
                              color: Colors.white,
                              iconSize: 32,
                              icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              onPressed: _togglePlay,
                            ),
                            Text(_fmt(_position), style: const TextStyle(color: Colors.white)),
                            Expanded(
                              child: Slider(
                                value: pos.toDouble(),
                                max: total <= 0 ? 1 : total.toDouble(),
                                onChanged: _seekMs,
                              ),
                            ),
                            Text(_fmt(_duration), style: const TextStyle(color: Colors.white)),
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: _cycleSpeed,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                minimumSize: const Size(44, 36),
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              child: Text(_speedLabel(_speed), style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
