import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:burrow/app/providers.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/links/burrow_links.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/features/links/join_chat_sheet.dart';
import 'package:burrow/features/links/link_opener.dart' show NoAccountSheet;
import 'package:burrow/features/links/share_link_sheet.dart';
import 'package:burrow/features/profile/social_links.dart';
import 'package:burrow/widgets/avatar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _code = 'AbC123dEf456gHi789jK0_';
const _gone = 'ZZZ123dEf456gHi789jK0_';
final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

class _TestMediaCache extends MediaCache {
  _TestMediaCache(super.api, super.accountId, this._files, {this.delay});

  final Map<String, File> _files;
  final Completer<void>? delay;

  @override
  Future<File?> cached(String mediaId, {bool avatar = false}) async {
    if (delay != null) await delay!.future;
    return _files[mediaId];
  }

  @override
  Future<File> get(String mediaId, {void Function(int got, int total)? onProgress, bool avatar = false}) async =>
      _files[mediaId] ?? (throw StateError('missing $mediaId'));
}

ResponseBody _error(int status, String code, String message) => ResponseBody.fromString(
  jsonEncode({
    'error': {'code': code, 'message': message},
  }),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

/// Сервер с публичным чатом по заявкам и двумя приглашениями: в одном меня забанили, другое отозвано.
class _Server implements HttpClientAdapter {
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _, Future<void>? _) async {
    calls.add('${o.method} ${o.uri.path}');
    final Object? body = switch ('${o.method} ${o.uri.path}') {
      'GET /api/v1/public/chats/news_ru' => {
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
      },
      'GET /api/v1/public/chats/photo_news' => {
        'chat': {
          'id': 'c3',
          'type': 'channel',
          'title': 'ФотоНовости',
          'about': 'Канал с аватаркой',
          'avatar_media': 'av1',
          'members_count': 42,
          'join_mode': 'open',
          'public_name': 'photo_news',
        },
        'is_member': false,
        'request_pending': false,
      },
      'POST /api/v1/public/chats/news_ru/join' => {'status': 'requested', 'chat_id': 'c1'},
      'GET /api/v1/links/$_code' => {
        'chat': {'id': 'c2', 'type': 'group', 'title': 'Друзья', 'members_count': 3},
        'approval': false,
        'is_member': false,
        'request_pending': false,
      },
      'POST /api/v1/links/$_code/join' => _error(403, 'banned', 'banned'),
      'GET /api/v1/links/$_gone' => _error(404, 'link_invalid', 'gone'),
      _ => null,
    };
    if (body is ResponseBody) return body;
    if (body == null) return ResponseBody.fromString('', 204);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Widget _host(Widget child, {MediaCache? cache}) => ProviderScope(
  overrides: [if (cache != null) mediaCacheForProvider(cache.accountId).overrideWithValue(cache)],
  child: MaterialApp(
    theme: burrowDarkTheme,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  testWidgets('поделиться: QR-карточка, адрес и действия', (t) async {
    await t.pumpWidget(
      _host(const ShareLinkSheet(url: 'https://nora.su/u/bob', title: 'Боб', subtitle: '@bob:nora.su')),
    );
    await t.pump();
    expect(find.byType(BrandedQrCard), findsOneWidget);
    expect(find.text('https://nora.su/u/bob'), findsOneWidget);
    expect(find.text('@bob:nora.su'), findsOneWidget);
    expect(find.text('Скопировать'), findsOneWidget);
    expect(find.text('Сохранить QR'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('соцсети: значки и правка с проверкой', (t) async {
    await t.pumpWidget(
      _host(const SocialLinksRow(links: [ProfileLink('github', 'bob'), ProfileLink('site', 'https://b.ob')])),
    );
    expect(find.byType(Tooltip), findsNWidgets(2));
    expect(find.text('@bob'), findsOneWidget);
    expect(find.text('b.ob'), findsOneWidget);

    // Присланное сервером, но не прошедшее проверку, не показывается.
    await t.pumpWidget(
      _host(const SocialLinksRow(links: [ProfileLink('telegram', 'https://evil.example/x'), ProfileLink('x', 'jack')])),
    );
    expect(find.text('@jack'), findsOneWidget);
    expect(find.textContaining('evil'), findsNothing);

    final key = GlobalKey<SocialLinksEditorState>();
    await t.pumpWidget(_host(SocialLinksEditor(key: key, initial: const [ProfileLink('telegram', 'bob')])));
    expect(key.currentState!.changed, isFalse);
    await t.enterText(find.byType(TextField), 'плохое имя');
    expect(key.currentState!.changed, isTrue);
    expect(key.currentState!.collect(), isNull);
    await t.pump();
    expect(find.textContaining('латиница'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'https://evil.example/bob');
    await t.pump();
    expect(find.textContaining('Нужна ссылка на Telegram'), findsOneWidget); // подсказка, куда должна вести ссылка
    await t.enterText(find.byType(TextField), '@bob_2');
    await t.pump();
    expect(find.textContaining('Нужна ссылка на Telegram'), findsNothing); // исправили — ошибка ушла сразу
    expect(key.currentState!.collect(), [const ProfileLink('telegram', 'bob_2')]);
  });

  testWidgets('карточка чата: заявка и её отмена', (t) async {
    final server = _Server();
    const base = 'https://nora.su/api/v1';
    final api = ApiClient(
      apiBase: base,
      dio: Dio(BaseOptions(baseUrl: base))..httpClientAdapter = server,
    );
    await t.pumpWidget(
      _host(
        JoinChatSheet(api: api, link: const BurrowLink(BurrowLinkKind.chat, 'nora.su', 'news_ru'), account: 'a'),
        cache: _TestMediaCache(api, 'a', const {}),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Новости'), findsOneWidget);
    expect(find.descendant(of: find.byType(Avatar), matching: find.byIcon(Icons.campaign_rounded)), findsOneWidget);
    expect(find.textContaining('21 подписчик'), findsOneWidget);
    await t.tap(find.text('Подать заявку'));
    await t.pumpAndSettle();
    expect(find.text('Заявка отправлена'), findsOneWidget);
    await t.tap(find.text('Отозвать заявку'));
    await t.pumpAndSettle();
    expect(find.text('Подать заявку'), findsOneWidget);
    expect(server.calls, [
      'GET /api/v1/public/chats/news_ru',
      'POST /api/v1/public/chats/news_ru/join',
      'DELETE /api/v1/chats/c1/requests/me',
    ]);
  });

  testWidgets('приглашение: без нажатия не вступает; бан и отозванная ссылка — понятным текстом', (t) async {
    final server = _Server();
    const base = 'https://nora.su/api/v1';
    final api = ApiClient(
      apiBase: base,
      dio: Dio(BaseOptions(baseUrl: base))..httpClientAdapter = server,
    );
    final cache = _TestMediaCache(api, 'a', const {});
    await t.pumpWidget(
      _host(
        JoinChatSheet(api: api, link: const BurrowLink(BurrowLinkKind.join, 'nora.su', _code), account: 'a'),
        cache: cache,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Друзья'), findsOneWidget);
    expect(find.descendant(of: find.byType(Avatar), matching: find.byIcon(Icons.group_rounded)), findsOneWidget);
    expect(server.calls, ['GET /api/v1/links/$_code']);
    await t.tap(find.text('Вступить'));
    await t.pumpAndSettle();
    expect(find.text('Вы заблокированы в этом чате'), findsOneWidget);

    await t.pumpWidget(
      _host(
        JoinChatSheet(
          key: const ValueKey('gone'),
          api: api,
          link: const BurrowLink(BurrowLinkKind.join, 'nora.su', _gone),
          account: 'a',
        ),
        cache: cache,
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Ссылка недействительна'), findsOneWidget);
    expect(find.text('Закрыть'), findsOneWidget); // повтор не поможет
  });

  testWidgets('карточка чата с фото-аватаркой: показывает фото и передаёт его на QR', (t) async {
    final tmp = Directory.systemTemp.createTempSync('burrow_avatar_test_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final avFile = File('${tmp.path}/av1')..writeAsBytesSync(_png1x1);

    final server = _Server();
    const base = 'https://nora.su/api/v1';
    final api = ApiClient(
      apiBase: base,
      dio: Dio(BaseOptions(baseUrl: base))..httpClientAdapter = server,
    );
    final loadGate = Completer<void>();
    final cache = _TestMediaCache(api, 'a', {'av1': avFile}, delay: loadGate);

    await t.pumpWidget(
      _host(
        JoinChatSheet(
          api: api,
          link: const BurrowLink(BurrowLinkKind.chat, 'nora.su', 'photo_news'),
          account: 'a',
          origin: 'https://nora.su',
        ),
        cache: cache,
      ),
    );
    for (var i = 0; i < 10 && find.byType(Avatar).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }

    // Пока аватарка грузится, показана буква, а не значок канала.
    expect(find.descendant(of: find.byType(Avatar), matching: find.text('Ф')), findsOneWidget);
    expect(find.byIcon(Icons.campaign_rounded), findsNothing);

    loadGate.complete();
    await t.pumpAndSettle();

    final joinAvatar = t.widget<Avatar>(find.byType(Avatar).first);
    expect(joinAvatar.mediaId, 'av1');
    expect(joinAvatar.account, 'a');
    expect(joinAvatar.icon, isNull);
    expect(find.byIcon(Icons.campaign_rounded), findsNothing);
    expect(find.descendant(of: find.byType(Avatar), matching: find.byType(Image)), findsOneWidget);

    await t.tap(find.byIcon(Icons.share_outlined));
    await t.pumpAndSettle();

    final qrFinder = find.byType(BrandedQrCard);
    expect(qrFinder, findsOneWidget);
    final qrAvatarFinder = find.descendant(of: qrFinder, matching: find.byType(Avatar));
    expect(qrAvatarFinder, findsOneWidget);
    final qrAvatar = t.widget<Avatar>(qrAvatarFinder);
    expect(qrAvatar.mediaId, 'av1');
    expect(qrAvatar.account, 'a');
    expect(qrAvatar.size, 72);
    expect(find.descendant(of: qrAvatarFinder, matching: find.byType(Image)), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('ссылка на сервер без аккаунта — объяснение и вход', (t) async {
    await t.pumpWidget(_host(const NoAccountSheet(link: BurrowLink(BurrowLinkKind.chat, 'other.org', 'news_ru'))));
    expect(find.text('Нет аккаунта на other.org'), findsOneWidget);
    expect(find.text('Добавить аккаунт'), findsOneWidget);
  });
}
