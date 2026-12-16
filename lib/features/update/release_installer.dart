import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path_provider/path_provider.dart';

import '../../core/app_version.dart';

const _repo = 'SkrinVex/burrow-client';
const _maxBytes = 256 * 1024 * 1024;
const _bridge = MethodChannel('burrow/updates');

enum ReleaseTarget {
  androidArm64('.apk'),
  androidArm('-armv7.apk'),
  windowsX64('-windows-x64-setup.exe');

  const ReleaseTarget(this.suffix);
  final String suffix;

  static ReleaseTarget? forAbi(Abi abi) => switch (abi) {
    Abi.androidArm64 => androidArm64,
    Abi.androidArm => androidArm,
    Abi.windowsX64 => windowsX64,
    _ => null,
  };
}

class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;
}

class ReleaseAsset {
  const ReleaseAsset._(this.version, this.name, this.size, this.digest);
  final AppVersion version;
  final String name;
  final int size;
  final String digest;

  Uri get url => Uri.https('github.com', '/$_repo/releases/download/v$version/$name');

  // Ни адрес файла, ни контрольная сумма не приходят с сервера чата.
  static ReleaseAsset parse(
    Map<String, dynamic> release,
    ReleaseTarget target, {
    AppVersion? current,
    AppVersion? minimum,
  }) {
    final tag = release['tag_name'];
    final version = tag is String && tag.startsWith('v') ? AppVersion.tryParse(tag.substring(1)) : null;
    if (version == null || tag != 'v$version' || release['draft'] != false || release['prerelease'] != false) {
      throw const UpdateFailure('Не удалось подтвердить версию релиза.');
    }
    if ((current != null && !(current < version)) || (minimum != null && version < minimum)) {
      throw const UpdateFailure('Нужная версия ещё не опубликована на GitHub.');
    }
    final name = 'Burrow-$version${target.suffix}';
    for (final asset in release['assets'] as List) {
      if (asset['name'] != name) continue;
      final size = asset['size'];
      final digest = asset['digest'];
      if (size is int &&
          size > 0 &&
          size <= _maxBytes &&
          digest is String &&
          RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
        return ReleaseAsset._(version, name, size, digest);
      }
    }
    throw const UpdateFailure('В релизе нет проверяемого установщика для этого устройства.');
  }

  Future<bool> matches(File file) async =>
      await file.length() == size && 'sha256:${await sha256.bind(file.openRead()).single}' == digest;
}

class ReleaseDownload {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _client.close(force: true);
  }

  Future<HttpClientResponse> _get(Uri url) async {
    for (int n = 0; n < 5; n++) {
      if (_cancelled) throw const UpdateFailure('Загрузка отменена.');
      final request = await _client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 25));
      if (response.statusCode == 200) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) break;
      final next = url.resolve(location);
      if (next.scheme != 'https' ||
          next.userInfo.isNotEmpty ||
          next.port != 443 ||
          !{
            'github.com',
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(next.host)) {
        break;
      }
      await response.drain<void>().timeout(const Duration(seconds: 10));
      url = next;
    }
    throw const UpdateFailure('Файл недоступен. Попробуйте позже или откройте страницу релиза.');
  }

  Future<DownloadedRelease> fetch(ReleaseTarget target, AppVersion? minimum, void Function(double) progress) async {
    Directory? temporary;
    try {
      final metadata = await _get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'));
      final bytes = BytesBuilder(copy: false);
      await for (final part in metadata.timeout(const Duration(seconds: 20))) {
        if (bytes.length + part.length > 1024 * 1024) throw const UpdateFailure('Некорректный ответ GitHub.');
        bytes.add(part);
      }
      final asset = ReleaseAsset.parse(
        jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>,
        target,
        current: currentVersion,
        minimum: minimum,
      );
      final cache = await getApplicationCacheDirectory();
      final root = await Directory('${cache.path}/updates').create(recursive: true);
      // Не удаляем текущий установщик из-под системного окна установки.
      await for (final entry in root.list(followLinks: false)) {
        if (entry is Directory && DateTime.now().difference((await entry.stat()).modified).inDays >= 1) {
          try {
            await entry.delete(recursive: true);
          } on FileSystemException {
            /* Установщик ещё занят. */
          }
        }
      }
      final dir = await root.createTemp('release-');
      temporary = dir;
      final file = File('${dir.path}/${asset.name}');
      final response = await _get(asset.url);
      var received = 0;
      await response
          .timeout(const Duration(seconds: 30))
          .map((chunk) {
            received += chunk.length;
            if (_cancelled || received > asset.size) throw const UpdateFailure('Загрузка прервана.');
            progress(received / asset.size);
            return chunk;
          })
          .pipe(file.openWrite());
      if (!await asset.matches(file)) throw const UpdateFailure('Файл повреждён. Повторите загрузку.');
      if (_cancelled) throw const UpdateFailure('Загрузка отменена.');
      temporary = null;
      return DownloadedRelease._(asset, file);
    } finally {
      _client.close(force: true);
      if (temporary != null) await temporary.delete(recursive: true);
    }
  }
}

class DownloadedRelease {
  const DownloadedRelease._(this.asset, this.file);
  final ReleaseAsset asset;
  final File file;

  Future<bool> get canInstall async => !Platform.isAndroid || await _bridge.invokeMethod<bool>('canInstall') == true;

  Future<void> requestPermission() => _bridge.invokeMethod<void>('requestPermission');

  Future<void> install() async {
    if (!await asset.matches(file)) throw const UpdateFailure('Файл изменён. Повторите загрузку.');
    if (Platform.isAndroid) {
      await _bridge.invokeMethod<void>('install', file.path);
    } else if (Platform.isWindows) {
      await Process.start(file.path, const [], workingDirectory: file.parent.path, mode: ProcessStartMode.detached);
    }
  }
}
