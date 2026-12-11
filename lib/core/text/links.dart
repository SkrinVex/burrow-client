import '../api/models.dart';

/// Ссылка, найденная в сообщении: адрес для открытия, домен и как она выглядела в тексте.
class FoundLink {
  const FoundLink({required this.url, required this.domain, required this.shown});

  final String url;
  final String domain;
  final String shown;

  @override
  bool operator ==(Object other) => other is FoundLink && other.url == url && other.shown == shown;

  @override
  int get hashCode => Object.hash(url, shown);

  @override
  String toString() => 'FoundLink($url)';
}

final _urlRe = RegExp(r'''(?:https?://|(?<![\w.@/])www\.)[^\s<>"'«»]+''', caseSensitive: false);

// Знаки, которыми обычно заканчивается фраза, а не адрес.
const _trailing = '.,;:!?…)]}\'"»';

/// Домен без www. для подписи; null — адрес не похож на веб-ссылку.
String? linkDomain(String url) {
  // mailto:, javascript: и прочие схемы без «//» — не веб-ссылки (порт после домена — можно).
  if (!url.contains('://') && RegExp(r'^[a-z][a-z0-9+.-]*:(?!\d)', caseSensitive: false).hasMatch(url)) return null;
  final full = url.contains('://') ? url : 'https://$url';
  final uri = Uri.tryParse(full);
  if (uri == null || !const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase();
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// Отрезать хвостовую пунктуацию; закрывающую скобку оставить, если открывающая есть в адресе
/// (https://ru.wikipedia.org/wiki/Нора_(значения)).
String trimUrl(String raw) {
  var s = raw;
  while (s.isNotEmpty && _trailing.contains(s[s.length - 1])) {
    if (s.endsWith(')') && '('.allMatches(s).length >= ')'.allMatches(s).length) break;
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Все веб-ссылки сообщения: из разметки (ссылка под текстом) и из самого текста.
/// Без повторов, в порядке появления.
List<FoundLink> extractLinks(Content c) {
  final out = <FoundLink>[];
  final seen = <String>{};
  void add(String url, String shown) {
    final domain = linkDomain(url);
    if (domain == null) return;
    final full = url.contains('://') ? url : 'https://$url';
    if (seen.add(full.toLowerCase())) out.add(FoundLink(url: full, domain: domain, shown: shown));
  }

  final text = c.text;
  final entities = [...c.entities.where((e) => e.type == 'link')]..sort((a, b) => a.offset.compareTo(b.offset));
  for (final e in entities) {
    final start = e.offset.clamp(0, text.length);
    final end = (e.offset + e.length).clamp(start, text.length);
    final shown = text.substring(start, end);
    add(e.url ?? trimUrl(shown), shown);
  }
  for (final m in _urlRe.allMatches(text)) {
    final s = trimUrl(m.group(0)!);
    if (s.length > 4) add(s, s);
  }
  return out;
}
