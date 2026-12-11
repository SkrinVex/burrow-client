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

/// Первая ссылка в тексте, годная для превью: стоит в тексте целиком ([containsWholeLink]).
String? firstLink(String text) {
  for (final l in findLinks(text)) {
    if (containsWholeLink(text, l.url)) return l.url;
  }
  return null;
}

// Как на сервере: перед ссылкой — начало, пробел или открывающая скобка/кавычка;
// после — конец, пробел или закрывающая, возможно через хвостовую пунктуацию.
const _before = '([{<"\'«„“';
const _after = ')]}>"\'»“”';
const _punct = '.,!?;:…';

/// Пробел в смысле Go unicode.IsSpace (так проверяет сервер).
bool _space(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000;

/// [url] встречается в [text] отдельной ссылкой, а не куском слова («смhttps://a.b» или
/// «https://a.bтекст»). Сервер принимает превью только для такой ссылки, иначе — 400 invalid_preview.
bool containsWholeLink(String text, String url) {
  if (url.isEmpty) return false;
  for (var i = text.indexOf(url); i >= 0; i = text.indexOf(url, i + 1)) {
    final okBefore = i == 0 || _space(text.codeUnitAt(i - 1)) || _before.contains(text[i - 1]);
    if (!okBefore) continue;
    var j = i + url.length;
    while (j < text.length && _punct.contains(text[j])) {
      j++;
    }
    if (j == text.length || _space(text.codeUnitAt(j)) || _after.contains(text[j])) return true;
  }
  return false;
}
