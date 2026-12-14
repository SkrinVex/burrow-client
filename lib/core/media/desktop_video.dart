import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Контроллер десктопного видеоплеера (Linux GStreamer / Windows Media Foundation)
/// поверх внешней текстуры Flutter (`burrow/media_player`).
class DesktopVideoController extends ChangeNotifier {
  DesktopVideoController(this.file, {this.looping = false, bool muted = false, double initialSpeed = 1.0})
    : _volume = muted ? 0.0 : 1.0,
      _speed = initialSpeed;

  static const _ch = MethodChannel('burrow/media_player');
  static final _instances = <int, DesktopVideoController>{};
  static bool _handlerSet = false;

  static void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method != 'state' || call.arguments is! Map) return;
      final m = call.arguments as Map;
      final id = (m['id'] as num?)?.toInt();
      if (id == null) return;
      _instances[id]?._onState(m);
    });
  }

  final File file;
  int? _id;
  int? textureId;
  bool initialized = false;
  bool playing = false;
  bool completed = false;
  bool looping;
  double _volume;
  double _speed;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Size size = Size.zero;
  String? error;
  bool _disposed = false;

  double get volume => _volume;
  double get speed => _speed;

  double get aspectRatio {
    if (size.width > 0 && size.height > 0) return size.width / size.height;
    return 16 / 9;
  }

  Future<void> initialize() async {
    if (_disposed) return;
    _ensureHandler();
    var timedOut = false;
    final createFuture = _ch.invokeMapMethod<String, dynamic>('create', {
      'path': file.path,
      'looping': looping,
      'muted': _volume <= 0.001,
      'speed': _speed,
    });
    unawaited(
      createFuture.then((res) {
        if (timedOut || _disposed) {
          final createdId = (res?['id'] as num?)?.toInt();
          if (createdId != null) {
            unawaited(_ch.invokeMethod<void>('dispose', {'id': createdId}).catchError((_) {}));
          }
        }
      }, onError: (_) {}),
    );
    final Map<String, dynamic>? res;
    try {
      res = await createFuture.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      timedOut = true;
      rethrow;
    }
    if (_disposed) return;
    final id = (res?['id'] as num?)?.toInt();
    final tex = (res?['textureId'] as num?)?.toInt();
    if (id == null || tex == null) {
      throw StateError('Не удалось открыть видео');
    }
    _id = id;
    textureId = tex;
    _instances[id] = this;
    final w = (res?['width'] as num?)?.toDouble() ?? 0;
    final h = (res?['height'] as num?)?.toDouble() ?? 0;
    if (w > 0 && h > 0) size = Size(w, h);
    final dur = (res?['durationMs'] as num?)?.toInt() ?? 0;
    if (dur > 0) duration = Duration(milliseconds: dur);
    initialized = true;
    notifyListeners();
  }

  void _onState(Map<dynamic, dynamic> m) {
    if (_disposed) return;
    final w = (m['width'] as num?)?.toDouble() ?? 0;
    final h = (m['height'] as num?)?.toDouble() ?? 0;
    if (w > 0 && h > 0) size = Size(w, h);
    final dur = (m['durationMs'] as num?)?.toInt() ?? 0;
    if (dur > 0) duration = Duration(milliseconds: dur);
    final pos = (m['positionMs'] as num?)?.toInt() ?? 0;
    position = Duration(milliseconds: pos < 0 ? 0 : pos);
    playing = m['playing'] == true;
    completed = m['completed'] == true;
    final err = m['error'];
    if (err is String && err.isNotEmpty) error = err;
    notifyListeners();
  }

  Future<void> play() async {
    final id = _id;
    if (id == null || _disposed) return;
    await _ch.invokeMethod<void>('play', {'id': id});
  }

  Future<void> pause() async {
    final id = _id;
    if (id == null || _disposed) return;
    await _ch.invokeMethod<void>('pause', {'id': id});
  }

  Future<void> seekTo(Duration to) async {
    final id = _id;
    if (id == null || _disposed) return;
    position = to;
    notifyListeners();
    await _ch.invokeMethod<void>('seek', {'id': id, 'positionMs': to.inMilliseconds < 0 ? 0 : to.inMilliseconds});
  }

  Future<void> setPlaybackSpeed(double speed) async {
    _speed = speed;
    final id = _id;
    if (id == null || _disposed) return;
    notifyListeners();
    await _ch.invokeMethod<void>('setSpeed', {'id': id, 'speed': speed});
  }

  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    final id = _id;
    if (id == null || _disposed) return;
    notifyListeners();
    await _ch.invokeMethod<void>('setVolume', {'id': id, 'volume': _volume});
  }

  Future<void> setLooping(bool looping) async {
    this.looping = looping;
    final id = _id;
    if (id == null || _disposed) return;
    notifyListeners();
    await _ch.invokeMethod<void>('setLooping', {'id': id, 'looping': looping});
  }

  @override
  void dispose() {
    _disposed = true;
    final id = _id;
    _id = null;
    if (id != null) {
      _instances.remove(id);
      unawaited(_ch.invokeMethod<void>('dispose', {'id': id}).catchError((_) {}));
    }
    super.dispose();
  }
}
