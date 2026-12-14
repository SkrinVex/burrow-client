import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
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

  void clearIfActive(String key, {bool notify = true}) {
    if (activeKey == key) {
      activeKey = null;
      _onPause = null;
      if (notify) {
        notifyListeners();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
      }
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
  bool _expanded = false;
  bool _sentListened = false;
  bool _disposed = false;
  String? _error;
  int _thumbGen = 0;
  int _openGen = 0;
  ModalRoute<void>? _expandedRoute;
  NavigatorState? _expandedNav;
  ValueNotifier<bool>? _viewerAlive;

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

  void _closeExpandedRoute({bool immediate = false}) {
    _expanded = false;
    final alive = _viewerAlive;
    if (alive != null && alive.value) {
      alive.value = false;
    }
    final route = _expandedRoute;
    final nav = _expandedNav;
    _expandedRoute = null;
    _expandedNav = null;
    if (route != null && nav != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive && nav.mounted) {
          if (immediate || !route.isCurrent) {
            nav.removeRoute(route);
          } else {
            nav.pop();
          }
        }
      });
    }
  }

  @override
  void didUpdateWidget(VideoNoteBubble old) {
    super.didUpdateWidget(old);
    if (old.videoMediaId != widget.videoMediaId) {
      _openGen++;
      VideoNotePlayback.instance.clearIfActive(old.messageKey, notify: false);
      _closeExpandedRoute();
      _disposePlayers();
      _active = false;
      _loading = false;
      _sentListened = false;
      _error = null;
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
    File? f;
    try {
      f = await cache.getThumb(widget.videoMediaId, thumbMediaId: widget.thumbMediaId);
    } catch (_) {
      // Отсутствие миниатюры не блокирует воспроизведение кружка.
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

  Future<void> _openFromBubble() async {
    if (_loading) return;
    if (_active && _ready) {
      if (!_playing) {
        VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
        if (_duration > Duration.zero && _position >= _duration - const Duration(milliseconds: 250)) {
          await _seekTo(Duration.zero);
        }
        if (_desktop != null) await _desktop!.play();
        if (_mobile != null) await _mobile!.play();
        _markHeard();
      }
      if (_expandedRoute == null && mounted && !_disposed) {
        setState(() => _expanded = true);
        unawaited(_openExpandedViewer());
      } else if (mounted) {
        setState(() {});
      }
      return;
    }

    final cache = widget.cache;
    if (cache == null) return;
    final gen = ++_openGen;
    setState(() {
      _loading = true;
      _error = null;
    });
    DesktopVideoController? localDesktop;
    VideoPlayerController? localMobile;
    try {
      final file = await cache.get(widget.videoMediaId);
      if (!mounted || _disposed || gen != _openGen) return;
      final sp = VideoNotePlayback.instance.speed;
      if (_useDesktop) {
        localDesktop = DesktopVideoController(file, initialSpeed: sp)..addListener(_onVideoChanged);
        await localDesktop.initialize();
        if (!mounted || _disposed || gen != _openGen) {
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
        if (!mounted || _disposed || gen != _openGen) return;
        _markHeard();
      } else {
        localMobile = VideoPlayerController.file(file)..addListener(_onVideoChanged);
        await localMobile.initialize();
        if (!mounted || _disposed || gen != _openGen) {
          localMobile.removeListener(_onVideoChanged);
          localMobile.dispose();
          localMobile = null;
          return;
        }
        _mobile = localMobile;
        localMobile = null;
        await _mobile!.setPlaybackSpeed(sp);
        if (!mounted || _disposed || gen != _openGen) return;
        VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
        _active = true;
        _loading = false;
        await _mobile!.play();
        if (!mounted || _disposed || gen != _openGen) return;
        _markHeard();
      }
      if (mounted && !_disposed && gen == _openGen && _active && _expandedRoute == null) {
        setState(() => _expanded = true);
        unawaited(_openExpandedViewer());
      } else if (mounted && !_disposed && gen == _openGen) {
        setState(() {});
      }
    } catch (_) {
      localDesktop?.removeListener(_onVideoChanged);
      localDesktop?.dispose();
      localMobile?.removeListener(_onVideoChanged);
      localMobile?.dispose();
      if (_disposed || gen != _openGen) return;
      _closeExpandedRoute();
      _disposePlayers();
      VideoNotePlayback.instance.clearIfActive(widget.messageKey);
      if (mounted && !_disposed) {
        setState(() {
          _loading = false;
          _active = false;
          _error = 'Не удалось воспроизвести';
        });
      }
    }
  }

  Future<void> _togglePlayPause() async {
    if (!_active || !_ready) return;
    if (_playing) {
      if (_desktop != null) await _desktop!.pause();
      if (_mobile != null) await _mobile!.pause();
      VideoNotePlayback.instance.clearIfActive(widget.messageKey);
    } else {
      VideoNotePlayback.instance.requestPlay(widget.messageKey, _pauseFromOutside);
      if (_duration > Duration.zero && _position >= _duration - const Duration(milliseconds: 250)) {
        await _seekTo(Duration.zero);
      }
      if (_desktop != null) await _desktop!.play();
      if (_mobile != null) await _mobile!.play();
      _markHeard();
    }
    if (mounted && !_disposed) setState(() {});
  }

  Future<void> _seekTo(Duration target) async {
    if (_disposed) return;
    if (_desktop != null) await _desktop!.seekTo(target);
    if (_mobile != null) await _mobile!.seekTo(target);
  }

  Future<void> _openExpandedViewer() async {
    if (_expandedRoute != null || !mounted || _disposed) return;
    _expanded = true;
    final alive = ValueNotifier<bool>(true);
    _viewerAlive = alive;
    final nav = Navigator.of(context, rootNavigator: true);
    _expandedNav = nav;
    final route = PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: const Color(0xC4000000),
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, anim, _) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        child: _ExpandedVideoNoteDialog(
          alive: alive,
          desktop: _desktop,
          mobile: _mobile,
          thumb: _thumb,
          durationMs: widget.durationMs,
          onTogglePlayPause: () => unawaited(_togglePlayPause()),
          onSeek: _seekTo,
          onCycleSpeed: () => VideoNotePlayback.instance.cycleSpeed(),
          onSetSpeed: VideoNotePlayback.instance.setSpeed,
        ),
      ),
    );
    _expandedRoute = route;
    var pushed = false;
    try {
      final f = nav.push<void>(route);
      pushed = true;
      await f;
    } finally {
      if (identical(_expandedRoute, route)) {
        _expandedRoute = null;
        _expandedNav = null;
      }
      if (identical(_viewerAlive, alive)) {
        _viewerAlive = null;
      }
      alive.value = false;
      if (pushed) {
        unawaited(
          route.completed.whenComplete(() => WidgetsBinding.instance.addPostFrameCallback((_) => alive.dispose())),
        );
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => alive.dispose());
      }
      _expanded = false;
      if (!_disposed) {
        if (_desktop != null || _playing) {
          _pauseFromOutside();
          VideoNotePlayback.instance.clearIfActive(widget.messageKey);
        }
        if (mounted) setState(() {});
      }
    }
  }

  void _markHeard() {
    if (_sentListened || _disposed || !mounted) return;
    _sentListened = true;
    widget.onListened?.call();
  }

  void _pauseFromOutside() {
    if (_desktop != null && !_expanded) {
      _disposePlayers();
      _active = false;
      if (mounted && !_disposed) setState(() {});
      return;
    }
    if (_desktop != null && _desktop!.playing) unawaited(_desktop!.pause());
    if (_mobile != null && _mobile!.value.isPlaying) unawaited(_mobile!.pause());
    if (mounted && !_disposed) setState(() {});
  }

  void _onVideoChanged() {
    if (!mounted || _disposed) return;
    final hasErr = (_desktop?.error?.isNotEmpty ?? false) || (_mobile?.value.hasError ?? false);
    if (hasErr) {
      VideoNotePlayback.instance.clearIfActive(widget.messageKey);
      _closeExpandedRoute();
      _disposePlayers();
      setState(() {
        _active = false;
        _loading = false;
        _error = 'Не удалось воспроизвести';
      });
      return;
    }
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
    _openGen++;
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
    _closeExpandedRoute(immediate: true);
    VideoNotePlayback.instance
      ..removeListener(_onGlobalPlayback)
      ..clearIfActive(widget.messageKey, notify: false);
    _disposePlayers();
    super.dispose();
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

    final visual = _buildVideoNoteVisual(
      desktop: _desktop,
      mobile: _mobile,
      active: _active && !_expanded,
      thumb: _thumb,
    );

    return SizedBox(
      width: VideoNoteBubble.size,
      height: VideoNoteBubble.size,
      child: GestureDetector(
        onTap: _openFromBubble,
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
            else if (_error != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: const Color(0xAA000000), borderRadius: BorderRadius.circular(20)),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded, size: 20, color: Colors.white),
                    SizedBox(width: 6),
                    Text(
                      'Повторить',
                      style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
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
                child: _SpeedPill(
                  speed: sp,
                  onTap: () => VideoNotePlayback.instance.cycleSpeed(),
                  onSelect: VideoNotePlayback.instance.setSpeed,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _buildVideoNoteVisual({
  DesktopVideoController? desktop,
  VideoPlayerController? mobile,
  required bool active,
  File? thumb,
}) {
  if (active && desktop?.textureId != null && desktop!.initialized) {
    final sz = desktop.size;
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: sz.width > 0 ? sz.width : 480,
        height: sz.height > 0 ? sz.height : 480,
        child: Texture(textureId: desktop.textureId!),
      ),
    );
  }
  if (active && mobile != null && mobile.value.isInitialized) {
    final sz = mobile.value.size;
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: sz.width > 0 ? sz.width : 480,
        height: sz.height > 0 ? sz.height : 480,
        child: VideoPlayer(mobile),
      ),
    );
  }
  if (thumb != null) {
    return Image.file(thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.expand());
  }
  return const DecoratedBox(
    decoration: BoxDecoration(color: Color(0xFF1D2229)),
    child: Center(child: Icon(Icons.videocam_rounded, size: 42, color: Colors.white38)),
  );
}

