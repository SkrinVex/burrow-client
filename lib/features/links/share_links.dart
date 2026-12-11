import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/links/burrow_links.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo;
import '../../widgets/avatar.dart';
import '../settings/about.dart' show originOf;
import 'share_link_sheet.dart';

/// Ссылка на профиль: https://{сервер}/u/{имя}. Человек своего сервера — по адресу сайта
/// сервера аккаунта (так же работает локальный сервер с портом), с другого — по домену из адреса.
String profileUrl(User u, AccountInfo acc) {
  final at = u.address.indexOf(':');
  final domain = at < 0 ? acc.domain : u.address.substring(at + 1);
  final origin = sameServer(domain, acc.domain) ? originOf(acc.apiBase) : 'https://$domain';
  return webLink(origin, BurrowLinkKind.user, u.username);
}

/// Ссылка на публичную группу или канал: https://{сервер}/c/{имя}.
/// [origin] — сайт сервера (ApiClient.origin или originOf(apiBase)).
String publicChatUrl(String origin, String publicName) => webLink(origin, BurrowLinkKind.chat, publicName);

/// Пригласительная ссылка: https://{сервер}/join/{код}.
String inviteUrl(String origin, String code) => webLink(origin, BurrowLinkKind.join, code);

/// «Поделиться» профилем: ссылка, копирование, системное меню и QR-код.
Future<void> shareProfile(BuildContext context, User u, AccountInfo acc) => showShareLinkSheet(
  context,
  url: profileUrl(u, acc),
  title: u.title,
  // Полный адрес: ссылкой делятся с людьми с других серверов.
  subtitle: u.address.startsWith('@') ? u.address : '@${u.address}',
  avatar: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, account: acc.id, size: 72),
);

/// «Поделиться» публичной группой или каналом.
Future<void> sharePublicChat(
  BuildContext context, {
  required String origin,
  required String publicName,
  required String title,
  Widget? avatar,
}) => showShareLinkSheet(
  context,
  url: publicChatUrl(origin, publicName),
  title: title,
  subtitle: '@$publicName',
  avatar: avatar,
);

/// «Поделиться» пригласительной ссылкой ([title] — название чата, [subtitle] — подпись ссылки).
Future<void> shareInvite(
  BuildContext context, {
  required String origin,
  required String code,
  required String title,
  String? subtitle,
  Widget? avatar,
}) => showShareLinkSheet(
  context,
  url: inviteUrl(origin, code),
  title: title,
  subtitle: subtitle ?? 'Приглашение в чат',
  avatar: avatar,
);
