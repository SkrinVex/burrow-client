/// Публичное имя группы или канала (ссылка /c/{имя}) — те же правила, что на сервере:
/// 5–32 знака, латиница в нижнем регистре, цифры и «_», не с цифры.
library;

/// Имя, как его сохранит сервер: без пробелов по краям и «@», в нижнем регистре.
String normalizePublicName(String v) {
  var s = v.trim();
  if (s.startsWith('@')) s = s.substring(1);
  return s.toLowerCase();
}

/// Что не так с именем; null — подходит.
String? publicNameError(String v) {
  final s = normalizePublicName(v);
  if (s.isEmpty) return 'Придумайте имя для ссылки';
  if (!RegExp(r'^[a-z0-9_]+$').hasMatch(s)) return 'Только латинские буквы, цифры и «_»';
  if (RegExp(r'^[0-9]').hasMatch(s)) return 'Имя не может начинаться с цифры';
  if (s.length < 5) return 'Не короче 5 символов';
  if (s.length > 32) return 'Не длиннее 32 символов';
  return null;
}

/// Адрес сайта сервера для ссылок: https://{домен}, у локального сервера без TLS — http.
String webOrigin(String domain, String apiBase) =>
    '${Uri.tryParse(apiBase)?.scheme == 'http' ? 'http' : 'https'}://$domain';

/// Ссылка на публичный чат: https://{домен}/c/{имя}.
String publicChatUrl(String domain, String apiBase, String name) => '${webOrigin(domain, apiBase)}/c/$name';
