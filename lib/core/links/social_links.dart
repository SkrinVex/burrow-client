/// Соцсети в профиле: какие бывают, как проверить ввод и куда ведёт кнопка.
/// Проверка та же, что на сервере: имя или https-ссылка на сам сервис (а не на чужой сайт),
/// у «Сайта» — только https-ссылка; не-ASCII, bidi и управляющие символы — нельзя.
library;

import '../api/models.dart' show ProfileLink;

/// Виды ссылок в порядке, в каком их предлагает выбор (как на сервере).
const socialKinds = ['telegram', 'discord', 'youtube', 'github', 'vk', 'instagram', 'x', 'tiktok', 'twitch', 'site'];

/// Сколько ссылок можно указать.
const maxSocialLinks = 6;

/// Длина имени и ссылки — как на сервере.
const maxSocialName = 64;
const maxSocialUrl = 256;

const socialTitles = {
  'telegram': 'Telegram',
  'discord': 'Discord',
  'youtube': 'YouTube',
  'github': 'GitHub',
  'vk': 'ВКонтакте',
  'instagram': 'Instagram',
  'x': 'X (Twitter)',
  'tiktok': 'TikTok',
  'twitch': 'Twitch',
  'site': 'Сайт',
};

/// Хосты самих сервисов: https-ссылка в строке «Telegram» ведёт только на Telegram.
/// Можно и с «www.» или «m.» в начале (как на сервере).
const socialHosts = {
  'telegram': ['t.me', 'telegram.me'],
  'discord': ['discord.gg', 'discord.com'],
  'youtube': ['youtube.com', 'youtu.be'],
  'github': ['github.com'],
  'vk': ['vk.com', 'vk.ru'],
  'instagram': ['instagram.com'],
  'x': ['x.com', 'twitter.com'],
  'tiktok': ['tiktok.com'],
  'twitch': ['twitch.tv'],
};

// Как на сервере: имя — латиница, цифры, _ . -
final _name = RegExp(r'^[A-Za-z0-9_.\-]{1,64}$');
final _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// Подсказка под полем ввода.
String socialHint(String kind) => switch (kind) {
  'site' => 'https://example.com',
  'discord' => 'Имя или приглашение https://discord.gg/…',
  'youtube' => 'Имя канала или ссылка youtube.com/…',
  'telegram' => 'Имя или ссылка t.me/…',
  _ => 'Имя или ссылка ${socialHosts[kind]?.first ?? ''}/…',
};

/// Только печатные ASCII-символы: ни юникода (подмена букв, bidi), ни управляющих.
bool _printableAscii(String v) => v.codeUnits.every((c) => c > 0x20 && c < 0x7F);

bool _validHost(String host) {
  if (host.isEmpty || host.length > 253) return false;
  final labels = host.split('.');
  // Домен верхнего уровня начинается с буквы и не короче 2 символов (как на сервере).
  return labels.length >= 2 &&
      labels.every(_label.hasMatch) &&
      labels.last.length >= 2 &&
      RegExp(r'^[a-z]').hasMatch(labels.last);
}

/// Хост https-ссылки годится для [kind]: для соцсети — её домен (можно с www. и m.), для сайта — любой домен.
bool socialHostAllowed(String kind, String host) {
  final h = host.toLowerCase();
  if (!_validHost(h)) return false;
  if (kind == 'site') return true;
  final hosts = socialHosts[kind];
  if (hosts == null) return false;
  var stripped = h;
  if (stripped.startsWith('www.')) stripped = stripped.substring(4);
  if (stripped.startsWith('m.')) stripped = stripped.substring(2);
  return hosts.contains(stripped);
}

/// В пути или запросе ссылки спрятана другая ссылка или переход (vk.com/away.php?to=…,
/// …/redirect?url=…): так «ссылка на сервис» уводит на чужой сайт. Сервер такие отвергает.
bool hasNestedLink(String url) {
  var rest = url.length > 8 ? url.substring(8) : '';
  final hash = rest.indexOf('#');
  if (hash >= 0) rest = rest.substring(0, hash);
  final slash = rest.indexOf('/');
  final q = rest.indexOf('?');
  final cut = [slash, q].where((i) => i >= 0).fold<int>(rest.length, (a, b) => a < b ? a : b);
  final tail = rest.substring(cut).toLowerCase();
  return const ['://', '%3a%2f%2f', 'away.php', '/redirect'].any(tail.contains);
}

