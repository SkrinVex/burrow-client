/// Ссылки на свои серверы Burrow: профиль /u/…, публичный чат /c/…, приглашение /join/….
library;

/// Ссылка ведёт на один из серверов, где есть аккаунт, и это профиль, чат или приглашение.
/// [domains] — домены аккаунтов на устройстве (у локального сервера бывает порт: 127.0.0.1:8080).
bool isBurrowLink(Uri u, Iterable<String> domains) {
  if (!const {'http', 'https', 'burrow'}.contains(u.scheme) || u.host.isEmpty) return false;
  final host = u.hasPort ? '${u.host}:${u.port}' : u.host;
  final seg = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if (seg.length != 2 || !const {'u', 'c', 'join'}.contains(seg.first)) return false;
  return domains.any((d) => d.toLowerCase() == host.toLowerCase() || d.toLowerCase() == u.host.toLowerCase());
}

/// Открыть ссылку Burrow внутри приложения. true — открыли, браузер не нужен.
/// Пока заглушка: переходы на профили, чаты и приглашения подключаются отдельно.
Future<bool> openBurrowLink(Uri uri) async => false;
