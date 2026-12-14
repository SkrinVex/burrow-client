import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/api/models.dart' show formatDuration;
import '../../core/media/desktop_video.dart';
import '../../core/media/media_cache.dart';
import '../voice/player.dart';

/// Единое управление воспроизведением кружков (взаимное исключение с голосовыми).
class VideoNotePlayback extends ChangeNotifier {
  VideoNotePlayback._();

  static final instance = VideoNotePlayback._();
  static const speeds = [0.5, 1.0, 1.5, 2.0];

  String? activeKey;
  VoidCallback? _onPause;
  double speed = 1.0;
  bool _wiredVoice = false;

  void _ensureVoiceHook() {
    if (_wiredVoice) return;
    _wiredVoice = true;
    VoicePlayer.instance.onBeforePlay = () => instance.pauseActive();
  }

  void requestPlay(String key, VoidCallback onPause) {
    _ensureVoiceHook();
    if (VoicePlayer.instance.playing || VoicePlayer.instance.loading) {
      unawaited(VoicePlayer.instance.pause());
    }
    if (activeKey != null && activeKey != key) {
      _onPause?.call();
    }
    activeKey = key;
    _onPause = onPause;
    notifyListeners();
  }

  void pauseActive() {
    if (activeKey == null && _onPause == null) return;
    final cb = _onPause;
    activeKey = null;
    _onPause = null;
    cb?.call();
    notifyListeners();
  }

  void clearIfActive(String key) {
    if (activeKey == key) {
      activeKey = null;
      _onPause = null;
      notifyListeners();
    }
  }

  double cycleSpeed() {
    speed = speed < 1.25 ? 1.5 : (speed < 1.75 ? 2.0 : 1.0);
    notifyListeners();
    return speed;
  }

  void setSpeed(double s) {
    speed = s;
    notifyListeners();
  }
}

/// Круглое видеосообщение («кружок») в чате: предпросмотр, проигрывание, пауза и скорость.
class VideoNoteBubble extends StatefulWidget {
  const VideoNoteBubble({
    super.key,
    required this.messageKey,
    required this.videoMediaId,
    this.thumbMediaId,
    required this.durationMs,
    this.cache,
    this.mine = false,
    this.listened = false,
    this.showOutgoingDot = false,
    this.onListened,
  });

  final String messageKey;
  final String videoMediaId;
  final String? thumbMediaId;
  final int durationMs;
  final MediaCache? cache;
  final bool mine;
  final bool listened;
  final bool showOutgoingDot;
  final VoidCallback? onListened;

  static const size = 220.0;

  @override
  State<VideoNoteBubble> createState() => _VideoNoteBubbleState();
}

class _VideoNoteBubbleState extends State<VideoNoteBubble> {
  static bool get _useDesktop => Platform.isLinux || Platform.isWindows;

  File? _thumb;
  VideoPlayerController? _mobile;
  DesktopVideoController? _desktop;
  bool _loading = false;
  bool _active = false;
  bool _sentListened = false;
  bool _disposed = false;
  int _thumbGen = 0;

  bool get _playing => _desktop != null ? _desktop!.playing : (_mobile?.value.isPlaying ?? false);
  bool get _ready => _desktop != null ? _desktop!.initialized : (_mobile?.value.isInitialized ?? false);
  Duration get _position => _desktop != null ? _desktop!.position : (_mobile?.value.position ?? Duration.zero);
  Duration get _duration {
    final d = _desktop != null ? _desktop!.duration : (_mobile?.value.duration ?? Duration.zero);
    if (d > Duration.zero) return d;
    return Duration(milliseconds: widget.durationMs);
  }

  @override
  void initState() {
    super.initState();
    VideoNotePlayback.instance.addListener(_onGlobalPlayback);
    unawaited(_loadThumb());
  }

  @override
  void didUpdateWidget(VideoNoteBubble old) {
    super.didUpdateWidget(old);
    if (old.videoMediaId != widget.videoMediaId) {
      VideoNotePlayback.instance.clearIfActive(old.messageKey);
      _disposePlayers();
      _active = false;
      _loading = false;
      _sentListened = false;
      _thumb = null;
      unawaited(_loadThumb());
    } else if (old.thumbMediaId != widget.thumbMediaId) {
      unawaited(_loadThumb());
    }
  }

