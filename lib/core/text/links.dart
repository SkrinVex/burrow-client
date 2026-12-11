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