String _speedText(double s) {
  final label = s == s.roundToDouble() ? '${s.round()}' : '$s'.replaceAll('.', ',');
  return '$label×';
}

class _SpeedPill extends StatelessWidget {
  const _SpeedPill({required this.speed, required this.onTap, required this.onSelect});

  final double speed;
  final VoidCallback onTap;
  final ValueChanged<double> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      onLongPressStart: (d) async {
        final overlayBox = Overlay.of(context).context.findRenderObject() as RenderBox?;
        final container = Offset.zero & (overlayBox?.size ?? MediaQuery.sizeOf(context));
        final picked = await showMenu<double>(
          context: context,
          position: RelativeRect.fromRect(Rect.fromCenter(center: d.globalPosition, width: 1, height: 1), container),
          items: [
            for (final s in VideoNotePlayback.speeds)
              PopupMenuItem<double>(
                value: s,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((s - speed).abs() < 0.01)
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
        if (picked != null) onSelect(picked);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(12)),
        child: Text(
          _speedText(speed),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Увеличенный интерактивный просмотр кружка как в Telegram: крупный круг, пауза, перемотка и скорость.
class _ExpandedVideoNoteDialog extends StatefulWidget {
  const _ExpandedVideoNoteDialog({
    required this.alive,
    required this.desktop,
    required this.mobile,
    required this.thumb,
    required this.durationMs,
    required this.onTogglePlayPause,
    required this.onSeek,
    required this.onCycleSpeed,
    required this.onSetSpeed,
  });

  final ValueNotifier<bool> alive;
  final DesktopVideoController? desktop;
  final VideoPlayerController? mobile;
  final File? thumb;
  final int durationMs;
  final VoidCallback onTogglePlayPause;
  final Future<void> Function(Duration target) onSeek;
  final VoidCallback onCycleSpeed;
  final ValueChanged<double> onSetSpeed;

  @override
  State<_ExpandedVideoNoteDialog> createState() => _ExpandedVideoNoteDialogState();
}

class _ExpandedVideoNoteDialogState extends State<_ExpandedVideoNoteDialog> {
  double? _scrub;
  int _scrubSeq = 0;
  final _tick = ValueNotifier<int>(0);
  late final Listenable _listenable = Listenable.merge([VideoNotePlayback.instance, _tick]);
  DesktopVideoController? _attachedDesktop;
  VideoPlayerController? _attachedMobile;

  @override
  void initState() {
    super.initState();
    widget.alive.addListener(_onAliveChanged);
    _attachControllers();
  }

  void _onControllerTick() {
    if (mounted && widget.alive.value) {
      _tick.value++;
    }
  }

  void _attachControllers() {
    if (!widget.alive.value) return;
    final d = widget.desktop;
    if (d != null && _attachedDesktop == null) {
      d.addListener(_onControllerTick);
      _attachedDesktop = d;
    }
    final m = widget.mobile;
    if (m != null && _attachedMobile == null) {
      m.addListener(_onControllerTick);
      _attachedMobile = m;
    }
  }

  void _detachControllers() {
    final d = _attachedDesktop;
    _attachedDesktop = null;
    d?.removeListener(_onControllerTick);
    final m = _attachedMobile;
    _attachedMobile = null;
    m?.removeListener(_onControllerTick);
  }

  void _onAliveChanged() {
    if (!widget.alive.value) {
      _detachControllers();
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _tick.value++;
        });
      } else if (mounted) {
        _tick.value++;
      }
    }
  }

  @override
  void dispose() {
    widget.alive.removeListener(_onAliveChanged);
    _detachControllers();
    final tick = _tick;
    WidgetsBinding.instance.addPostFrameCallback((_) => tick.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final diameter = math.min(math.min(screen.width - 32, screen.height - 200), 360.0).clamp(120.0, 360.0);
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => Navigator.of(context).pop(),
        child: SafeArea(
          child: ListenableBuilder(
            listenable: _listenable,
            builder: (context, _) {
              final alive = widget.alive.value;
              final d = alive ? widget.desktop : null;
              final m = alive ? widget.mobile : null;
              final playing = d != null ? d.playing : (m?.value.isPlaying ?? false);
              final rawDur = d != null ? d.duration : (m?.value.duration ?? Duration.zero);
              final totalMs = rawDur.inMilliseconds > 0 ? rawDur.inMilliseconds : widget.durationMs;
              final rawPos = d != null ? d.position : (m?.value.position ?? Duration.zero);
              final posMs = _scrub != null
                  ? (_scrub! * totalMs).round().clamp(0, totalMs)
                  : rawPos.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 0);
              final progress = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;
              final sp = VideoNotePlayback.instance.speed;
              final primary = Theme.of(context).colorScheme.primary;

              return Stack(
                children: [
                  Positioned(
                    top: 12,
                    right: 12,
                    child: IconButton.filledTonal(
                      tooltip: 'Закрыть',
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GestureDetector(
                          onTap: alive ? widget.onTogglePlayPause : null,
                          child: SizedBox(
                            width: diameter,
                            height: diameter,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Positioned.fill(
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: ClipOval(
                                      child: _buildVideoNoteVisual(
                                        desktop: d,
                                        mobile: m,
                                        active: alive,
                                        thumb: widget.thumb,
                                      ),
                                    ),
                                  ),
                                ),
                                if (progress > 0)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        painter: _RingPainter(progress: progress, color: primary),
                                      ),
                                    ),
                                  ),
                                if (!playing)
                                  Container(
                                    width: 64,
                                    height: 64,
                                    decoration: const BoxDecoration(color: Color(0x7A000000), shape: BoxShape.circle),
                                    child: const Icon(Icons.play_arrow_rounded, size: 42, color: Colors.white),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        GestureDetector(
                          onTap: () {},
                          child: Container(
                            width: math.min(screen.width - 32, 380.0),
                            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                            decoration: BoxDecoration(
                              color: const Color(0xCC16191F),
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: playing ? 'Пауза' : 'Воспроизвести',
                                  color: Colors.white,
                                  onPressed: alive ? widget.onTogglePlayPause : null,
                                  icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      trackHeight: 3,
                                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                    ),
                                    child: Slider(
                                      value: progress,
                                      activeColor: primary,
                                      inactiveColor: Colors.white24,
                                      onChanged: !alive || totalMs <= 0
                                          ? null
                                          : (v) {
                                              _scrubSeq++;
                                              setState(() => _scrub = v);
                                            },
                                      onChangeEnd: !alive || totalMs <= 0
                                          ? null
                                          : (v) async {
                                              final seq = ++_scrubSeq;
                                              final target = Duration(milliseconds: (v * totalMs).round());
                                              await widget.onSeek(target);
                                              if (mounted && seq == _scrubSeq) setState(() => _scrub = null);
                                            },
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${formatDuration(posMs)} / ${formatDuration(totalMs)}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _SpeedPill(speed: sp, onTap: widget.onCycleSpeed, onSelect: widget.onSetSpeed),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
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
