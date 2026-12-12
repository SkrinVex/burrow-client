import 'package:burrow/core/auth/session_store.dart';
import 'package:burrow/core/links/burrow_links.dart';
import 'package:burrow/core/sync/sync_engine.dart' show AccountInfo;
import 'package:burrow/features/chat/burrow_link_card.dart';
import 'package:flutter_test/flutter_test.dart';

AccountInfo _acc(String id, String domain, String api) =>
    AccountInfo(id: id, userId: 'u-$id', username: id, domain: domain, apiBase: api, token: 't', deviceId: 'd');

void main() {
  final home = _acc('a', 'home.org', 'https://home.org/api/v1');
  final work = _acc('b', 'work.net', 'https://chat.work.net/api/v1');
  final local = _acc('c', 'localhost', 'http://127.0.0.1:8080/api/v1');
  final sessions = Sessions([home, work, local], 'a');

  test('ссылка своего сервера находится и открывается нужным аккаунтом', () {
    final f = findBurrowLink('Заходите: https://home.org/c/News_Room.', sessions, 'a')!;
    expect(f.link, const BurrowLink(BurrowLinkKind.chat, 'home.org', 'news_room'));
    expect(f.account.id, 'a');

    // Сайт сервера на поддомене — тоже свой.
    final w = findBurrowLink('https://chat.work.net/join/AbCdEf1234567890', sessions, 'a')!;
    expect(w.link.kind, BurrowLinkKind.join);
    expect(w.account.id, 'b');

    // Локальный сервер с портом.
    expect(findBurrowLink('http://127.0.0.1:8080/u/alice', sessions, 'a')!.account.id, 'c');
  });

  test('чужие сайты и обычные ссылки — без карточки', () {
    expect(findBurrowLink('https://evil.com/c/news_room', sessions, 'a'), isNull);
    expect(findBurrowLink('https://home.org/about', sessions, 'a'), isNull);
    expect(findBurrowLink('https://home.org.evil.com/u/alice', sessions, 'a'), isNull);
    expect(findBurrowLink('без ссылок', sessions, 'a'), isNull);
    expect(findBurrowLink('https://home.org/c/news_room', null, null), isNull);
  });

  test('первая подходящая ссылка, а не первая вообще', () {
    final f = findBurrowLink('см. https://example.com и https://home.org/u/bob', sessions, 'a')!;
    expect(f.link.value, 'bob');
  });
}
