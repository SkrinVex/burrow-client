/// Ссылки на свои серверы Burrow: профиль /u/…, публичный чат /c/…, приглашение /join/….
library;

/// Что открывает ссылка.
enum BurrowLinkKind { user, chat, join }

/// Разобранная ссылка: https://{домен}/u/alice или burrow://{домен}/join/КОД.
class BurrowLink {
  const BurrowLink(this.kind, this.domain, this.value);

  final BurrowLinkKind kind;

  /// Хост сервера в нижнем регистре; у локального сервера с портом: 127.0.0.1:8080.
  final String domain;

  /// Имя пользователя, публичное имя чата (в нижнем регистре) или код приглашения.
  final String value;

  /// Хост без порта.
  String get host => domain.split(':').first;

  @override
  bool operator ==(Object other) =>
      other is BurrowLink && other.kind == kind && other.domain == domain && other.value == value;

  @override
  int get hashCode => Object.hash(kind, domain, value);

  @override
  String toString() => 'burrow://$domain/${_segment[kind]}/$value';
}

const _segment = {BurrowLinkKind.user: 'u', BurrowLinkKind.chat: 'c', BurrowLinkKind.join: 'join'};

// Те же правила, что на сервере: имя пользователя, публичное имя чата, код ссылки.
final _username = RegExp(r'^[A-Za-z0-9_]{3,32}$');
final _publicName = RegExp(r'^[a-z_][a-z0-9_]{4,31}$');
final _code = RegExp(r'^[A-Za-z0-9_\-]{16,64}$');

// Хост — только ASCII-домен (punycode тоже ASCII) или IPv4: без юникода, %XX, «@», точки в конце.
final _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');
final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
final _path = RegExp(r'^/(u|c|join)/([^/]+)/?$');

/// Длиннее ссылок Burrow не бывает с большим запасом; длинное — чужое или подделка.
const maxLinkLength = 512;

bool _validHost(String host) {
  if (host.isEmpty || host.length > 253) return false;
  if (_ipv4.hasMatch(host)) return host.split('.').every((p) => int.parse(p) <= 255);
  final labels = host.split('.');
  return labels.every(_label.hasMatch) && !RegExp(r'^\d+$').hasMatch(labels.last);
}

/// Разбирает ссылку Burrow любого сервера; null — это не профиль, не чат и не приглашение.
/// http(s)-ссылки годятся только вместе с проверкой домена ([isBurrowLink]): по виду
/// пути /u/… сайт Burrow от чужого сайта не отличить.
///
/// Строго: схема burrow/http/https, хост — ASCII-домен или IPv4 без логина и пароля,
/// порт 1–65535, путь ровно /u|c|join/значение (хвостовой «/» можно), значение — по правилам сервера.
/// Запрос и якорь не используются.
BurrowLink? parseBurrowLink(Uri u) {
  if (!const {'http', 'https', 'burrow'}.contains(u.scheme.toLowerCase())) return null;
  if (u.userInfo.isNotEmpty || !u.hasAuthority || u.toString().length > maxLinkLength) return null;
  final host = u.host.toLowerCase();
  if (!_validHost(host)) return null;
  if (u.hasPort && (u.port < 1 || u.port > 65535)) return null;
  final m = _path.firstMatch(u.path);
  if (m == null) return null;
  final kind = switch (m.group(1)) {
    'u' => BurrowLinkKind.user,
    'c' => BurrowLinkKind.chat,
    _ => BurrowLinkKind.join,
  };
  String value;
  try {
    value = Uri.decodeComponent(m.group(2)!);
  } catch (_) {
    return null; // битое %XX
  }
  if (kind != BurrowLinkKind.join && value.startsWith('@')) value = value.substring(1);
  final ok = switch (kind) {
    BurrowLinkKind.user => _username.hasMatch(value),
    BurrowLinkKind.chat => _publicName.hasMatch(value = value.toLowerCase()),
    BurrowLinkKind.join => _code.hasMatch(value),
  };
  if (!ok) return null;
  return BurrowLink(kind, u.hasPort ? '$host:${u.port}' : host, value);
}

/// То же из текста (вставили, отсканировали): лишние пробелы по краям убираются,
/// а пробелы, управляющие символы, юникод и слишком длинные строки — сразу мимо.
BurrowLink? parseBurrowLinkText(String raw) {
  final u = _uriOf(raw);
  return u == null ? null : parseBurrowLink(u);
}

/// Ссылка Burrow из текста как адрес (чтобы открыть); null — это не она.
Uri? burrowUriOf(String raw) {
  final u = _uriOf(raw);
  return u != null && parseBurrowLink(u) != null ? u : null;
}

Uri? _uriOf(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s.length > maxLinkLength) return null;
  for (final c in s.codeUnits) {
    if (c <= 0x20 || c >= 0x7F) return null; // пробелы, управляющие, юникод (в т. ч. bidi)
  }
  if (s.contains(r'\')) return null; // https://a.com\@evil.com — браузеры читают по-разному
  return Uri.tryParse(s);
}

/// Хост ссылки совпадает с доменом сервера (порт, если он есть у обоих, тоже).
bool sameServer(String linkDomain, String serverDomain) {
  final a = linkDomain.toLowerCase(), b = serverDomain.toLowerCase();
  if (a == b) return true;
  // У домена сервера порта нет, а в ссылке он есть (или наоборот) — сравниваем хосты.
  if (a.contains(':') != b.contains(':')) return a.split(':').first == b.split(':').first;
  return false;
}

/// Хост API (с портом, если он есть): сайт сервера бывает на поддомене домена адресов.
/// null — адрес не разобрать.
String? apiHostOf(String apiBase) {
  final u = Uri.tryParse(apiBase);
  if (u == null || u.host.isEmpty) return null;
  return u.hasPort ? '${u.host}:${u.port}' : u.host;
}

/// Ссылка ведёт на один из серверов, где есть аккаунт, и это профиль, чат или приглашение.
/// [domains] — домены аккаунтов на устройстве (у локального сервера бывает порт: 127.0.0.1:8080).
bool isBurrowLink(Uri u, Iterable<String> domains) {
  final l = parseBurrowLink(u);
  return l != null && domains.any((d) => sameServer(l.domain, d));
}

/// Ссылка, которой делятся: https://{домен}/u/{имя} (у локального сервера — его адрес, как есть).
/// [origin] — корень сайта сервера: https://example.com или http://127.0.0.1:8080.
String webLink(String origin, BurrowLinkKind kind, String value) =>
    '${origin.replaceFirst(RegExp(r'/+$'), '')}/${_segment[kind]}/${Uri.encodeComponent(value)}';

/// Обработчик ссылок; его ставит приложение, когда готовы аккаунты и навигация.
Future<bool> Function(Uri uri)? burrowLinkHandler;

/// Открыть ссылку Burrow внутри приложения. true — открыли, браузер не нужен.
Future<bool> openBurrowLink(Uri uri) async {
  final h = burrowLinkHandler;
  if (h == null || parseBurrowLink(uri) == null) return false;
  return h(uri);
}
