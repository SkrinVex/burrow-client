import 'dart:convert';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/db/shared_media.dart';
import 'package:burrow/core/text/links.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Attachment _a(String id, String mime, {String name = ''}) => Attachment(id: id, mime: mime, size: 1000, name: name);

void main() {
  group('ссылки из текста', () {
    List<String> urls(String text, {List<Entity> entities = const []}) => [
      for (final l in extractLinks(Content(type: 'text', text: text, entities: entities))) l.url,
    ];

    test('находит http(s) и www, отрезает пунктуацию', () {
      expect(urls('Смотри https://example.com/a?b=1, и www.burrow.chat.'), [
        'https://example.com/a?b=1',
        'https://www.burrow.chat',
      ]);
      expect(urls('(см. http://x.org/path)'), ['http://x.org/path']);
      expect(urls('https://ru.wikipedia.org/wiki/Нора_(значения)!'), ['https://ru.wikipedia.org/wiki/Нора_(значения)']);
    });

    test('без повторов и без мусора', () {
      expect(urls('https://a.ru https://a.ru'), ['https://a.ru']);
      expect(urls('awww.com и http:// и просто текст'), isEmpty);
    });

    test('ссылка под текстом берётся из разметки', () {
      final links = extractLinks(
        Content(
          type: 'text',
          text: 'вот тут',
          entities: [Entity(type: 'link', offset: 4, length: 3, url: 'https://www.Site.org/x')],
        ),
      );
      expect(links.single.url, 'https://www.Site.org/x');
      expect(links.single.domain, 'site.org');
      expect(links.single.shown, 'тут');
    });

    test('mailto и чужие схемы — не веб-ссылки', () {
      expect(linkDomain('mailto:a@b.c'), isNull);
      expect(linkDomain('javascript:alert(1)'), isNull);
      expect(linkDomain('www.example.com'), 'example.com');
    });
  });

  group('выборки из базы', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    var n = 0;
    Future<void> put(
      Content c, {
      List<Attachment> atts = const [],
      String chat = 'c1',
      String account = 'acc',
      bool deleted = false,
      int? at,
    }) async {
      n++;
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              accountId: account,
              clientMsgId: 'm${n.toString().padLeft(4, '0')}',
              chatId: chat,
              chatSeq: Value(n),
              senderId: 'u1',
              sender: '@u:x',
              createdAt: at ?? 1000 + n,
              deleted: Value(deleted),
              content: jsonEncode(c.toJson()),
              attachments: Value(jsonEncode([for (final a in atts) a.toJson()])),
            ),
          );
    }

    Future<void> fill() async {
      n = 0;
      await put(Content.text('привет'));
      await put(
        Content(type: 'media', text: 'фото', media: ['p1', 'v1', 'f1']),
        atts: [
          _a('p1', 'image/jpeg'),
          _a('v1', 'video/mp4'),
          _a('f1', 'application/pdf', name: 'doc.pdf'),
        ],
      );
      await put(
        Content(type: 'media', media: ['p2']),
        atts: [_a('p2', 'image/png')],
      );
      await put(
        Content(type: 'media', media: ['f2']),
        atts: [_a('f2', 'image/heic', name: 'a.heic')],
      );
      await put(
        Content(type: 'voice', media: ['vo1'], duration: 3000),
        atts: [_a('vo1', 'audio/ogg')],
      );
      await put(Content.text('ссылка https://example.com'));
      await put(Content.text('удалено https://gone.com'), deleted: true);
      await put(
        Content(type: 'media', media: ['p3']),
        atts: [_a('p3', 'image/jpeg')],
        deleted: true,
      );
      await put(
        Content(type: 'media', media: ['p4']),
        atts: [_a('p4', 'image/jpeg')],
        chat: 'c2',
      );
      await put(
        Content(type: 'media', media: ['p5']),
        atts: [_a('p5', 'image/jpeg')],
        account: 'other',
      );
    }

    test('счётчики по видам, без удалённых и чужих чатов', () async {
      await fill();
      final c = await db.watchSharedCounts('acc', 'c1').first;
      expect([c.media, c.files, c.voice, c.links], [3, 2, 1, 1]);
      expect((await db.watchSharedCounts('acc', 'nope').first).isEmpty, isTrue);
    });

    test('элементы вкладок', () async {
      await fill();
      Future<List<String>> ids(SharedKind k) async => [
        for (final i in sharedItems(k, await db.sharedMessages('acc', 'c1', k))) i.attachment?.id ?? i.link!.url,
      ];
      expect(await ids(SharedKind.media), ['p2', 'p1', 'v1']);
      expect(await ids(SharedKind.files), ['f2', 'f1']);
      expect(await ids(SharedKind.voice), ['vo1']);
      expect(await ids(SharedKind.links), ['https://example.com']);
    });

    test('страницы по курсору не теряют и не повторяют сообщения с одинаковым временем', () async {
      n = 0;
      for (var i = 0; i < 25; i++) {
        await put(
          Content(type: 'media', media: ['x$i']),
          atts: [_a('x$i', 'image/jpeg')],
          at: 5000 + i ~/ 4,
        );
      }
      final seen = <String>[];
      SharedCursor? cur;
      while (true) {
        final page = await db.sharedMessages('acc', 'c1', SharedKind.media, before: cur, limit: 7);
        if (page.isEmpty) break;
        seen.addAll(page.map((m) => m.clientMsgId));
        cur = SharedCursor.after(page.last);
      }
      expect(seen.length, 25);
      expect(seen.toSet().length, 25);
      expect(seen.first, 'm0025');
    });

    test('сколько сообщений ленты новее нужного — для перехода к нему', () async {
      await fill();
      final m = await db.messageByKey('acc', 'm0002');
      // В c1 после m0002 ещё 4 видимых сообщения (удалённые в ленте больше не показываются).
      expect(await db.newerCount(m!), 4);
      expect(await db.messageByKey('other', 'm0002'), isNull);
    });
  });
}
