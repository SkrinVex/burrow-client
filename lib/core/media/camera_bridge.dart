import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Описание камеры, доступной на устройстве.
class CameraDeviceInfo {
  const CameraDeviceInfo({required this.id, required this.label, this.facing = 'front'});

  factory CameraDeviceInfo.fromMap(Map<dynamic, dynamic> m) => CameraDeviceInfo(
    id: m['id'] as String? ?? '',
    label: m['label'] as String? ?? 'Камера',
    facing: m['facing'] as String? ?? 'front',
  );

  final String id;
  final String label;
  final String facing;
}

/// Запущенная сессия предпросмотра или записи видеосообщения-кружка.
class VideoNoteSession {
  const VideoNoteSession({required this.textureId, required this.width, required this.height, required this.camera});

  final int textureId;
  final int width;
  final int height;
  final String camera;
}

/// Результат завершённой записи видеосообщения-кружка.
class VideoNoteResult {
  const VideoNoteResult({
    required this.videoFile,
    this.thumbFile,
    required this.durationMs,
    required this.width,
    required this.height,
  });

  final File videoFile;
  final File? thumbFile;
  final int durationMs;
  final int width;
  final int height;
}

/// Мост к камере для съёмки фото (вложения) и записи кружков (`burrow/camera`).
class CameraBridge {
  CameraBridge._();

  static const _ch = MethodChannel('burrow/camera');

  static Future<List<CameraDeviceInfo>> listCameras() async {
    try {
      final raw = await _ch.invokeListMethod<dynamic>('listCameras');
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map) CameraDeviceInfo.fromMap(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Делает фотографию с камеры на мобильном или через диалог веб-камеры на ПК.
  static Future<File?> takePhoto(BuildContext context) async {
    if (Platform.isAndroid || Platform.isIOS) {
      final picked = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 92);
      if (picked == null) return null;
      return File(picked.path);
    }
    if (!context.mounted) return null;
    return showDialog<File?>(context: context, builder: (_) => const _DesktopCameraDialog());
  }

  static Future<VideoNoteSession> startVideoNote({String camera = 'front', int maxDurationMs = 60000}) async {
    final raw = await _ch.invokeMapMethod<String, dynamic>('startVideoNote', {
      'camera': camera,
      'maxDurationMs': maxDurationMs,
    });
    final tex = (raw?['textureId'] as num?)?.toInt();
    if (tex == null) {
      throw PlatformException(code: 'camera_error', message: 'Не удалось запустить камеру');
    }
    return VideoNoteSession(
      textureId: tex,
      width: (raw?['width'] as num?)?.toInt() ?? 480,
      height: (raw?['height'] as num?)?.toInt() ?? 480,
      camera: raw?['camera'] as String? ?? camera,
    );
  }

  static Future<VideoNoteSession?> flipCamera({VideoNoteSession? current}) async {
    final raw = await _ch.invokeMapMethod<String, dynamic>('flipCamera');
    if (raw == null) return current;
    final tex = (raw['textureId'] as num?)?.toInt();
    final cam = raw['camera'] as String? ?? current?.camera ?? '';
    if (tex != null) {
      return VideoNoteSession(
        textureId: tex,
        width: (raw['width'] as num?)?.toInt() ?? current?.width ?? 480,
        height: (raw['height'] as num?)?.toInt() ?? current?.height ?? 480,
        camera: cam,
      );
    }
    if (current == null) return null;
    return VideoNoteSession(textureId: current.textureId, width: current.width, height: current.height, camera: cam);
  }

  static Future<VideoNoteResult?> stopVideoNote() async {
    final raw = await _ch.invokeMapMethod<String, dynamic>('stopVideoNote');
    final path = raw?['videoPath'] as String?;
    if (path == null || path.isEmpty) return null;
    final tpath = raw?['thumbPath'] as String?;
    return VideoNoteResult(
      videoFile: File(path),
      thumbFile: tpath != null && tpath.isNotEmpty ? File(tpath) : null,
      durationMs: (raw?['durationMs'] as num?)?.toInt() ?? 1000,
      width: (raw?['width'] as num?)?.toInt() ?? 480,
      height: (raw?['height'] as num?)?.toInt() ?? 480,
    );
  }

  static Future<void> cancelVideoNote() async {
    try {
      await _ch.invokeMethod<void>('cancelVideoNote');
    } catch (_) {}
  }

  static Future<VideoNoteSession> _startPreview({String? camera}) async {
    final raw = await _ch.invokeMapMethod<String, dynamic>('startPreview', {
      if (camera != null && camera.isNotEmpty) 'camera': camera,
    });
    final tex = (raw?['textureId'] as num?)?.toInt();
    if (tex == null) {
      throw PlatformException(code: 'no_camera', message: 'Камера не найдена');
    }
    return VideoNoteSession(
      textureId: tex,
      width: (raw?['width'] as num?)?.toInt() ?? 480,
      height: (raw?['height'] as num?)?.toInt() ?? 480,
      camera: raw?['camera'] as String? ?? '',
    );
  }

  static Future<void> _stopPreview() async {
    try {
      await _ch.invokeMethod<void>('stopPreview');
    } catch (_) {}
  }

  static Future<File?> _capturePhoto() async {
    final raw = await _ch.invokeMapMethod<String, dynamic>('capturePhoto');
    final path = raw?['path'] as String?;
    if (path == null || path.isEmpty) return null;
    return File(path);
  }
}

class _DesktopCameraDialog extends StatefulWidget {
  const _DesktopCameraDialog();

