import '../api/models.dart';

/// Ссылка, найденная в обычном тексте: [start]..[end] — в UTF-16, как индексы String.
class FoundLink {
  const FoundLink(this.start, this.end, this.url);

  final int start;
  final int end;

  /// Ровно как написано в тексте (так же её ищет сервер для превью).
  final String url;
}

// До пробела, кавычек и угловых скобок; хвостовая пунктуация отрезается ниже.
final _urlRe = RegExp(r'''https?://[^\s<>"'`«»​-‏  ]+''', caseSensitive: false);
const _trailing = '.,;:!?…)]}\'"»';

/// Ссылки http(s) в тексте. Хвостовая точка или скобка («см. https://a.b/x).»)
/// к ссылке не относится — кроме закрывающей скобки, у которой есть пара внутри (Википедия).
List<FoundLink> findLinks(String text) {
  final out = <FoundLink>[];
  for (final m in _urlRe.allMatches(text)) {
    var end = m.end;
    while (end > m.start) {
      final ch = text[end - 1];
      if (!_trailing.contains(ch)) break;
      if (ch == ')') {
        final body = text.substring(m.start, end);
        if ('('.allMatches(body).length >= ')'.allMatches(body).length) break;
      }
      end--;
    }
    final url = text.substring(m.start, end);
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) continue;
    out.add(FoundLink(m.start, end, url));
  }
  return out;
}

/// Первая ссылка в тексте — для неё строится превью.
String? firstLink(String text) {
  final l = findLinks(text);
  return l.isEmpty ? null : l.first.url;
}

/// Ссылка, найденная в сообщении: адрес для открытия, домен и как она выглядела в тексте.
class MessageLink {
  const MessageLink({required this.url, required this.domain, required this.shown});

  final String url;
  final String domain;
  final String shown;

  @override
  bool operator ==(Object other) => other is MessageLink && other.url == url && other.shown == shown;

  @override
  int get hashCode => Object.hash(url, shown);

  @override
  String toString() => 'MessageLink($url)';
}

final _webRe = RegExp(r'''(?:https?://|(?<![\w.@/])www\.)[^\s<>"'«»]+''', caseSensitive: false);

// Знаки, которыми обычно заканчивается фраза, а не адрес.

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
List<MessageLink> extractLinks(Content c) {
  final out = <MessageLink>[];
  final seen = <String>{};
  void add(String url, String shown) {
    final domain = linkDomain(url);
    if (domain == null) return;
    final full = url.contains('://') ? url : 'https://$url';
    if (seen.add(full.toLowerCase())) out.add(MessageLink(url: full, domain: domain, shown: shown));
  }

  final text = c.text;
  final entities = [...c.entities.where((e) => e.type == 'link')]..sort((a, b) => a.offset.compareTo(b.offset));
  for (final e in entities) {
    final start = e.offset.clamp(0, text.length);
    final end = (e.offset + e.length).clamp(start, text.length);
    final shown = text.substring(start, end);
    add(e.url ?? trimUrl(shown), shown);
  }
  for (final m in _webRe.allMatches(text)) {
    final s = trimUrl(m.group(0)!);
    if (s.length > 4) add(s, s);
  }
  return out;
}
