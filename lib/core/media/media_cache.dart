import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';

/// Скачанные вложения: `<папка данных>/media/<аккаунт>/<id>`. Папка приложения,
/// а не «Загрузки»: другие приложения её не видят. При выходе удаляется.
class MediaCache {
  MediaCache(this._api, this.accountId, {Future<Directory> Function()? root})
    : _root = root ?? getApplicationSupportDirectory;

  final ApiClient _api;
  final String accountId;
  final Future<Directory> Function() _root;
  final _inflight = <String, Future<File>>{};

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

  Future<File> _path(String mediaId, {bool avatar = false}) async =>
      File('${(await dirFor(accountId, root: _root)).path}/${avatar ? '$avatarsDir/' : ''}${_safe(mediaId)}');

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
    return _inflight[mediaId] ??= () async {
      try {
        final f = await _path(mediaId, avatar: avatar);
        if (await f.exists()) return f;
        await f.parent.create(recursive: true);
        await _api.download(mediaId, f.path, onProgress: onProgress);
        return f;
      } finally {
        unawaited(Future(() => _inflight.remove(mediaId)));
      }
    }();
  }

  /// Лежит ли файл в папке аватарок (пути на Windows — с обратной чертой).
  static bool isAvatar(String path) => path.split(RegExp(r'[/\\]')).contains(avatarsDir);

  /// «Очистить кеш»: скачанные фото и файлы, но не аватарки.
  static Future<void> clearFiles(String accountId) async {
    final d = await dirFor(accountId);
    if (!await d.exists()) return;
    await for (final e in d.list(followLinks: false)) {
      if (e is Directory && e.path.split(RegExp(r'[/\\]')).last == avatarsDir) continue;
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
