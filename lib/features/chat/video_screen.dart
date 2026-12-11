import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Встроенный плеер есть на телефонах и macOS. На Windows и Linux видео
/// открывается системным плеером — он там и так лучше.
bool get hasVideoPlayer => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

/// Полноэкранный плеер для скачанного видео.
class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key, required this.file, required this.title});

  final File file;
  final String title;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  late final VideoPlayerController _c = VideoPlayerController.file(widget.file);
  bool _failed = false;
  bool _chrome = true; // показаны ли панели
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _c
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() {});
          _c.play();
          _scheduleHide();
        })
        .catchError((Object _) {
          if (mounted) setState(() => _failed = true);
        });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _c.removeListener(_changed);
    _c.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _c.value.isPlaying) setState(() => _chrome = false);
    });
  }

  void _toggleChrome() {
    setState(() => _chrome = !_chrome);
    if (_chrome) _scheduleHide();
  }

  void _togglePlay() {
    final v = _c.value;
    if (v.isPlaying) {
      _c.pause();
    } else {
      if (v.position >= v.duration) _c.seekTo(Duration.zero);
      _c.play();
    }
    _scheduleHide();
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  @override
  Widget build(BuildContext context) {
    final v = _c.value;
    final ready = v.isInitialized;
    final total = v.duration.inMilliseconds;
    final pos = v.position.inMilliseconds.clamp(0, total == 0 ? 0 : total);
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
                      ? AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(_c))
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
                        padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                        child: Row(
                          children: [
                            IconButton(
                              color: Colors.white,
                              iconSize: 32,
                              icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              onPressed: _togglePlay,
                            ),
                            Text(_fmt(v.position), style: const TextStyle(color: Colors.white)),
                            Expanded(
                              child: Slider(
                                value: pos.toDouble(),
                                max: total <= 0 ? 1 : total.toDouble(),
                                onChanged: (x) {
                                  _c.seekTo(Duration(milliseconds: x.round()));
                                  _scheduleHide();
                                },
                              ),
                            ),
                            Text(_fmt(v.duration), style: const TextStyle(color: Colors.white)),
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