/// Разобранная https-ссылка или null, если её нельзя показать в профиле.
Uri? _httpsUrl(String kind, String v) {
  if (v.length > maxSocialUrl || !_printableAscii(v) || RegExp(r'''[<>"'`\\{}|^]''').hasMatch(v)) return null;
  if (v.contains('/..') || v.endsWith('/.')) return null;
  final afterScheme = v.length > 8 ? v.substring(8) : '';
  final qIdx = afterScheme.indexOf('?');
  final hIdx = afterScheme.indexOf('#');
  final endIdx = [qIdx, hIdx].where((i) => i >= 0).fold<int>(afterScheme.length, (a, b) => a < b ? a : b);
  final authAndPath = afterScheme.substring(0, endIdx);
  final slashIdx = authAndPath.indexOf('/');
  final rawPath = slashIdx >= 0 ? authAndPath.substring(slashIdx) : '';
  if (rawPath.contains('/..') || rawPath.endsWith('/.')) return null;
  final u = Uri.tryParse(v);
  if (u == null || u.scheme != 'https' || u.userInfo.isNotEmpty || u.hasPort) return null;
  if (u.path.contains('/..') || u.path.endsWith('/.')) return null;
  if (hasNestedLink(v)) return null;
  return socialHostAllowed(kind, u.host) ? u : null;
}

/// Ошибка ввода или null, если сервер такое примет.
String? validateSocial(String kind, String raw) {
  final v = raw.trim();
  if (!socialKinds.contains(kind)) return 'Неизвестная соцсеть';
  if (v.isEmpty) return 'Заполните или удалите строку';
  if (!_printableAscii(v)) return 'Только латиница, цифры и знаки ссылки, без пробелов';
  final lower = v.toLowerCase();
  if (lower.startsWith('https://')) {
    if (v.length > maxSocialUrl) return 'Ссылка длиннее $maxSocialUrl символов';
    if (hasNestedLink(v)) return 'Ссылка-переход на другой адрес — укажите прямую ссылку';
    if (_httpsUrl(kind, v) == null) {
      if (kind == 'site') return 'Некорректная ссылка';
      return 'Нужна ссылка на ${socialTitles[kind]}: ${socialHosts[kind]!.first}/…';
    }
    return null;
  }
  if (lower.startsWith('http://')) return 'Только https-ссылки';
  if (kind == 'site') return 'Нужна ссылка, начинающаяся с https://';
  if (lower.contains('://') || lower.contains('/')) return 'Имя или ссылка, начинающаяся с https://';
  final name = v.startsWith('@') ? v.substring(1) : v;
  if (name.length > maxSocialName) return 'Имя длиннее $maxSocialName символов';
  if (!_name.hasMatch(name) || name == '.' || name.contains('..')) return 'Имя: латиница, цифры, _ . -';
  return null;
}

/// Ошибка во всём списке (число, повторы) или null.
String? validateSocialList(List<ProfileLink> links) {
  if (links.length > maxSocialLinks) return 'Не больше $maxSocialLinks ссылок';
  for (final l in links) {
    final e = validateSocial(l.kind, l.value);
    if (e != null) return e;
  }
  return null;
}

/// Значение в том виде, в каком его хранит сервер: имя без «@».
String normalizeSocial(String raw) {
  final v = raw.trim();
  return v.startsWith('@') ? v.substring(1) : v;
}

/// Ссылку можно показать в профиле (пришедшее с сервера проверяем так же, как ввод:
/// чужой или старый сервер мог прислать что угодно).
bool isShownSocial(ProfileLink l) => validateSocial(l.kind, l.value) == null;

/// Короткая подпись: @имя или адрес без https:// и хвостового «/».
String socialLabel(ProfileLink l) {
  final v = l.value.trim();
  if (!v.toLowerCase().startsWith('https://')) return '@${normalizeSocial(v)}';
  return v.substring(8).replaceFirst(RegExp(r'^www\.'), '').replaceFirst(RegExp(r'/+$'), '');
}

/// Куда ведёт кнопка. null — открыть нечего (имя в Discord: его копируют) или ссылка не прошла проверку.
Uri? socialUrl(String kind, String value) {
  final v = value.trim();
  if (validateSocial(kind, v) != null) return null;
  if (v.toLowerCase().startsWith('https://')) return _httpsUrl(kind, v);
  final name = normalizeSocial(v);
  final url = switch (kind) {
    'telegram' => 'https://t.me/$name',
    'youtube' => 'https://youtube.com/@$name',
    'github' => 'https://github.com/$name',
    'vk' => 'https://vk.com/$name',
    'instagram' => 'https://instagram.com/$name',
    'x' => 'https://x.com/$name',
    'tiktok' => 'https://tiktok.com/@$name',
    'twitch' => 'https://twitch.tv/$name',
    _ => null, // discord: у имени пользователя нет адреса; site — всегда ссылка
  };
  return url == null ? null : Uri.parse(url);
}