  Future<void> _loadThumb() async {
    final gen = ++_thumbGen;
    final cache = widget.cache;
    if (cache == null) return;
    final File? f;
    if (widget.thumbMediaId != null && widget.thumbMediaId!.isNotEmpty) {
      f = await cache.get(widget.thumbMediaId!);
    } else {
      f = await cache.getThumb(widget.videoMediaId);
    }
    if (!mounted || _disposed || gen != _thumbGen) return;
    if (f != null) setState(() => _thumb = f);
  }

  void _onGlobalPlayback() {
    if (!mounted || _disposed) return;
    final sp = VideoNotePlayback.instance.speed;
    if (_desktop != null && (_desktop!.speed - sp).abs() > 0.01) {
      unawaited(_desktop!.setPlaybackSpeed(sp));
    }
    if (_mobile != null && _mobile!.value.isInitialized && (_mobile!.value.playbackSpeed - sp).abs() > 0.01) {
      unawaited(_mobile!.setPlaybackSpeed(sp));
    }
    setState(() {});
  }

  Future<void> _toggle() async {
    if (_loading) return;
    if (_active && _ready) {
      if (_playing) {
        if (_desktop != null) await _desktop!.pause();
        if (_mobile != null) await _mobile!.pause();
        VideoNotePlayback.instance.clearIfActive(widget.messageKey);
      } else {
        VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
        if (_duration > Duration.zero && _position >= _duration - const Duration(milliseconds: 250)) {
          if (_desktop != null) await _desktop!.seekTo(Duration.zero);
          if (_mobile != null) await _mobile!.seekTo(Duration.zero);
        }
        if (_desktop != null) await _desktop!.play();
        if (_mobile != null) await _mobile!.play();
        _markHeard();
      }
      if (mounted) setState(() {});
      return;
    }

    final cache = widget.cache;
    if (cache == null) return;
    setState(() => _loading = true);
    DesktopVideoController? localDesktop;
    VideoPlayerController? localMobile;
    try {
      final file = await cache.get(widget.videoMediaId);
      if (!mounted || _disposed) return;
      final sp = VideoNotePlayback.instance.speed;
      if (_useDesktop) {
        localDesktop = DesktopVideoController(file, initialSpeed: sp)..addListener(_onVideoChanged);
        await localDesktop.initialize();
        if (!mounted || _disposed) {
          localDesktop.removeListener(_onVideoChanged);
          localDesktop.dispose();
          localDesktop = null;
          return;
        }
        _desktop = localDesktop;
        localDesktop = null;
        VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
        _active = true;
        _loading = false;
        await _desktop!.play();
        _markHeard();
      } else {
        localMobile = VideoPlayerController.file(file)..addListener(_onVideoChanged);
        await localMobile.initialize();
        if (!mounted || _disposed) {
          localMobile.removeListener(_onVideoChanged);
          localMobile.dispose();
          localMobile = null;
          return;
        }
        _mobile = localMobile;
        localMobile = null;
        await _mobile!.setPlaybackSpeed(sp);
        VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
        _active = true;
        _loading = false;
        await _mobile!.play();
        _markHeard();
      }
      if (mounted) setState(() {});
    } catch (_) {
      localDesktop?.removeListener(_onVideoChanged);
      localDesktop?.dispose();
      localMobile?.removeListener(_onVideoChanged);
      localMobile?.dispose();
      _disposePlayers();
      if (mounted && !_disposed) {
        setState(() {
          _loading = false;
          _active = false;
        });
      }
    }
  }

  void _markHeard() {
    if (_sentListened) return;
    _sentListened = true;
    widget.onListened?.call();
  }

  void _pauseFromOutside() {
    if (_desktop != null && _desktop!.playing) unawaited(_desktop!.pause());
    if (_mobile != null && _mobile!.value.isPlaying) unawaited(_mobile!.pause());
    if (mounted && !_disposed) setState(() {});
  }

  void _onVideoChanged() {
    if (!mounted || _disposed) return;
    final endedDesktop = _desktop != null && _desktop!.completed && !_desktop!.playing;
    final endedMobile =
        _mobile != null &&
        _mobile!.value.isInitialized &&
        !_mobile!.value.isPlaying &&
        _mobile!.value.duration > Duration.zero &&
        _mobile!.value.position >= _mobile!.value.duration;
    if (endedDesktop || endedMobile) {
      VideoNotePlayback.instance.clearIfActive(widget.messageKey);
    }
    setState(() {});
  }

