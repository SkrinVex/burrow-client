import 'dart:convert';
import 'dart:io';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/media/prepare.dart';
import 'package:burrow/core/links/burrow_links.dart';
import 'package:burrow/core/links/idn.dart';
import 'package:burrow/core/links/link_previewer.dart';
import 'package:burrow/core/links/og_parser.dart';
import 'package:burrow/core/text/links.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final base = Uri.parse('https://example.org/news/1');

  group('разбор страницы', () {
    test('Open Graph главнее title и description', () {
      const html = '''
<html><head>
<title>Запасной заголовок</title>
<meta name="description" content="запасное описание">
<meta property="og:title" content="Новость &laquo;дня&raquo; &amp; всё&#33;">
<meta content="Описание &#x1F600; тут" property="og:description" />
<meta property='og:site_name' content='Пример'>
<meta property="og:image" content="/img/cover.jpg">
<meta property="og:image" content="/img/second.jpg">
</head></html>''';
      final m = parsePageMeta(html, base);
      expect(m.title, 'Новость «дня» & всё!');
      expect(m.description, 'Описание 😀 тут');
      expect(m.siteName, 'Пример');
      expect(m.image.toString(), 'https://example.org/img/cover.jpg');
    });

    test('без OG — twitter:, потом <title> и meta description', () {
      const tw =
          '<meta name="twitter:title" content="Твит"><meta name="twitter:image" content="//cdn.example.org/a.png">';
      final a = parsePageMeta(tw, base);
      expect(a.title, 'Твит');
      expect(a.image.toString(), 'https://cdn.example.org/a.png');

      const plain =
          '<HTML><HEAD><TITLE>\n  Просто   страница\n</TITLE><META NAME=description CONTENT="Коротко"></HEAD>';
      final b = parsePageMeta(plain, base);
      expect(b.title, 'Просто страница');
      expect(b.description, 'Коротко');
      expect(b.image, isNull);
    });

    test('комментарии и скрипты не считаются, картинка не-http отбрасывается, длина режется', () {
      final html =
          '<!-- <meta property="og:title" content="из комментария"> -->'
          '<script>var s = \'<meta property="og:title" content="из скрипта">\';</script>'
          '<meta property="og:title" content="${'д' * 400}">'
          '<meta property="og:image" content="javascript:alert(1)">'
          '<meta property="og:description" content="a > b">';
      final m = parsePageMeta(html, base);
      expect(m.title.length, maxTitle);
      expect(m.title.endsWith('…'), isTrue);
      expect(m.image, isNull);
      expect(m.description, 'a > b');
    });

    test('<base href> влияет на относительные адреса', () {
      const html = '<base href="https://static.example.org/s/"><meta property="og:image" content="p.jpg">';
      expect(parsePageMeta(html, base).image.toString(), 'https://static.example.org/s/p.jpg');
    });

    test('пустая страница — пустой результат', () {
      expect(parsePageMeta('<html><body>текст</body></html>', base).isEmpty, isTrue);
    });
  });

  group('кодировки и сущности', () {
    test('сущности', () {
      expect(decodeEntities('&lt;b&gt; &quot;x&quot; &#39;y&#39; &nbsp;&mdash;'), '<b> "x" \'y\'  —');
      expect(decodeEntities('&unknown; & просто'), '&unknown; & просто');
      expect(decodeEntities('&#0; &#xD800;'), '� �');
    });

    test('charset из заголовка', () {
      final bytes = _cp1251('<title>Привет, мир</title>');
      expect(decodeHtml(bytes, contentType: 'text/html; charset=windows-1251'), '<title>Привет, мир</title>');
    });

    test('charset из <meta>', () {
      final html = '<meta charset="windows-1251"><title>Ёжик</title>';
      expect(decodeHtml(_cp1251(html)), html);
      final koi = '<meta http-equiv="Content-Type" content="text/html; charset=koi8-r"><title>Ёжик</title>';
      expect(decodeHtml(_koi8(koi)), koi);
    });

    test('по умолчанию UTF-8, битые байты не роняют разбор', () {
      expect(decodeHtml(utf8.encode('﻿Юникод')), 'Юникод');
      expect(decodeHtml([0x41, 0xFF, 0x42]), 'A�B');
    });

    test('latin1 читается как windows-1252', () {
      expect(decodeCharset([0x93, 0x41, 0x94, 0xE9], 'iso-8859-1'), '“A”é');
    });
  });

  test('id ролика YouTube', () {
    String? id(String u) => youtubeId(Uri.parse(u));
    expect(id('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10'), 'dQw4w9WgXcQ');
    expect(id('https://m.youtube.com/watch?feature=share&v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(id('https://youtu.be/dQw4w9WgXcQ?si=abc'), 'dQw4w9WgXcQ');
    expect(id('https://youtube.com/shorts/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(id('https://www.youtube.com/embed/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(id('https://www.youtube.com/channel/UCxxxxxxxxxx'), isNull);
    expect(id('https://youtube.com.evil.org/watch?v=dQw4w9WgXcQ'), isNull);
    expect(id('https://www.youtube.com/watch?v=short'), isNull);
  });

  test('локальные и внутренние адреса не открываются', () {
    for (final h in [
      'localhost',
      'LOCALHOST.',
      'printer.local',
      'router',
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.1',
      '169.254.169.254',
      '100.64.0.1',
      '0.0.0.0',
      '[::1]',
      '::',
      'fe80::1',
      'fd00::1',
      '::ffff:192.168.0.1',
      '2130706433',
      '0x7f000001',
    ]) {
      expect(isPrivateHost(h), isTrue, reason: h);
    }
    for (final h in ['example.org', '8.8.8.8', '172.32.0.1', '2a00:1450:4001::1', 'пример.рф']) {
      expect(isPrivateHost(h), isFalse, reason: h);
    }
    expect(isPrivateAddress(InternetAddress('93.184.216.34')), isFalse);
  });

  test('превью для локальных адресов не строится, в сеть не ходим', () async {
    var lookups = 0;
    final p = LinkPreviewer(
      lookup: (h) async {
        lookups++;
        return [InternetAddress('192.168.0.10')]; // имя резолвится во внутреннюю сеть
      },
    );
    expect(await p.load('http://127.0.0.1:8080/'), isNull);
    expect(await p.load('http://localhost/'), isNull);
    expect(await p.load('https://intranet.example.org/'), isNull);
    expect(await p.load('ftp://example.org/'), isNull);
    expect(lookups, 1);
  });

  test('картинка превью уменьшается до 800 px и становится JPEG', () async {
    final src = img.encodePng(img.Image(width: 2000, height: 1000, numChannels: 4));
    final out = await shrinkImage(src);
    final im = img.decodeJpg(out!)!;
    expect(im.width, 800);
    expect(im.height, 400);
    expect(await shrinkImage(utf8.encode('не картинка')), isNull);
  });

  group('ссылки в тексте', () {
    test('находятся, хвостовая пунктуация отрезается', () {
      final l = findLinks(
        'см. https://example.org/a?b=1. И (https://ru.wikipedia.org/wiki/Кот_(значения)), ещё http://x.y!',
      );
      expect(
        [for (final x in l) x.url],
        ['https://example.org/a?b=1', 'https://ru.wikipedia.org/wiki/Кот_(значения)', 'http://x.y'],
      );
      expect(firstLink('без ссылок'), isNull);
      expect(firstLink('«https://example.org»'), 'https://example.org');
    });
  });

  group('домены', () {
    test('punycode раскрывается', () {
      expect(punycodeDecode('e1afmkfd'), 'пример');
      expect(displayHost('xn--e1afmkfd.xn--p1ai'), 'пример.рф');
      expect(displayHost(Uri.parse('https://пример.рф/').host), 'пример.рф');
      expect(displayHost('Example.ORG'), 'example.org');
    });

    test('смесь алфавитов в одной части домена', () {
      expect(hasMixedScripts('example.org'), isFalse);
      expect(hasMixedScripts('пример.рф'), isFalse);
      expect(hasMixedScripts('пример.com'), isFalse);
      expect(hasMixedScripts('аpple.com'), isTrue); // первая «а» кириллическая
      expect(hasMixedScripts('xn--pple-43d.com'), isTrue);
    });

    test('ссылки на свои серверы Burrow', () {
      final mine = ['burrow.example.org', '127.0.0.1:8080'];
      expect(isBurrowLink(Uri.parse('https://burrow.example.org/u/alice'), mine), isTrue);
      expect(isBurrowLink(Uri.parse('https://burrow.example.org/join/AbC123dEf456gHi789jK0_'), mine), isTrue);
      expect(isBurrowLink(Uri.parse('http://127.0.0.1:8080/c/news_ru'), mine), isTrue);
      expect(isBurrowLink(Uri.parse('burrow://burrow.example.org/c/news_ru'), mine), isTrue);
      expect(isBurrowLink(Uri.parse('https://burrow.example.org/privacy'), mine), isFalse);
      expect(isBurrowLink(Uri.parse('https://other.org/u/alice'), mine), isFalse);
    });
  });

  test('превью в Content: туда и обратно', () {
    final c = Content.text(
      'смотри https://example.org/a',
      preview: const LinkPreview(
        url: 'https://example.org/a',
        title: 'Заголовок',
        description: 'Описание',
        siteName: 'Пример',
        image: 'media-1',
      ),
    );
    final j = jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>;
    expect(j['preview'], {
      'url': 'https://example.org/a',
      'title': 'Заголовок',
      'description': 'Описание',
      'site_name': 'Пример',
      'image': 'media-1',
    });
    final back = Content.fromJson(j);
    expect(back.preview!.title, 'Заголовок');
    expect(back.preview!.siteName, 'Пример');
    expect(back.preview!.image, 'media-1');
    expect(back.shownPreview, isNotNull);

    // Без картинки и пустых полей — только url.
    expect(const LinkPreview(url: 'https://a.b').toJson(), {'url': 'https://a.b'});
    expect(Content.fromJson({'type': 'text', 'text': 'x'}).preview, isNull);
    expect(Content.fromJson({'type': 'text', 'text': 'x', 'preview': 'мусор'}).preview, isNull);

    // Ссылку стёрли правкой — карточку не показываем.
    final edited = Content.fromJson({...j, 'text': 'уже без ссылки'});
    expect(edited.shownPreview, isNull);
  });
}

List<int> _cp1251(String s) => [
  for (final r in s.runes)
    if (r < 0x80)
      r
    else if (r >= 0x410 && r <= 0x44F)
      r - 0x410 + 0xC0
    else if (r == 0x401)
      0xA8
    else if (r == 0x451)
      0xB8
    else
      0x3F,
];

List<int> _koi8(String s) {
  const t = 'юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ';
  return [
    for (final ch in s.split(''))
      if (ch.codeUnitAt(0) < 0x80)
        ch.codeUnitAt(0)
      else if (ch == 'ё')
        0xA3
      else if (ch == 'Ё')
        0xB3
      else
        0xC0 + t.indexOf(ch),
  ];
}
