/// Версия приложения и проверка совместимости с сервером.
///
/// Каждый запрос к API несёт заголовок `X-Burrow-Client: android/0.1.54`. Сервер с порогом
/// `client.min_version` отвечает старым версиям `426 client_outdated` — тогда приложение
/// показывает экран обновления вместо чатов этого сервера. `client.latest_version` из
/// `/.well-known/burrow` — только мягкое предложение обновиться.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'api/api_client.dart' show ApiClient;

/// Версия сборки: CI передаёт `--dart-define=BURROW_VERSION=0.1.54`.
const appVersion = String.fromEnvironment('BURROW_VERSION', defaultValue: '0.1-dev');

/// Где скачать приложение, если сервер не назвал свою ссылку.
const defaultDownloadUrl = 'https://github.com/SkrinVex/burrow-client/releases/latest';

/// Версия вида 0.1.54. Сборка разработчика (`0.1-dev`) версии не имеет.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  static final _re = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,9})$');

  /// null — не версия (пусто, `dev`, `0.1-dev`, мусор).
  static AppVersion? tryParse(String? s) {
    final m = _re.firstMatch(s?.trim() ?? '');
    if (m == null) return null;
    return AppVersion(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(AppVersion o) => major != o.major
      ? major.compareTo(o.major)
      : minor != o.minor
      ? minor.compareTo(o.minor)
      : patch.compareTo(o.patch);

  bool operator <(AppVersion o) => compareTo(o) < 0;

  @override
  bool operator ==(Object other) => other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// Версия этой сборки; null — сборка разработчика, сервер её не останавливает.
final AppVersion? currentVersion = AppVersion.tryParse(appVersion);

/// Эта сборка старее [version]. Сборка разработчика и неверная версия — никогда.
bool olderThan(String? version, {AppVersion? mine}) {
  final me = mine ?? currentVersion;
  final v = AppVersion.tryParse(version);
  return me != null && v != null && me < v;
}

/// Имя заголовка с версией приложения.
const clientHeaderName = 'X-Burrow-Client';

/// Значение заголовка: `android/0.1.54`, `linux/dev`.
final String clientHeader = '${kIsWeb ? 'web' : Platform.operatingSystem}/${currentVersion ?? 'dev'}';

/// Сервер не пускает эту версию: что показать человеку.
@immutable
class OutdatedInfo {
  const OutdatedInfo({required this.minVersion, this.downloadUrl, this.directUpdates = true, this.message = ''});

  /// Тело ошибки `client_outdated` (`{"code", "message", "min_version", "download_url"}`).
  factory OutdatedInfo.fromError(Map<dynamic, dynamic> err) {
    final url = err['download_url'];
    return OutdatedInfo(
      minVersion: err['min_version'] is String ? err['min_version'] as String : '',
      directUpdates: err['direct_updates'] != false,
      downloadUrl: url is String && safeDownloadUrl(url) ? url : null,
      message: err['message'] is String ? err['message'] as String : '',
    );
  }

  final String minVersion;
  final String? downloadUrl;
  final bool directUpdates;
  final String message;

  String get url => downloadUrl ?? defaultDownloadUrl;

  // По значению: повторный такой же отказ не перерисовывает экран.
  @override
  bool operator ==(Object other) =>
      other is OutdatedInfo &&
      other.minVersion == minVersion &&
      other.downloadUrl == downloadUrl &&
      other.directUpdates == directUpdates &&
      other.message == message;

  @override
  int get hashCode => Object.hash(minVersion, downloadUrl, directUpdates, message);
}

/// Ссылку на скачивание открываем только по https: сервер не подсунет `intent:` или `file:`.
/// http — только для своего компьютера и локальной сети: по открытой сети файл подменили бы в пути.
bool safeDownloadUrl(String s) {
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty) return false;
  return u.scheme == 'https' || (u.scheme == 'http' && ApiClient.isLocalHost(u.host.toLowerCase()));
}

/// Серверы, которые отказали этой версии: ключ — адрес API аккаунта.
/// Пишут ApiClient и SyncEngine, читает экран обновления.
class ClientOutdated {
  ClientOutdated._();

  static final notifier = ValueNotifier<Map<String, OutdatedInfo>>(const {});

  static String _key(String apiBase) => apiBase.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');

  static OutdatedInfo? of(String apiBase) => notifier.value[_key(apiBase)];

  static void report(String apiBase, OutdatedInfo info) {
    final k = _key(apiBase);
    if (notifier.value[k] == info) return;
    notifier.value = {...notifier.value, k: info};
  }

  /// Забыть отказ: «Проверить снова» или сервер снова пустил.
  static void clear(String apiBase) {
    final k = _key(apiBase);
    if (!notifier.value.containsKey(k)) return;
    notifier.value = {...notifier.value}..remove(k);
  }
}
