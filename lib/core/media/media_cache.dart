import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';
import '../api/models.dart';

/// Скачанные вложения: `<папка данных>/media/<аккаунт>/<id>`. Папка приложения,
/// а не «Загрузки»: другие приложения её не видят. При выходе удаляется.
class MediaCache {
  MediaCache(this._api, this.accountId, {Future<Directory> Function()? root})
    : _root = root ?? getApplicationSupportDirectory;

  final ApiClient _api;
  final String accountId;
  final Future<Directory> Function() _root;
  final _inflight = <String, Future<File>>{};
  final _thumbInflight = <String, Future<File?>>{};

  // Без «:» — в именах файлов Windows он запрещён (а id аккаунта — «имя:сервер»).
  static String _safe(String s) {
    final t = s.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    // «..» и пустое имя не должны выводить за пределы папки кеша.
    return t.isEmpty || t.startsWith('.') ? '_$t' : t;
  }

  static Future<Directory> dirFor(String accountId, {Future<Directory> Function()? root}) async =>
      Directory('${(await (root ?? getApplicationSupportDirectory)()).path}/media/${_safe(accountId)}');

  /// Аватарки лежат отдельно: «Очистить кеш» их не трогает, иначе без сети все станут буквами.
  static const avatarsDir = 'avatars';
  static const thumbsDir = 'thumbs';

  static const pendingDir = 'pending-recordings';

  static bool isPending(String id) => id.startsWith('recording-');

  Future<File> _path(String mediaId, {bool avatar = false}) async {
    final dir = await dirFor(accountId, root: _root);
    final folder = avatar
        ? '$avatarsDir/'
        : isPending(mediaId)
        ? '$pendingDir/'
        : '';
    return File('${dir.path}/$folder${_safe(mediaId)}');
  }

  /// До записи в outbox копируем файл из временной папки в хранилище аккаунта.
  Future<void> stageRecording(String id, File source) async {
    assert(isPending(id));
    final target = await _path(id);
    await target.parent.create(recursive: true);
    await source.copy(target.path);
  }

  Future<void> discardRecording(String id) async {
    if (!isPending(id)) return;
    try {
      await (await _path(id)).delete();
    } on FileSystemException {
      // Уже удалён или ещё открыт проигрывателем.
    }
  }

  /// Сохраняем локальную копию под серверным ID до смены ссылки в базе.
  Future<Attachment> uploadRecording(String id, {required String name, required String mime}) async {
    final source = await cached(id);
    if (source == null) throw ApiException(404, 'missing_recording', 'Файл записи не найден');
    final result = await _api.upload(source, name: name, mime: mime);
    final target = await _path(result.id);
    if (!await target.exists()) {
      final tmp = File('${target.path}.$id.tmp');
      try {
        await source.copy(tmp.path);
        await tmp.rename(target.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    }
    return result;
  }

  Future<File> _thumbPath(String mediaId) async =>
      File('${(await dirFor(accountId, root: _root)).path}/$thumbsDir/${_safe(mediaId)}.jpg');

  /// Уже скачан?
  Future<File?> cached(String mediaId, {bool avatar = false}) async {
    final f = await _path(mediaId, avatar: avatar);
    if (await f.exists()) return f;
    // Аватарка, скачанная прежними версиями в общую папку.
    if (avatar) {
      final old = await _path(mediaId);
      if (await old.exists()) return old;
    }
    return null;
  }

  /// Файл на диске; скачивается один раз, даже если его просят несколько виджетов.
  Future<File> get(String mediaId, {void Function(int got, int total)? onProgress, bool avatar = false}) {
    final key = avatar ? 'avatar:$mediaId' : mediaId;
    return _inflight[key] ??= () async {
      try {
        final f = await _path(mediaId, avatar: avatar);
        if (await f.exists()) return f;
        if (isPending(mediaId)) throw ApiException(404, 'missing_recording', 'Файл записи не найден');
        await f.parent.create(recursive: true);
        await _api.download(mediaId, f.path, onProgress: onProgress);
        return f;
      } finally {
        unawaited(Future(() => _inflight.remove(key)));
      }
    }();
  }

  /// Миниатюра видео или изображения (`/media/{id}/thumb` либо отдельное вложение [thumbMediaId]).
  Future<File?> getThumb(String mediaId, {String? thumbMediaId}) {
    final key = thumbMediaId != null && thumbMediaId.isNotEmpty ? '$mediaId:$thumbMediaId' : mediaId;
    return _thumbInflight[key] ??= () async {
      try {
        if (thumbMediaId != null && thumbMediaId.isNotEmpty) {
          try {
            return await get(thumbMediaId);
          } catch (_) {}
        }
        if (isPending(mediaId)) return null;
        final f = await _thumbPath(mediaId);
        if (await f.exists()) return f;
        await f.parent.create(recursive: true);
        final ok = await _api.downloadThumb(mediaId, f.path);
        return ok && await f.exists() ? f : null;
      } catch (_) {
        return null;
      } finally {
        unawaited(Future(() => _thumbInflight.remove(key)));
      }
    }();
  }

  /// Лежит ли файл в папке аватарок (пути на Windows — с обратной чертой).
  static bool isAvatar(String path) => path.split(RegExp(r'[/\\]')).contains(avatarsDir);

  static bool isRecording(String path) => path.split(RegExp(r'[/\\]')).contains(pendingDir);

  /// При очистке кеша сохраняем аватарки и записи, ожидающие отправки.
  static Future<void> clearFiles(String accountId, {Future<Directory> Function()? root}) async {
    final d = await dirFor(accountId, root: root);
    if (!await d.exists()) return;
    await for (final e in d.list(followLinks: false)) {
      if (e is Directory) {
        final name = e.path.split(RegExp(r'[/\\]')).last;
        if (name == avatarsDir || name == pendingDir) continue;
      }
      await e.delete(recursive: true);
    }
  }

  /// Стереть все скачанные файлы аккаунта (при выходе).
  static Future<void> wipe(String accountId) async {
    final d = await dirFor(accountId);
    if (await d.exists()) await d.delete(recursive: true);
    // Папка из прошлых версий, где «:» в имени ещё оставался (Android, Linux).
    if (!Platform.isWindows) {
      final old = Directory('${d.parent.path}/${accountId.replaceAll(RegExp(r'[^A-Za-z0-9_.:-]'), '_')}');
      if (old.path != d.path && await old.exists()) await old.delete(recursive: true);
    }
  }
}
