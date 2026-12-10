// Упоминания: @имя — свой сервер, @имя:домен — другой сервер.
// Разметку сообщений делает сервер; здесь — то, что нужно клиенту:
// найти «@…» под курсором для подсказок и показать адрес короче, если он с нашего сервера.

final _label = r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?';
final _mentionRe = RegExp('@([A-Za-z0-9_]{3,32})(?::($_label(?:\\.$_label)+))?');
final _wordChar = RegExp(r'[A-Za-z0-9_]');

class MentionRef {
  const MentionRef(this.offset, this.length, this.username, [this.domain]);

  final int offset; // в кодовых единицах UTF-16 — как индексы String в Dart
  final int length;
  final String username;
  final String? domain;

  @override
  bool operator ==(Object other) =>
      other is MentionRef &&
      other.offset == offset &&
      other.length == length &&
      other.username == username &&
      other.domain == domain;

  @override
  int get hashCode => Object.hash(offset, length, username, domain);

  @override
  String toString() => 'MentionRef($offset, $length, $username, $domain)';
}

/// Те же правила, что у сервера (internal/mention): почта и слишком длинные имена — не упоминания.
List<MentionRef> parseMentions(String text) {
  final out = <MentionRef>[];
  for (final m in _mentionRe.allMatches(text)) {
    if (m.start > 0) {
      final prev = text[m.start - 1];
      if (_wordChar.hasMatch(prev) || prev == '@' || prev == '.' || prev == '/') continue;
    }
    if (m.end < text.length) {
      final next = text[m.end];
      if (_wordChar.hasMatch(next) || next == '@') continue;
      // «@alice:bob» — после двоеточия не домен: неоднозначно.
      if (next == ':' && m.end + 1 < text.length && _wordChar.hasMatch(text[m.end + 1])) continue;
    }
    out.add(MentionRef(m.start, m.end - m.start, m.group(1)!, m.group(2)?.toLowerCase()));
  }
  return out;
}

/// Как показывать адрес: на своём сервере — коротко (@alice), с чужого — полностью.
String displayAddress(String address, String myDomain) {
  final parts = (address.startsWith('@') ? address.substring(1) : address).split(':');
  if (parts.length == 2 && parts[1].toLowerCase() == myDomain.toLowerCase()) {
    return '@${parts[0]}';
  }
  return address.startsWith('@') ? address : '@$address';
}

/// Незаконченное упоминание прямо перед курсором — для подсказок при вводе «@».
class MentionQuery {
  const MentionQuery(this.start, this.query);
  final int start; // индекс символа «@»
  final String query; // то, что после «@» (может быть пустым)
}

MentionQuery? mentionAtCursor(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  var i = cursor;
  while (i > 0 && _wordChar.hasMatch(text[i - 1])) {
    i--;
  }
  if (i == 0 || text[i - 1] != '@') return null;
  final at = i - 1;
  if (at > 0) {
    final prev = text[at - 1];
    if (_wordChar.hasMatch(prev) || prev == '@' || prev == '.' || prev == '/') return null;
  }
  final q = text.substring(i, cursor);
  if (q.length > 32) return null;
  return MentionQuery(at, q);
}

/// Домен, который набирают после «@имя:» — для подсказки серверов.
class ServerQuery {
  const ServerQuery(this.start, this.username, this.query);
  final int start; // индекс первого символа домена (сразу после «:»)
  final String username;
  final String query; // набранная часть домена (может быть пустой)
}

final _domainChar = RegExp(r'[A-Za-z0-9.-]');

ServerQuery? serverAtCursor(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  var i = cursor;
  while (i > 0 && _domainChar.hasMatch(text[i - 1])) {
    i--;
  }
  if (i == 0 || text[i - 1] != ':') return null;
  final colon = i - 1;
  final m = mentionAtCursor(text, colon);
  if (m == null || m.query.length < 3) return null;
  if (cursor < text.length && _domainChar.hasMatch(text[cursor])) return null;
  return ServerQuery(i, m.query, text.substring(i, cursor).toLowerCase());
}
