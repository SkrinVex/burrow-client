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

  Future<File> _path(String mediaId) async => File('${(await dirFor(accountId, root: _root)).path}/${_safe(mediaId)}');

  /// Уже скачан?
  Future<File?> cached(String mediaId) async {
    final f = await _path(mediaId);
    return await f.exists() ? f : null;
  }

  /// Файл на диске; скачивается один раз, даже если его просят несколько виджетов.
  Future<File> get(String mediaId, {void Function(int got, int total)? onProgress}) {
    return _inflight[mediaId] ??= () async {
      try {
        final f = await _path(mediaId);
        if (await f.exists()) return f;
        await f.parent.create(recursive: true);
        await _api.download(mediaId, f.path, onProgress: onProgress);
        return f;
      } finally {
        unawaited(Future(() => _inflight.remove(mediaId)));
      }
    }();
  }

  /// Стереть все скачанные файлы аккаунта.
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
