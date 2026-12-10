import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/media/prepare.dart';
import 'attachments.dart' show formatSize, iconFor;

/// Один файл, который сейчас грузится (или уже загружен) перед отправкой.
class PendingUpload {
  PendingUpload(this.name, this.mime, {this.preview});

  String name;
  String mime;
  final File? preview; // локальная картинка для миниатюры
  double progress = 0;
  Attachment? done;
  String? error;
  final cancel = CancelToken();
}

/// Загрузки, привязанные к полю ввода: выбор файлов, подготовка (фото без EXIF),
/// отправка на сервер с прогрессом, отмена.
class Uploads extends ChangeNotifier {
  Uploads(this.api, {this.maxFileMb = 0});

  final ApiClient? api;
  final int maxFileMb;
  final items = <PendingUpload>[];

  bool get isEmpty => items.isEmpty;
  bool get busy => items.any((u) => u.done == null && u.error == null);
  List<Attachment> get ready => [
    for (final u in items)
      if (u.done != null) u.done!,
  ];

  /// Выбрать и начать грузить. [media] — фото/видео (фото пережимаются), иначе любые файлы как есть.
  Future<void> pick({required bool media}) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(type: media ? FileType.media : FileType.any);
    } catch (e) {
      debugPrint('picker: $e');
      return;
    }
    for (final f in files.take(10 - items.length)) {
      unawaited(addFile(f, asFile: !media));
    }
  }

  Future<void> addFile(PlatformFile pf, {required bool asFile}) async {
    var path = pf.path;
    File? copy;
    if (path == null) {
      // Android может отдать content:// — копируем во временную папку приложения.
      final tmp = await getTemporaryDirectory();
      copy = File('${tmp.path}/pick-${DateTime.now().microsecondsSinceEpoch}-${pf.name.hashCode}');
      await pf.xFile.saveTo(copy.path);
      path = copy.path;
    }
    final mimeGuess = await detectMime(File(path));
    final u = PendingUpload(pf.name, mimeGuess, preview: !asFile && mimeGuess.startsWith('image/') ? File(path) : null);
    items.add(u);
    notifyListeners();
    try {
      final prepared = await prepareForUpload(File(path), asFile: asFile, tmpDir: await getTemporaryDirectory());
      final name = prepared.temporary ? _jpgName(pf.name) : pf.name;
      u
        ..name = name
        ..mime = prepared.mime;
      final size = await prepared.file.length();
      if (maxFileMb > 0 && size > maxFileMb << 20) {
        throw ApiException(413, 'file_too_large', 'Файл больше $maxFileMb МБ — лимит этого сервера');
      }
      try {
        u.done = await api!.upload(
          prepared.file,
          name: name,
          mime: prepared.mime,
          cancel: u.cancel,
          onProgress: (sent, total) {
            u.progress = total > 0 ? sent / total : 0;
            notifyListeners();
          },
        );
      } finally {
        if (prepared.temporary) unawaited(prepared.file.delete().then((_) {}, onError: (_) {}));
      }
    } on ApiException catch (e) {
      if (!u.cancel.isCancelled) u.error = e.message;
    } catch (e) {
      if (!u.cancel.isCancelled) u.error = 'Не удалось подготовить файл';
      debugPrint('upload: $e');
    } finally {
      if (copy != null) unawaited(copy.delete().then((_) {}, onError: (_) {}));
    }
    notifyListeners();
  }

  static String _jpgName(String n) => '${n.contains('.') ? n.substring(0, n.lastIndexOf('.')) : n}.jpg';

  void remove(PendingUpload u) {
    u.cancel.cancel();
    items.remove(u);
    notifyListeners();
  }

  void clear() {
    for (final u in items) {
      if (u.done == null) u.cancel.cancel();
    }
    items.clear();
    notifyListeners();
  }
}

/// Полоса загружаемых файлов над полем ввода.
class UploadStrip extends StatelessWidget {
  const UploadStrip({super.key, required this.uploads});

  final Uploads uploads;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        itemCount: uploads.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final u = uploads.items[i];
          final tile = ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: 82,
              color: t.colorScheme.surfaceContainerHigh,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (u.preview != null)
                    Image.file(
                      u.preview!,
                      fit: BoxFit.cover,
                      cacheWidth: 200,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(iconFor(u.mime), color: t.colorScheme.primary),
                          const SizedBox(height: 4),
                          Text(
                            u.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: t.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  if (u.error != null)
                    Container(
                      color: t.colorScheme.errorContainer.withValues(alpha: 0.92),
                      padding: const EdgeInsets.all(4),
                      alignment: Alignment.center,
                      child: Text(
                        u.error!,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onErrorContainer),
                      ),
                    )
                  else if (u.done == null)
                    Container(
                      color: Colors.black38,
                      alignment: Alignment.center,
                      child: SizedBox.square(
                        dimension: 32,
                        child: CircularProgressIndicator(
                          value: u.progress > 0 ? u.progress : null,
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Tooltip(message: '${u.name}${u.done != null ? ' · ${formatSize(u.done!.size)}' : ''}', child: tile),
              Positioned(
                right: -6,
                top: -6,
                child: IconButton.filledTonal(
                  tooltip: 'Убрать',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  style: IconButton.styleFrom(minimumSize: const Size(26, 26), padding: EdgeInsets.zero),
                  onPressed: () => uploads.remove(u),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