  @override
  State<_DesktopCameraDialog> createState() => _DesktopCameraDialogState();
}

class _DesktopCameraDialogState extends State<_DesktopCameraDialog> {
  List<CameraDeviceInfo> _cameras = const [];
  String? _selected;
  int? _textureId;
  int _previewW = 480;
  int _previewH = 480;
  int _openSeq = 0;
  bool _loading = true;
  bool _capturing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final cams = await CameraBridge.listCameras();
    if (!mounted) return;
    if (cams.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Камера не найдена. Проверьте подключение веб-камеры.';
      });
      return;
    }
    _cameras = cams;
    _selected = cams.first.id;
    await _openPreview(_selected!);
  }

  Future<void> _openPreview(String id) async {
    final seq = ++_openSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sess = await CameraBridge._startPreview(camera: id);
      if (!mounted || seq != _openSeq) {
        if (!mounted) unawaited(CameraBridge._stopPreview());
        return;
      }
      setState(() {
        _textureId = sess.textureId;
        _previewW = sess.width > 0 ? sess.width : 480;
        _previewH = sess.height > 0 ? sess.height : 480;
        _selected = sess.camera.isNotEmpty ? sess.camera : id;
        _loading = false;
      });
    } on PlatformException catch (e) {
      if (mounted && seq == _openSeq) {
        setState(() {
          _loading = false;
          _error = e.message ?? 'Не удалось открыть камеру';
        });
      }
    } catch (_) {
      if (mounted && seq == _openSeq) {
        setState(() {
          _loading = false;
          _error = 'Не удалось открыть камеру';
        });
      }
    }
  }

  Future<void> _shoot() async {
    if (_capturing || _textureId == null) return;
    setState(() => _capturing = true);
    try {
      final f = await CameraBridge._capturePhoto();
      if (!mounted) return;
      if (f != null) {
        Navigator.pop(context, f);
      } else {
        setState(() {
          _capturing = false;
          _error = 'Кадр с камеры ещё не готов';
        });
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _capturing = false;
          _error = e.message ?? 'Не удалось сделать снимок';
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(CameraBridge._stopPreview());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      title: const Text('Снимок с камеры'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_cameras.length > 1) ...[
              DropdownButtonFormField<String>(
                initialValue: _selected,
                decoration: const InputDecoration(labelText: 'Камера', isDense: true),
                items: [for (final c in _cameras) DropdownMenuItem(value: c.id, child: Text(c.label))],
                onChanged: (v) {
                  if (v != null && v != _selected) unawaited(_openPreview(v));
                },
              ),
              const SizedBox(height: 12),
            ],
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: 1,
                child: ColoredBox(
                  color: Colors.black,
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: t.textTheme.bodyMedium?.copyWith(color: Colors.white70),
                            ),
                          ),
                        )
                      : _textureId == null
                      ? const SizedBox.shrink()
                      : FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(
                            width: _previewW.toDouble(),
                            height: _previewH.toDouble(),
                            child: Texture(textureId: _textureId!),
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading || _capturing || _error != null ? null : _shoot,
          icon: const Icon(Icons.photo_camera_rounded, size: 18),
          label: const Text('Снять'),
        ),
      ],
    );
  }
}
