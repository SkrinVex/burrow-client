import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/auth/session_store.dart';
import 'package:burrow/core/links/burrow_links.dart';
import 'package:burrow/core/links/social_links.dart';
import 'package:burrow/core/text/links.dart';
import 'package:burrow/core/sync/sync_engine.dart' show AccountInfo;
import 'package:burrow/features/links/join_chat_sheet.dart' show joinErrorText;
import 'package:burrow/features/links/link_opener.dart';
import 'package:burrow/features/links/qr_scanner_screen.dart' show scannedBurrowLink;
import 'package:burrow/features/links/share_links.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _code = 'AbC123dEf456gHi789jK0_'; // 22 символа base64url, как выдаёт сервер

BurrowLink? _p(String s) => parseBurrowLink(Uri.parse(s));

AccountInfo _acc(String id, String domain, String api) =>
    AccountInfo(id: id, userId: 'u-$id', username: id, domain: domain, apiBase: api, token: 't', deviceId: 'd');

/// Сервер для ApiClient: /.well-known/burrow — заданные features, сообщения — эхо тела.
class _Server implements HttpClientAdapter {
  _Server(this.features, {this.failWellKnown = false});

  final List<String> features;
  bool failWellKnown;
  int wellKnownHits = 0;
  Map<String, dynamic>? lastBody;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? _) async {
    if (o.uri.path == '/.well-known/burrow') {
      wellKnownHits++;
      if (failWellKnown) throw DioException.connectionError(requestOptions: o, reason: 'нет сети');
      return _json({'server': 'nora.su', 'api': 'https://nora.su/api/v1', 'features': features});
    }
    lastBody = o.data as Map<String, dynamic>;
    if (o.uri.path.endsWith('/me')) {
      return _json({'id': 'u', 'username': 'bob', 'address': '@bob:nora.su', ...lastBody!});
    }
    final content = lastBody!['content'] as Map<String, dynamic>;
    return _json({
      'id': 'm1',
      'client_msg_id': lastBody!['client_msg_id'] ?? 'c1',
      'chat_id': 'chat',
      'chat_seq': 1,
      'sender_id': 'u',
      'sender': '@u:nora.su',
      'created_at': 1,
      'content': {'type': 'text', ...content},
    });
  }

  ResponseBody _json(Object v) => ResponseBody.fromString(
    jsonEncode(v),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

ApiClient _api(_Server s, String base) => ApiClient(
  apiBase: base,
  dio: Dio(BaseOptions(baseUrl: base))..httpClientAdapter = s,
);

void main() {
  group('разбор ссылок', () {
    test('burrow:// и https с тремя видами', () {
      expect(_p('burrow://example.com/u/alice'), const BurrowLink(BurrowLinkKind.user, 'example.com', 'alice'));
      expect(_p('https://Example.COM/c/News_Ru'), const BurrowLink(BurrowLinkKind.chat, 'example.com', 'news_ru'));
      expect(_p('burrow://example.com/join/$_code'), const BurrowLink(BurrowLinkKind.join, 'example.com', _code));
      expect(_p('https://example.com/u/alice/'), isNotNull); // хвостовой слэш
      expect(_p('https://example.com/u/@alice')?.value, 'alice');
    });

    test('порт локального сервера остаётся в домене', () {
      final l = _p('burrow://127.0.0.1:8080/u/bob')!;
      expect(l.domain, '127.0.0.1:8080');
      expect(l.host, '127.0.0.1');
      expect(_p('http://localhost:8080/join/$_code')!.domain, 'localhost:8080');
    });

    test('чужие и битые ссылки не разбираются', () {
      for (final s in [
        'https://example.com/privacy',
        'https://example.com/u',
        'https://example.com/u/alice/extra',
        'https://example.com/x/alice',
        'ftp://example.com/u/alice',
        'burrow:///u/alice',
        'https://user:pass@example.com/u/alice',
        'https://example.com/c/1news', // имя чата не с цифры
        'https://example.com/c/abc', // короче 5
        'https://example.com/join/short',
        'https://example.com/join/$_code!',
        'https://example.com/u/al%20ice',
      ]) {
        expect(_p(s), isNull, reason: s);
      }
    });

    test('свой сервер: домен, порт, хост без порта', () {
      expect(sameServer('example.com', 'EXAMPLE.com'), isTrue);
      expect(sameServer('127.0.0.1:8080', '127.0.0.1:8080'), isTrue);
      expect(sameServer('127.0.0.1:8080', '127.0.0.1'), isTrue);
      expect(sameServer('127.0.0.1:8080', '127.0.0.1:9090'), isFalse);
      expect(sameServer('evil.com', 'example.com'), isFalse);
      expect(isBurrowLink(Uri.parse('https://example.com.evil.org/u/alice'), ['example.com']), isFalse);
    });

    test('ссылка для пересылки и обратно', () {
      final url = webLink('https://example.com/', BurrowLinkKind.user, 'alice');
      expect(url, 'https://example.com/u/alice');
      expect(_p(url), const BurrowLink(BurrowLinkKind.user, 'example.com', 'alice'));
      expect(_p(_p(url).toString())!.domain, 'example.com'); // toString — burrow://
    });

    test('подделки хоста не проходят', () {
      for (final s in [
        'https://evil.com@example.com/u/alice', // логин в адресе
        'https://example.com:pass@evil.com/u/alice',
        'burrow://example.com%2Fevil.com/u/alice', // %XX в хосте
        'https://пример.рф/u/alice', // юникод в хосте — только punycode
        'https://example.com./u/alice', // точка в конце
        'https://-example.com/u/alice',
        'https://exa_mple.com/u/alice',
        'https://example.123/u/alice', // цифровой «домен верхнего уровня»
        'https://256.1.1.1/u/alice',
        'https://[::1]:8080/u/alice', // IPv6 не бывает доменом сервера
        'https://a.com:99999/u/alice', // порт больше 65535
        'https://a.com:0/u/alice',
        'https://example.com//u/alice', // лишний слэш
        'https://example.com/u/alice%2F..%2Fadmin',
        'https://example.com/u/al%E2%80%AEice', // bidi через %XX
        'https://example.com/u/%ZZ',
        'https://example.com/u/ab', // имя короче 3
        'https://example.com/u/${'a' * 33}', // длиннее 32
        'https://example.com/join/${'A' * 65}',
        'https://example.com/c/${'a' * 33}',
        'javascript://example.com/u/alice',
        'burrow:example.com/u/alice',
        'burrow://${'a' * 600}.com/u/alice',
      ]) {
        expect(_p(s), isNull, reason: s);
      }
      // punycode и IPv4 с портом — можно.
      expect(_p('https://xn--e1afmkfd.xn--p1ai/u/alice')?.domain, 'xn--e1afmkfd.xn--p1ai');
      expect(_p('burrow://10.0.0.5:8443/u/alice')?.domain, '10.0.0.5:8443');
      // Запрос и якорь не мешают и не используются.
      expect(
        _p('https://example.com/u/alice?utm=1#top'),
        const BurrowLink(BurrowLinkKind.user, 'example.com', 'alice'),
      );
    });

    test('из текста: края обрезаются, пробелы, юникод, bidi и «\\» внутри — мимо', () {
      expect(parseBurrowLinkText('  burrow://example.com/u/alice \n')?.value, 'alice');
      for (final s in [
        'burrow://example.com/u/al ice',
        'burrow://example.com/u/alice\u202E',
        'burrow://exam\u200Bple.com/u/alice', // невидимый пробел
        'burrow://ехаmple.com/u/alice', // кириллические «е», «х», «а»
        'https://a.com\\@evil.com/u/alice',
        'burrow://example.com/u/alice\u0000',
        'burrow://example.com/join/${'A' * 600}',
        '',
        'просто текст',
      ]) {
        expect(parseBurrowLinkText(s), isNull, reason: s);
      }
      expect(burrowUriOf('burrow://example.com/c/news_ru')?.scheme, 'burrow');
      expect(burrowUriOf('https://example.com/about'), isNull);
    });
  });

  group('какой аккаунт открывает ссылку', () {
    final a = _acc('a', 'example.com', 'https://burrow.example.com/api/v1');
    final b = _acc('b', 'nora.su', 'https://nora.su/api/v1');
    final b2 = _acc('b2', 'nora.su', 'https://nora.su/api/v1');
    final local = _acc('l', '127.0.0.1', 'http://127.0.0.1:8080/api/v1');

    test('по домену адресов и по хосту API', () {
      final s = Sessions([a, b, local], 'a');
      expect(accountForLink(_p('burrow://example.com/u/xyz')!, s)?.id, 'a');
      expect(accountForLink(_p('https://burrow.example.com/u/xyz')!, s)?.id, 'a');
      expect(accountForLink(_p('burrow://nora.su/c/news_ru')!, s)?.id, 'b');
      expect(accountForLink(_p('burrow://127.0.0.1:8080/u/xyz')!, s)?.id, 'l');
      expect(accountForLink(_p('burrow://other.org/u/xyz')!, s), isNull);
    });

    test('несколько аккаунтов на сервере — сначала открытый', () {
      expect(accountForLink(_p('burrow://nora.su/u/xyz')!, Sessions([a, b, b2], 'b2'))?.id, 'b2');
      expect(accountForLink(_p('burrow://nora.su/u/xyz')!, Sessions([a, b, b2], 'a'))?.id, 'b');
    });

    test('QR: burrow:// любого сервера, https — только своих, остальное — текст', () {
      final s = Sessions([a, b], 'a');
      expect(scannedBurrowLink('burrow://other.org/u/bob', s).toString(), 'burrow://other.org/u/bob');
      expect(scannedBurrowLink(' https://nora.su/c/news_ru ', s).toString(), 'https://nora.su/c/news_ru');
      expect(scannedBurrowLink('https://burrow.example.com/join/$_code', s), isNotNull);
      expect(scannedBurrowLink('https://other.org/c/news_ru', s), isNull); // чужой сайт с похожим путём
      expect(scannedBurrowLink('https://nora.su.evil.org/u/bob', s), isNull);
      expect(scannedBurrowLink('https://nora.su/', s), isNull);
      expect(scannedBurrowLink('WIFI:S:home;T:WPA;P:secret;;', s), isNull);
    });

    test('ссылка на профиль: свой сервер — адрес сайта, чужой — домен из адреса', () {
      User u(String address) => User(id: '1', username: 'bob', address: address, displayName: 'Bob');
      expect(profileUrl(u('@bob:example.com'), a), 'https://burrow.example.com/u/bob');
      expect(profileUrl(u('@bob:127.0.0.1'), local), 'http://127.0.0.1:8080/u/bob');
      expect(profileUrl(u('@bob:nora.su'), a), 'https://nora.su/u/bob');
    });
  });

  group('соцсети', () {
    test('адреса по имени', () {
      expect(socialUrl('telegram', 'durov').toString(), 'https://t.me/durov');
      expect(socialUrl('telegram', '@durov').toString(), 'https://t.me/durov');
      expect(socialUrl('youtube', 'mkbhd').toString(), 'https://youtube.com/@mkbhd');
      expect(socialUrl('github', 'octocat').toString(), 'https://github.com/octocat');
      expect(socialUrl('vk', 'durov').toString(), 'https://vk.com/durov');
      expect(socialUrl('instagram', 'nasa').toString(), 'https://instagram.com/nasa');
      expect(socialUrl('x', 'jack').toString(), 'https://x.com/jack');
      expect(socialUrl('tiktok', 'khaby.lame').toString(), 'https://tiktok.com/@khaby.lame');
      expect(socialUrl('twitch', 'shroud').toString(), 'https://twitch.tv/shroud');
    });

    test('Discord: имя копируется, приглашение открывается', () {
      expect(socialUrl('discord', 'someone'), isNull);
      expect(socialUrl('discord', 'https://discord.gg/abc').toString(), 'https://discord.gg/abc');
      expect(socialUrl('site', 'https://example.com/me').toString(), 'https://example.com/me');
    });

    test('проверка ввода как на сервере', () {
      expect(validateSocial('telegram', '@durov'), isNull);
      expect(validateSocial('github', 'https://github.com/x'), isNull);
      expect(validateSocial('site', 'example.com'), isNotNull);
      expect(validateSocial('site', 'http://example.com'), isNotNull);
      expect(validateSocial('telegram', 'http://t.me/x'), isNotNull);
      expect(validateSocial('vk', 'имя'), isNotNull);
      expect(validateSocial('vk', ''), isNotNull);
      expect(validateSocial('x', 'https://user:pw@x.com/a'), isNotNull);
      expect(normalizeSocial(' @durov '), 'durov');
    });

    test('ссылка только на сам сервис', () {
      expect(validateSocial('telegram', 'https://t.me/durov'), isNull);
      expect(validateSocial('telegram', 'https://telegram.me/durov'), isNull);
      expect(validateSocial('youtube', 'https://youtu.be/dQw4w9WgXcQ'), isNull);
      expect(validateSocial('youtube', 'https://www.youtube.com/@mkbhd'), isNull);
      expect(validateSocial('x', 'https://twitter.com/jack'), isNull);
      expect(validateSocial('discord', 'https://discord.com/invite/abc'), isNull);
      expect(validateSocial('twitch', 'https://twitch.tv/shroud'), isNull);
      for (final (kind, v) in [
        ('telegram', 'https://evil.com/durov'),
        ('telegram', 'https://t.me.evil.com/durov'),
        ('telegram', 'https://evilt.me/durov'),
        ('github', 'https://gist.github.com.evil.io/x'),
        ('youtube', 'https://youtube.com:8443/x'), // порт
        ('vk', 'https://vk.com@evil.com/x'),
        ('instagram', 'https://instagram.com\\@evil.com/x'),
        ('tiktok', 'https://tiktok.com/@a b'),
        ('site', 'https://пример.рф/'),
        ('site', 'https://example.com/\u202Egnp.exe'), // bidi
        ('site', 'https://exa\u200Bmple.com/'), // невидимый символ
        ('site', 'https://127.0.0.1/'),
        ('site', 'https://${'a' * 250}.com/'),
        ('telegram', 'durоv'), // кириллическая «о»
        ('telegram', 'du\u0000rov'),
        ('telegram', '..'),
        ('telegram', 'a' * 65),
        ('telegram', 't.me/durov'), // без https — не имя
        ('vk', 'https://vk.com/away.php?to=https://evil.com'), // переход
        ('youtube', 'https://www.youtube.com/redirect?q=evil.com'),
        ('github', 'https://github.com/login?return_to=https%3A%2F%2Fevil.com'),
        ('site', 'https://example.com/go?u=https://evil.com'),
        ('site', 'https://1.2.3.4/'), // IP вместо домена
        ('site', 'https://example.123/'),
        ('site', 'https://example.com:8443/'),
        ('mastodon', 'alice'), // неизвестный вид
      ]) {
        expect(validateSocial(kind, v), isNotNull, reason: '$kind $v');
        expect(socialUrl(kind, v), isNull, reason: '$kind $v');
      }
    });

    test('переход внутри ссылки ищется только в пути и запросе', () {
      expect(hasNestedLink('https://example.com/blog#see://x'), isFalse);
      expect(hasNestedLink('https://example.com/a/redirect'), isTrue);
      expect(hasNestedLink('https://Example.com/A?To=HTTPS%3A%2F%2Fx'), isTrue);
      expect(validateSocial('site', 'https://example.com/redirect-guide'), isNotNull); // как на сервере: «/redirect»
    });

    test('показ: подпись, проверка присланного сервером, список целиком', () {
      expect(socialLabel(const ProfileLink('github', 'octocat')), '@octocat');
      expect(socialLabel(const ProfileLink('site', 'https://www.example.com/blog/')), 'example.com/blog');
      expect(isShownSocial(const ProfileLink('telegram', 'https://evil.com/x')), isFalse);
      expect(isShownSocial(const ProfileLink('site', 'https://example.com')), isTrue);
      final seven = [for (var i = 0; i < 7; i++) ProfileLink('github', 'u$i')];
      expect(validateSocialList(seven), contains('6'));
      expect(validateSocialList(seven.take(6).toList()), isNull);
    });

    test('ссылки в профиле переживают кеш', () {
      final u = User.fromJson({
        'id': '1',
        'username': 'bob',
        'address': '@bob:nora.su',
        'links': [
          {'kind': 'github', 'value': 'bob'},
          {'kind': 'site'}, // битая — пропускается
        ],
      });
      expect(u.links, [const ProfileLink('github', 'bob')]);
      expect(User.fromJson(jsonDecode(jsonEncode(u.toJson())) as Map<String, dynamic>).links, u.links);
      expect(User.fromJson({'id': '1', 'username': 'b', 'address': '@b:x'}).links, isEmpty);
    });
  });

  group('возможности сервера', () {
    final preview = LinkPreview(url: 'https://a.b/', title: 'A');

    test('превью уходит только серверу с link_preview', () async {
      final old = _Server(['media']);
      await _api(old, 'https://old.example/api/v1').send('chat', 'c1', Content.text('https://a.b/', preview: preview));
      expect((old.lastBody!['content'] as Map).containsKey('preview'), isFalse);
      await _api(old, 'https://old.example/api/v1').edit('m1', 'https://a.b/', preview: preview);
      expect((old.lastBody!['content'] as Map).containsKey('preview'), isFalse);

      final fresh = _Server(['media', 'link_preview']);
      await _api(
        fresh,
        'https://new.example/api/v1',
      ).send('chat', 'c1', Content.text('https://a.b/', preview: preview));
      expect((fresh.lastBody!['content'] as Map)['preview'], isA<Map<String, dynamic>>());
      // Список возможностей запрашивается один раз.
      await _api(fresh, 'https://new.example/api/v1').edit('m1', 'https://a.b/', preview: preview);
      expect(fresh.wellKnownHits, 1);
    });

    test('превью только для ссылки, стоящей в тексте целиком (как проверяет сервер)', () async {
      expect(containsWholeLink('см. https://a.b/x.', 'https://a.b/x'), isTrue);
      expect(containsWholeLink('(https://a.b/x)!', 'https://a.b/x'), isTrue);
      expect(containsWholeLink('«https://a.b/x»', 'https://a.b/x'), isTrue);
      expect(containsWholeLink('https://a.b/x…\nдальше', 'https://a.b/x'), isTrue);
      expect(containsWholeLink('смhttps://a.b/x', 'https://a.b/x'), isFalse);
      expect(containsWholeLink('https://a.b/xyz', 'https://a.b/x'), isFalse);
      expect(containsWholeLink('https://a.b/x.ru', 'https://a.b/x'), isFalse);
      expect(containsWholeLink('https://a.b/x`', 'https://a.b/x'), isFalse);
      // Первая ссылка-кусок слова пропускается, превью строится по следующей.
      expect(firstLink('xhttps://a.b/1 и https://c.d/2'), 'https://c.d/2');
      expect(firstLink('xhttps://a.b/1'), isNull);

      final fresh = _Server(['link_preview']);
      final api = _api(fresh, 'https://whole.example/api/v1');
      await api.send('chat', 'c1', Content.text('глянь:https://a.b/', preview: preview));
      expect((fresh.lastBody!['content'] as Map).containsKey('preview'), isFalse);
      await api.send('chat', 'c2', Content.text('глянь: https://a.b/', preview: preview));
      expect((fresh.lastBody!['content'] as Map).containsKey('preview'), isTrue);
    });

    test('без связи возможностей нет, и ошибка не запоминается', () async {
      final s = _Server(['chat_links'], failWellKnown: true);
      final api = _api(s, 'https://flaky.example/api/v1');
      expect(await api.supports('chat_links'), isFalse);
      s.failWellKnown = false;
      expect(await api.supports('chat_links'), isTrue);
      expect(s.wellKnownHits, 2);
    });

    test('соцсети в PATCH /me — только серверу с profile_links', () async {
      final old = _Server(['media']);
      await expectLater(
        _api(old, 'https://old-links.example/api/v1').setProfileLinks(const [ProfileLink('github', 'bob')]),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unsupported')),
      );
      expect(old.lastBody, isNull); // PATCH не уходил

      final fresh = _Server(['profile_links']);
      await _api(fresh, 'https://new-links.example/api/v1').setProfileLinks(const [ProfileLink('github', 'bob')]);
      expect(fresh.lastBody!['links'], [
        {'kind': 'github', 'value': 'bob'},
      ]);
    });

    test('ответ /.well-known/burrow в любом виде', () {
      expect(ServerFeatures.fromWellKnown('{"features":["link_preview"]}').has(ServerFeatures.linkPreview), isTrue);
      expect(ServerFeatures.fromWellKnown('<html>').names, isEmpty);
      expect(ServerFeatures.fromWellKnown({'features': 'link_preview'}).names, isEmpty);
      expect(
        ServerFeatures.fromWellKnown({
          'features': ['chat_links', 7, null],
        }).names,
        {'chat_links'},
      );
      expect(ServerFeatures.fromWellKnown(null).names, isEmpty);
    });

    test('подстановка для тестов', () async {
      ServerFeatures.debugSet('https://fake.example/', const ServerFeatures({ServerFeatures.profileLinks}));
      final api = ApiClient(apiBase: 'https://fake.example/api/v1');
      expect(await api.supports(ServerFeatures.profileLinks), isTrue);
      expect(await api.supports(ServerFeatures.chatLinks), isFalse);
      expect(ServerFeatures.known('https://FAKE.example')?.has(ServerFeatures.profileLinks), isTrue);
      ServerFeatures.debugSet('https://fake.example', null);
      expect(ServerFeatures.known('https://fake.example'), isNull);
    });
  });

  group('вступление по ссылке', () {
    test('карточка публичного чата и приглашения', () {
      final c = LinkChatPreview.fromJson({
        'chat': {
          'id': 'c1',
          'type': 'channel',
          'title': 'Новости',
          'about': 'О главном',
          'members_count': 21,
          'join_mode': 'request',
          'public_name': 'news_ru',
        },
        'is_member': false,
        'request_pending': false,
      });
      expect(c.isChannel, isTrue);
      expect(c.byRequest, isTrue);
      expect(c.closed, isFalse);
      expect(c.membersCount, 21);
      expect(c.copyWith(requestPending: true).requestPending, isTrue);

      final inv = LinkChatPreview.fromJson({
        'chat': {'id': 'c2', 'type': 'group', 'title': 'Друзья', 'members_count': 3},
        'approval': false,
        'is_member': true,
        'request_pending': false,
      });
      expect(inv.byRequest, isFalse);
      expect(inv.closed, isFalse);
      expect(inv.isMember, isTrue);
      expect(JoinOutcome.fromJson({'status': 'requested', 'chat_id': 'c1'}).joined, isFalse);
    });

    test('ошибки понятным текстом', () {
      expect(joinErrorText(ApiException(404, 'link_invalid', '')), contains('недействительна'));
      expect(joinErrorText(ApiException(403, 'join_closed', '')), contains('только по приглашению'));
      expect(
        joinErrorText(ApiException(429, 'join_request_cooldown', '', retryAfter: const Duration(minutes: 42))),
        contains('через 42 мин'),
      );
      expect(joinErrorText(ApiException(429, 'join_request_cooldown', '')), contains('позже'));
    });
  });
}
