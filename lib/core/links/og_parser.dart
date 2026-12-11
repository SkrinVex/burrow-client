import 'dart:convert';
import 'dart:io';

/// Что удалось вытащить из страницы: Open Graph, twitter: и обычные title/description.
class PageMeta {
  const PageMeta({this.title = '', this.description = '', this.siteName = '', this.image});

  final String title;
  final String description;
  final String siteName;

  /// Абсолютный адрес картинки.
  final Uri? image;

  bool get isEmpty => title.isEmpty && description.isEmpty && image == null;
}

// Ограничения сервера на поля превью.
const maxTitle = 256, maxDescription = 1024, maxSiteName = 128;

final _metaRe = RegExp(r'''<meta\b((?:[^>"']|"[^"]*"|'[^']*')*)>''', caseSensitive: false);
final _titleRe = RegExp(r'<title\b[^>]*>([\s\S]*?)</title\s*>', caseSensitive: false);
final _baseRe = RegExp(r'<base\b([^>]*)>', caseSensitive: false);
final _attrRe = RegExp(r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''');
final _commentRe = RegExp(r'<!--[\s\S]*?-->');
final _scriptRe = RegExp(r'<(script|style)\b[\s\S]*?</\1\s*>', caseSensitive: false);

Map<String, String> _attrs(String s) => {
  for (final m in _attrRe.allMatches(s)) m.group(1)!.toLowerCase(): m.group(2) ?? m.group(3) ?? m.group(4) ?? '',
};

/// Разбирает HTML страницы. [base] — адрес, с которого она пришла (после редиректов):
/// от него считаются относительные ссылки на картинку.
PageMeta parsePageMeta(String html, Uri base) {
  final clean = html.replaceAll(_commentRe, '').replaceAll(_scriptRe, '');
  final meta = <String, String>{};
  for (final m in _metaRe.allMatches(clean)) {
    final a = _attrs(m.group(1)!);
    final key = (a['property'] ?? a['name'] ?? a['itemprop'])?.trim().toLowerCase();
    final value = a['content'];
    if (key == null || key.isEmpty || value == null) continue;
    meta.putIfAbsent(key, () => value); // первое значение главное (og:image бывает несколько)
  }
  String pick(List<String> keys, int max) {
    for (final k in keys) {
      final v = tidy(decodeEntities(meta[k] ?? ''), max);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  var title = pick(['og:title', 'twitter:title'], maxTitle);
  if (title.isEmpty) {
    final t = _titleRe.firstMatch(clean)?.group(1);
    if (t != null) title = tidy(decodeEntities(t), maxTitle);
  }
  final description = pick(['og:description', 'twitter:description', 'description'], maxDescription);
  final siteName = pick(['og:site_name', 'application-name'], maxSiteName);

  var baseUri = base;
  final b = _baseRe.firstMatch(clean);
  if (b != null) {
    final href = _attrs(b.group(1)!)['href'];
    final u = href == null ? null : Uri.tryParse(decodeEntities(href.trim()));
    if (u != null) baseUri = base.resolveUri(u);
  }
  Uri? image;
  for (final k in ['og:image:secure_url', 'og:image', 'og:image:url', 'twitter:image', 'twitter:image:src']) {
    final raw = decodeEntities(meta[k] ?? '').trim();
    if (raw.isEmpty) continue;
    final u = Uri.tryParse(raw);
    if (u == null) continue;
    final abs = baseUri.resolveUri(u);
    if (abs.scheme == 'http' || abs.scheme == 'https') {
      image = abs;
      break;
    }
  }
  return PageMeta(title: title, description: description, siteName: siteName, image: image);
}

/// Пробелы и переносы схлопнуты, длина обрезана по границе символа.
String tidy(String s, int max) {
  var t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.length <= max) return t;
  var cut = max - 1;
  final u = t.codeUnitAt(cut - 1);
  if (u >= 0xD800 && u <= 0xDBFF) cut--; // не резать эмодзи пополам
  return '${t.substring(0, cut).trimRight()}…';
}

const _named = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ', //
  'mdash': '—', 'ndash': '–', 'laquo': '«', 'raquo': '»', 'hellip': '…', 'copy': '©',
  'reg': '®', 'trade': '™', 'lsquo': '‘', 'rsquo': '’', 'ldquo': '“', 'rdquo': '”',
  'bdquo': '„', 'sbquo': '‚', 'bull': '•', 'middot': '·', 'euro': '€', 'deg': '°',
  'times': '×', 'divide': '÷', 'shy': '', 'minus': '−', 'prime': '′', 'thinsp': ' ',
  'ensp': ' ', 'emsp': ' ', 'zwnj': '', 'zwj': '', 'lrm': '', 'rlm': '',
  'iexcl': '¡', 'iquest': '¿', 'pound': '£', 'yen': '¥', 'cent': '¢', 'sect': '§',
  'para': '¶', 'plusmn': '±', 'frac12': '½', 'frac14': '¼', 'frac34': '¾', 'numero': '№',
  'larr': '←', 'rarr': '→', 'uarr': '↑', 'darr': '↓', 'hearts': '♥', 'star': '☆',
};

final _entityRe = RegExp(r'&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z][a-zA-Z0-9]{1,31});?');

/// &amp; &#39; &#x1F600; &laquo; → символы. Незнакомое оставляем как есть.
String decodeEntities(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(_entityRe, (m) {
    final e = m.group(1)!;
    if (e.startsWith('#')) {
      final hex = e.length > 1 && (e[1] == 'x' || e[1] == 'X');
      final code = int.tryParse(hex ? e.substring(2) : e.substring(1), radix: hex ? 16 : 10);
      if (code == null || code == 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return '�';
      return String.fromCharCode(code);
    }
    return _named[e] ?? _named[e.toLowerCase()] ?? m.group(0)!;
  });
}

final _metaCharsetRe = RegExp(r'''<meta[^>]+charset\s*=\s*["']?\s*([-\w:.]+)''', caseSensitive: false);

/// Байты страницы → текст. Кодировка: из заголовка Content-Type, иначе из
/// &lt;meta charset&gt; в начале страницы, иначе UTF-8.
String decodeHtml(List<int> bytes, {String? contentType}) {
  String? charset;
  if (contentType != null) {
    try {
      charset = ContentType.parse(contentType).charset;
    } catch (_) {}
  }
  if (charset == null) {
    final head = latin1.decode(bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes);
    charset = _metaCharsetRe.firstMatch(head)?.group(1);
  }
  return decodeCharset(bytes, charset);
}

String decodeCharset(List<int> bytes, String? charset) {
  switch ((charset ?? 'utf-8').trim().toLowerCase()) {
    case 'windows-1251' || 'cp1251' || 'x-cp1251' || 'win-1251':
      return _table(bytes, _cp1251);
    case 'koi8-r' || 'koi8r' || 'koi8-u':
      return _table(bytes, _koi8r);
    case 'windows-1252' || 'cp1252':
      return _table(bytes, _cp1252);
    case 'iso-8859-1' || 'latin1' || 'latin-1' || 'us-ascii' || 'ascii':
      // Браузеры читают «latin1» как windows-1252 — там кавычки-ёлочки и тире.
      return _table(bytes, _cp1252);
    default:
      var s = utf8.decode(bytes, allowMalformed: true);
      if (s.startsWith('﻿')) s = s.substring(1);
      return s;
  }
}

String _table(List<int> bytes, List<int> high) {
  final b = StringBuffer();
  for (final x in bytes) {
    b.writeCharCode(x < 0x80 ? x : high[x - 0x80]);
  }
  return b.toString();
}

// 0x80–0xFF; 0xFFFD — в кодировке такого байта нет.
final List<int> _cp1251 = [
  0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021, 0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, //
  0x040B, 0x040F, 0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0xFFFD, 0x2122, 0x0459, 0x203A,
  0x045A, 0x045C, 0x045B, 0x045F, 0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7, 0x0401, 0x00A9,
  0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407, 0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
  0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457,
  for (var c = 0x0410; c <= 0x044F; c++) c,
];

final List<int> _cp1252 = [
  0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD, //
  0x017D, 0xFFFD, 0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A,
  0x0153, 0xFFFD, 0x017E, 0x0178,
  for (var c = 0xA0; c <= 0xFF; c++) c,
];

// KOI8-R: псевдографика 0x80–0xBF не нужна для заголовков — кроме ё/Ё и пробела.
final List<int> _koi8r = [
  for (var c = 0x80; c < 0xC0; c++)
    switch (c) {
      0x9A => 0x00A0,
      0xA3 => 0x0451,
      0xB3 => 0x0401,
      _ => 0xFFFD,
    },
  ...'юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ'.codeUnits,
];

/// id ролика YouTube: youtube.com/watch?v=…, youtu.be/…, /shorts/…, /embed/…, /live/….
String? youtubeId(Uri u) {
  final host = u.host.toLowerCase();
  final valid = RegExp(r'^[A-Za-z0-9_-]{11}$');
  String? id;
  if (host == 'youtu.be') {
    id = u.pathSegments.isEmpty ? null : u.pathSegments.first;
  } else if (host == 'youtube.com' || host.endsWith('.youtube.com') || host == 'youtube-nocookie.com') {
    final seg = u.pathSegments;
    if (seg.isNotEmpty && seg.first == 'watch') {
      id = u.queryParameters['v'];
    } else if (seg.length >= 2 && const {'shorts', 'embed', 'live', 'v'}.contains(seg.first)) {
      id = seg[1];
    }
  }
  return id != null && valid.hasMatch(id) ? id : null;
}

/// Адрес из локальной сети или самого устройства: превью для таких не строим —
/// ссылка в сообщении не должна заставить телефон стучаться в роутер или localhost.
bool isPrivateHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local')) return true;
  if (h.endsWith('.internal') || h.endsWith('.lan') || h.endsWith('.home.arpa')) return true;
  final ip = InternetAddress.tryParse(h);
  if (ip != null) return isPrivateAddress(ip);
  // Имя без точки (http://router/) — это внутренняя сеть, в интернете таких нет.
  if (!h.contains('.')) return true;
  // Десятичные и восьмеричные записи IP (http://2130706433/, http://0x7f.1/) — тоже не пускаем.
  if (RegExp(r'^[0-9.x]+$').hasMatch(h) || RegExp(r'^0x[0-9a-f]+$').hasMatch(h)) return true;
  return false;
}

bool isPrivateAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4) return _private4(b);
  if (b.length != 16) return true;
  // ::ffff:a.b.c.d и ::a.b.c.d — внутри IPv4.
  final mapped =
      b.sublist(0, 10).every((x) => x == 0) && ((b[10] == 0xff && b[11] == 0xff) || (b[10] == 0 && b[11] == 0));
  if (mapped) return _private4(b.sublist(12));
  if (b[0] == 0xfc || b[0] == 0xfd) return true; // fc00::/7
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) return true; // fec0::/10 (устаревшие site-local)
  if (b[0] == 0xff) return true; // multicast
  return false;
}

bool _private4(List<int> b) =>
    b[0] == 0 ||
    b[0] == 10 ||
    b[0] == 127 ||
    (b[0] == 169 && b[1] == 254) ||
    (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
    (b[0] == 192 && b[1] == 168) ||
    (b[0] == 100 && b[1] >= 64 && b[1] <= 127) || // CGNAT
    (b[0] == 192 && b[1] == 0 && b[2] == 0) ||
    (b[0] == 198 && (b[1] == 18 || b[1] == 19)) ||
    b[0] >= 224;
