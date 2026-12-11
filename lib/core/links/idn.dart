/// Домены в человеческом виде: xn--e1afmkfd.xn--p1ai → пример.рф, и проверка
/// на смесь алфавитов (аррlе.com с кириллическими «а» и «р» — классическая подделка).
library;

/// Домен из адреса так, как его прочтёт человек: punycode раскрыт, %XX декодированы.
String displayHost(String host) {
  var h = host;
  try {
    h = Uri.decodeComponent(h);
  } catch (_) {}
  return h.toLowerCase().split('.').map(_label).join('.');
}

String _label(String l) {
  if (!l.startsWith('xn--')) return l;
  return punycodeDecode(l.substring(4)) ?? l;
}

/// В одной части домена буквы из разных алфавитов (латиница вперемешку с кириллицей и т. п.).
bool hasMixedScripts(String host) {
  for (final label in displayHost(host).split('.')) {
    final scripts = <String>{};
    for (final r in label.runes) {
      final s = _script(r);
      if (s != null) scripts.add(s);
    }
    if (scripts.length > 1) return true;
  }
  return false;
}

String? _script(int r) {
  if ((r >= 0x61 && r <= 0x7A) || (r >= 0x41 && r <= 0x5A)) return 'latin';
  if (r < 0x80) return null; // цифры, дефис
  if ((r >= 0xC0 && r <= 0x24F && r != 0xD7 && r != 0xF7) || (r >= 0x1E00 && r <= 0x1EFF)) return 'latin';
  if (r >= 0x370 && r <= 0x3FF) return 'greek';
  if (r >= 0x400 && r <= 0x52F) return 'cyrillic';
  if (r >= 0x530 && r <= 0x58F) return 'armenian';
  if (r >= 0x590 && r <= 0x5FF) return 'hebrew';
  if (r >= 0x600 && r <= 0x6FF) return 'arabic';
  return 'other${r >> 8}';
}

const _base = 36, _tMin = 1, _tMax = 26, _skew = 38, _damp = 700;

/// Punycode (RFC 3492) без префикса xn--. null — строка битая.
String? punycodeDecode(String input) {
  var n = 128, i = 0, bias = 72;
  final b = input.lastIndexOf('-');
  final out = <int>[];
  if (b > 0) {
    for (final c in input.substring(0, b).codeUnits) {
      if (c >= 0x80) return null;
      out.add(c);
    }
  }
  var pos = b > 0 ? b + 1 : 0;
  while (pos < input.length) {
    final oldi = i;
    var w = 1;
    for (var k = _base; ; k += _base) {
      if (pos >= input.length) return null;
      final d = _digit(input.codeUnitAt(pos++));
      if (d < 0) return null;
      i += d * w;
      final t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
      if (d < t) break;
      w *= _base - t;
      if (w > 0x7FFFFFFF) return null;
    }
    bias = _adapt(i - oldi, out.length + 1, oldi == 0);
    n += i ~/ (out.length + 1);
    i %= out.length + 1;
    if (n > 0x10FFFF) return null;
    out.insert(i, n);
    i++;
  }
  return String.fromCharCodes(out);
}

int _digit(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30 + 26;
  if (c >= 0x41 && c <= 0x5A) return c - 0x41;
  if (c >= 0x61 && c <= 0x7A) return c - 0x61;
  return -1;
}

int _adapt(int delta, int points, bool first) {
  delta = first ? delta ~/ _damp : delta ~/ 2;
  delta += delta ~/ points;
  var k = 0;
  while (delta > ((_base - _tMin) * _tMax) ~/ 2) {
    delta ~/= _base - _tMin;
    k += _base;
  }
  return k + (_base - _tMin + 1) * delta ~/ (delta + _skew);
}