  void _disposePlayers() {
    final d = _desktop;
    _desktop = null;
    d?.removeListener(_onVideoChanged);
    d?.dispose();
    final m = _mobile;
    _mobile = null;
    m?.removeListener(_onVideoChanged);
    m?.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    VideoNotePlayback.instance
      ..removeListener(_onGlobalPlayback)
      ..clearIfActive(widget.messageKey);
    _disposePlayers();
    super.dispose();
  }

  String _speedText(double s) {
    final label = s == s.roundToDouble() ? '${s.round()}' : '$s'.replaceAll('.', ',');
    return '$label×';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.burrow;
    final t = Theme.of(context);
    final total = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : widget.durationMs;
    final pos = _position.inMilliseconds.clamp(0, total > 0 ? total : 0);
    final progress = _active && total > 0 ? (pos / total).clamp(0.0, 1.0) : 0.0;
    final timeMs = _playing && total > pos ? total - pos : total;
    final showDot = !widget.listened && (!widget.mine || widget.showOutgoingDot);
    final sp = VideoNotePlayback.instance.speed;

    Widget visual;
    if (_active && _desktop?.textureId != null && _desktop!.initialized) {
      final sz = _desktop!.size;
      visual = FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: sz.width > 0 ? sz.width : 480,
          height: sz.height > 0 ? sz.height : 480,
          child: Texture(textureId: _desktop!.textureId!),
        ),
      );
    } else if (_active && _mobile != null && _mobile!.value.isInitialized) {
      final sz = _mobile!.value.size;
      visual = FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: sz.width > 0 ? sz.width : 480,
          height: sz.height > 0 ? sz.height : 480,
          child: VideoPlayer(_mobile!),
        ),
      );
    } else if (_thumb != null) {
      visual = Image.file(_thumb!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.expand());
    } else {
      visual = const DecoratedBox(
        decoration: BoxDecoration(color: Color(0xFF1D2229)),
        child: Center(child: Icon(Icons.videocam_rounded, size: 42, color: Colors.white38)),
      );
    }

    return SizedBox(
      width: VideoNoteBubble.size,
      height: VideoNoteBubble.size,
      child: GestureDetector(
        onTap: _toggle,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: ClipOval(child: visual),
              ),
            ),
            if (progress > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _RingPainter(progress: progress, color: t.colorScheme.primary),
                  ),
                ),
              ),
            if (_loading)
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(color: Color(0x88000000), shape: BoxShape.circle),
                padding: const EdgeInsets.all(12),
                child: const CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
              )
            else if (!_playing)
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(color: Color(0x7A000000), shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow_rounded, size: 32, color: Colors.white),
              ),
            Positioned(
              left: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(12)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatDuration(timeMs),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (showDot) ...[
                      const SizedBox(width: 5),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(color: c.link, shape: BoxShape.circle),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_active || _playing)
              Positioned(
                right: 8,
                bottom: 8,
                child: GestureDetector(
                  onTap: () => VideoNotePlayback.instance.cycleSpeed(),
                  onLongPressStart: (d) async {
                    final picked = await showMenu<double>(
                      context: context,
                      position: RelativeRect.fromLTRB(
                        d.globalPosition.dx,
                        d.globalPosition.dy - 140,
                        d.globalPosition.dx,
                        d.globalPosition.dy,
                      ),
                      items: [
                        for (final s in VideoNotePlayback.speeds)
                          PopupMenuItem<double>(
                            value: s,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if ((s - sp).abs() < 0.01)
                                  Icon(Icons.check_rounded, size: 16, color: t.colorScheme.primary)
                                else
                                  const SizedBox(width: 16),
                                const SizedBox(width: 8),
                                Text(_speedText(s)),
                              ],
                            ),
                          ),
                      ],
                    );
                    if (picked != null) VideoNotePlayback.instance.setSpeed(picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(12)),
                    child: Text(
                      _speedText(sp),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(2, 2, size.width - 4, size.height - 4);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * progress, false, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.color != color;
}
