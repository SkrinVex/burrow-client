// Публичные имена чатов, заявки на вступление (события и счётчик), вход с 2FA.
import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/app/providers.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/auth/session_store.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/push/fcm.dart';
import 'package:burrow/core/push/push_payload.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/core/text/public_name.dart';
import 'package:burrow/features/auth/login_screen.dart';
import 'package:burrow/features/auth/two_factor_code.dart';
import 'package:burrow/features/group/chat_access_screen.dart';
import 'package:burrow/features/group/chat_bans_screen.dart';
import 'package:burrow/features/group/join_requests_screen.dart';
import 'package:burrow/features/settings/two_factor_screen.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

/// Сеть движку в этих тестах не нужна: события подаются через applyEvents
/// или одной страницей /sync из [pages].
class _NoApi implements BurrowApi {
  final pages = <SyncPage>[];

  @override
  Future<SyncPage> sync(int since) async =>
      pages.isEmpty ? SyncPage(events: const [], nextSince: since, hasMore: false, reset: false) : pages.removeAt(0);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// Сервер в памяти: ответ по «МЕТОД путь», все запросы запоминаются.
class _Server extends Interceptor {
  _Server(this.routes);

  final Map<String, Object? Function(RequestOptions o)> routes;
  final requests = <RequestOptions>[];

  List<String> get calls => [for (final r in requests) '${r.method} ${r.uri.path}'];

  @override
  void onRequest(RequestOptions o, RequestInterceptorHandler h) {
    requests.add(o);
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final route = routes['${o.method} $path'];
    if (route == null) {
      h.reject(
        DioException(
          requestOptions: o,
          response: Response(
            requestOptions: o,
            statusCode: 404,
            data: {
              'error': {'code': 'not_found', 'message': 'Нет такого'},
            },
          ),
        ),
      );
      return;
    }
    final res = route(o);
    if (res is _Fail) {
      h.reject(
        DioException(
          requestOptions: o,
          response: Response(
            requestOptions: o,
            statusCode: res.status,
            headers: Headers.fromMap({
              if (res.retryAfter != null) 'retry-after': ['${res.retryAfter}'],
            }),
            data: {
              'error': {'code': res.code, 'message': res.message},
            },
          ),
        ),
      );
      return;
    }
    h.resolve(Response(requestOptions: o, statusCode: res == null ? 204 : 200, data: res));
  }
}

class _Fail {
  const _Fail(this.status, this.code, [this.message = 'Ошибка', this.retryAfter]);

  final int status;
  final String code;
  final String message;
  final int? retryAfter;
}

ApiClient _api(_Server s) => ApiClient(
  apiBase: 'https://chat.example.org/api/v1',
  dio: Dio(BaseOptions(baseUrl: 'https://chat.example.org/api/v1'))..interceptors.add(s),
);

const _me = AccountInfo(
  id: 'me:example.org',
  userId: 'me',
  username: 'me',
  domain: 'example.org',
  apiBase: 'https://chat.example.org/api/v1',
  token: 't',
  deviceId: 'd',
);

/// Экран в приложении с подменённым сервером и открытым аккаунтом.
Widget _app(ApiClient api, Widget home, {List overrides = const []}) => ProviderScope(
  overrides: [
    apiProvider.overrideWithValue(api),
    sessionProvider.overrideWithValue(const AsyncValue.data(_me)),
    engineProvider.overrideWithValue(null),
    ...overrides.cast(),
  ],
  child: MaterialApp(home: home),
);

/// Вход без сети: пароль всегда верный, но нужен код; код 000000 — билет сгорел.
class _TwoFactorSessions extends SessionNotifier {
  final tickets = <String>[];

  @override
  Future<Sessions> build() async => Sessions.empty;

  @override
  Future<void> login(ServerInfo server, String username, String password) async => throw const TwoFactorRequired('tk1');

  @override
  Future<void> loginTwoFactor(ServerInfo server, String ticket, String code) async {
    tickets.add(ticket);
    throw ApiException(401, code == '000000' ? 'ticket_invalid' : 'invalid_code', 'x');
  }
}

Map<String, dynamic> _user(String id) => {
  'id': id,
  'username': id,
  'address': '@$id:test.local',
  'display_name': 'Имя $id',
};

void main() {
  group('публичное имя', () {
    test('подходящие имена', () {
      for (final n in ['burrow', 'my_chat', '_team', 'abcde', 'a' * 32, 'News_2026', '@dev_chat']) {
        expect(publicNameError(n), isNull, reason: n);
      }
    });

    test('неподходящие имена', () {
      expect(publicNameError(''), isNotNull);
      expect(publicNameError('abcd'), 'Не короче 5 символов');
      expect(publicNameError('a' * 33), 'Не длиннее 32 символов');
      expect(publicNameError('1chat'), 'Имя не может начинаться с цифры');
      expect(publicNameError('чат_тут'), 'Только латинские буквы, цифры и «_»');
      expect(publicNameError('my-chat'), isNotNull);
      expect(publicNameError('my chat'), isNotNull);
    });

    test('нормализация и ссылки', () {
      expect(normalizePublicName('  @My_Chat '), 'my_chat');
      expect(publicChatUrl('example.com', 'https://burrow.example.com/api/v1', 'team'), 'https://example.com/c/team');
      expect(publicChatUrl('127.0.0.1:8080', 'http://127.0.0.1:8080/api/v1', 'team'), 'http://127.0.0.1:8080/c/team');
    });
  });

  group('вход с 2FA', () {
    final ok = {'session_token': 't', 'device_id': 'd', 'user': _user('u1')};

    test('обычный ответ — сеанс', () {
      final r = LoginResult.parse(ok);
      expect(r.token, 't');
      expect(r.user.id, 'u1');
    });

    test('two_factor_required — билет вместо сеанса', () {
      expect(
        () => LoginResult.parse({'two_factor_required': true, 'ticket': 'abc'}),
        throwsA(isA<TwoFactorRequired>().having((e) => e.ticket, 'ticket', 'abc')),
      );
    });

    test('two_factor в своём профиле', () {
      final u = User.fromJson({..._user('u1'), 'two_factor': true});
      expect(u.twoFactor, isTrue);
      expect(User.fromJson(u.toJson()).twoFactor, isTrue);
      expect(User.fromJson(_user('u2')).twoFactor, isFalse);
    });

    test('код и секрет', () {
      expect(isTotpCode('123456'), isTrue);
      expect(isTotpCode('12345'), isFalse);
      expect(isTotpCode('12a456'), isFalse);
      expect(groupSecret('JBSWY3DPEHPK3PXPAB'), 'JBSW Y3DP EHPK 3PXP AB');
    });
  });

  group('ссылки и заявки: модели', () {
    test('ссылка', () {
      final l = ChatLink.fromJson({
        'code': 'A' * 22,
        'url_path': '/join/${'A' * 22}',
        'created_at': 1,
        'expires_at': null,
        'max_uses': 10,
        'uses': 10,
        'approval': true,
        'title': 'Коллеги',
        'revoked': false,
      });
      expect(l.exhausted, isTrue);
      expect(l.active, isFalse);
      expect(l.approval, isTrue);
      expect(ChatLink.fromJson({'code': 'x', 'created_at': 1, 'expires_at': 1}).expired(), isTrue);
    });

    test('чат с публичным именем', () {
      final c = Chat.fromJson({'id': 'c', 'type': 'group', 'public_name': 'team', 'join_mode': 'request'});
      expect(c.publicName, 'team');
      expect(c.joinMode, 'request');
      expect(Chat.fromJson({'id': 'c', 'type': 'group'}).joinMode, 'invite');
    });

    test('пуш join_request', () {
      Uint8List b(Object o) => Uint8List.fromList(utf8.encode(jsonEncode(o)));
      final p = PushPayload.parse(
        b({
          'type': 'join_request',
          'server': 's',
          'chat_id': 'c1',
          'message_id': '',
          'chat_title': 'Клуб',
          'sender': 'Аня',
        }),
      )!;
      expect(p.joinRequest, isTrue);
      expect(p.chatTitle, 'Клуб');
      expect(PushPayload.parse(b({'type': 'message', 'server': 's', 'chat_id': 'c1'})), isNull);
      expect(PushTarget.from({'chat': 'c1', 'open': 'requests'})!.open, 'requests');
    });
  });

  group('заявки в движке', () {
    late AppDatabase db;
    late SyncEngine engine;
    late _NoApi api;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      engine = SyncEngine(
        db: db,
        api: api = _NoApi(),
        account: const AccountInfo(
          id: 'acc',
          userId: 'me',
          username: 'me',
          domain: 'test.local',
          apiBase: 'http://x/api/v1',
          token: 't',
          deviceId: 'd',
        ),
      );
      await engine.ensureAccount();
    });

    tearDown(() async {
      await engine.dispose();
      await db.close();
    });

    test('новая заявка, решение и отказ', () async {
      final changes = <String>[];
      final joins = <JoinEvent>[];
      final s1 = engine.requestChanges.listen(changes.add);
      final s2 = engine.joinEvents.listen(joins.add);
      expect(engine.pendingRequests('c1'), isNull);

      await engine.applyEvents([
        SyncEvent(seq: 1, type: 'chat.join_request', data: {'chat_id': 'c1', 'user_id': 'u1', 'user': _user('u1')}),
        SyncEvent(seq: 2, type: 'chat.join_request', data: {'chat_id': 'c1', 'user_id': 'u2', 'user': _user('u2')}),
        // Повтор того же человека счётчик не увеличивает.
        SyncEvent(seq: 3, type: 'chat.join_request', data: {'chat_id': 'c1', 'user_id': 'u2'}),
      ]);
      expect(engine.pendingRequests('c1'), 2);

      await engine.applyEvents([
        SyncEvent(
          seq: 4,
          type: 'chat.join_request_resolved',
          data: {'chat_id': 'c1', 'user_id': 'u1', 'approved': true},
        ),
        SyncEvent(
          seq: 5,
          type: 'chat.join_request_resolved',
          data: {'chat_id': 'c1', 'user_id': 'u2', 'approved': false, 'cancelled': true},
        ),
        SyncEvent(seq: 6, type: 'chat.join_declined', data: {'chat_id': 'c2'}),
      ]);
      expect(engine.pendingRequests('c1'), 0);
      await Future<void>.delayed(Duration.zero);

      expect(changes, everyElement('c1'));
      expect(changes.length, 5);
      expect([for (final j in joins) j.kind], [JoinEventKind.request, JoinEventKind.request, JoinEventKind.declined]);
      expect(joins.first.user?.title, 'Имя u1');
      expect(joins.last.chatId, 'c2');
      await s1.cancel();
      await s2.cancel();
    });

    test('account.security: тревога с устройством; при чтении журнала с нуля — тишина', () async {
      final alerts = <SecurityEvent>[];
      final joins = <JoinEvent>[];
      final s1 = engine.securityEvents.listen(alerts.add);
      final s2 = engine.joinEvents.listen(joins.add);
      SyncEvent sec(int seq, String reason) => SyncEvent(
        seq: seq,
        type: 'account.security',
        data: {'reason': reason, 'at': 1700000000000, 'device_name': 'Pixel\u202E 8', 'platform': 'android'},
      );

      // Первый вход на устройстве: журнал с нуля — старые тревоги и заявки не всплывают.
      api.pages.add(
        SyncPage(
          events: [
            sec(1, 'two_factor_failed'),
            SyncEvent(seq: 2, type: 'chat.join_request', data: {'chat_id': 'c1', 'user_id': 'u1'}),
          ],
          nextSince: 2,
          hasMore: false,
          reset: false,
        ),
      );
      await engine.catchUp();
      await Future<void>.delayed(Duration.zero);
      expect(alerts, isEmpty);
      expect(joins, isEmpty);
      expect(engine.pendingRequests('c1'), 1); // счётчик при этом верный

      await engine.applyEvents([sec(3, 'two_factor_failed'), sec(4, 'two_factor_disabled_by_admin')]);
      await Future<void>.delayed(Duration.zero);
      expect([for (final a in alerts) a.reason], ['two_factor_failed', 'two_factor_disabled_by_admin']);
      expect(alerts.first.title, 'Кто-то ввёл ваш пароль, но не прошёл проверку кодом');
      expect(alerts.first.deviceName, 'Pixel 8'); // без символов смены направления
      expect(alerts.first.advice, contains('«Pixel 8»'));
      expect(alerts.last.title, 'Администратор сервера выключил вам двухфакторную защиту');
      await s1.cancel();
      await s2.cancel();
    });

    test('список с сервера заменяет счётчик; тот же список — без сигнала', () async {
      final changes = <String>[];
      final sub = engine.requestChanges.listen(changes.add);
      engine.setPendingRequests('c1', ['a', 'b', 'c']);
      expect(engine.pendingRequests('c1'), 3);
      engine.setPendingRequests('c1', ['c', 'b', 'a']);
      engine.setPendingRequests('c1', ['a']);
      await Future<void>.delayed(Duration.zero);
      expect(changes.length, 2);
      expect(engine.pendingRequests('c1'), 1);
      await sub.cancel();
    });
  });

  group('ошибки 2FA', () {
    test('неверный код и сгоревший билет — не разлогин', () {
      expect(ApiException(401, 'invalid_code', 'Неверный код').isUnauthorized, isFalse);
      expect(ApiException(401, 'ticket_invalid', '').isUnauthorized, isFalse);
      expect(ApiException(401, 'wrong_password', '').isUnauthorized, isFalse);
      expect(ApiException(401, 'unauthorized', '').isUnauthorized, isTrue);
    });

    test('тексты ошибок', () {
      expect(twoFactorErrorText(ApiException(401, 'invalid_code', 'x')), 'Неверный код');
      expect(
        twoFactorErrorText(ApiException(401, 'invalid_code', 'x'), recovery: true),
        'Неверный или уже использованный код',
      );
      expect(
        twoFactorErrorText(ApiException(429, 'rate_limited', 'x', retryAfter: const Duration(seconds: 90))),
        'Слишком много попыток. Попробуйте через 2 мин.',
      );
      expect(
        twoFactorErrorText(ApiException(400, 'two_factor_not_setup', 'Сначала получите новый секрет')),
        'Сначала получите новый секрет',
      );
      expect(waitLabel(const Duration(seconds: 45)), '45 с');
      expect(waitLabel(const Duration(minutes: 65)), '1 ч 5 мин');
    });

    test('API: вход вторым шагом, 401 invalid_code — ApiException, а не выход', () async {
      final server = _Server({
        'POST /auth/login/2fa': (o) => switch ((o.data as Map)['code']) {
          '123456' => {'session_token': 's', 'device_id': 'd', 'user': _user('u1')},
          '999999' => const _Fail(429, 'rate_limited', 'Слишком много попыток', 30),
          _ => const _Fail(401, 'invalid_code', 'Неверный код'),
        },
      });
      final api = _api(server);
      final ok = await api.loginTwoFactor('tk', '123456');
      expect(ok.token, 's');
      await expectLater(
        api.loginTwoFactor('tk', '000000'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'invalid_code')
              .having((e) => e.isUnauthorized, 'logout', false),
        ),
      );
      await expectLater(
        api.loginTwoFactor('tk', '999999'),
        throwsA(isA<ApiException>().having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 30))),
      );
      expect(server.requests.first.data, {'ticket': 'tk', 'code': '123456'});
    });

    test('API: включение с паролем и выходом на остальных устройствах', () async {
      final server = _Server({
        'POST /me/2fa/enable': (o) => {'recovery_codes': List.generate(10, (i) => 'AAAAA-0000$i')},
      });
      final codes = await _api(server).enableTwoFactor('123456', password: 'secret', logoutOthers: false);
      expect(codes, hasLength(10));
      expect(server.requests.single.data, {'code': '123456', 'password': 'secret', 'logout_others': false});
    });

    test('API: баны и заявки — голые массивы, бан — ?ban=1', () async {
      final server = _Server({
        'GET /chats/c1/bans': (o) => [
          {'user': _user('u1'), 'banned_by': 'me', 'created_at': 1700000000000},
        ],
        'DELETE /chats/c1/members/u1': (o) => null,
        'DELETE /chats/c1/bans/u1': (o) => null,
        'GET /chats/c1/requests': (o) => [
          {'user': _user('u2'), 'created_at': 1, 'via': 'link', 'link_code': 'abc'},
        ],
      });
      final api = _api(server);
      final bans = await api.chatBans('c1', limit: 20);
      expect(bans.single.user.id, 'u1');
      expect(bans.single.bannedBy, 'me');
      expect(server.requests.last.queryParameters, {'limit': 20});
      await api.chatBans('c1', limit: 20, after: bans.single);
      expect(server.requests.last.queryParameters, {'limit': 20, 'before': 1700000000000, 'before_user': 'u1'});
      await api.banMember('c1', 'u1');
      expect(server.requests.last.queryParameters, {'ban': 1});
      await api.unbanMember('c1', 'u1');
      final reqs = await api.joinRequests('c1');
      expect(reqs.single.via, 'link');
      expect(server.calls, [
        'GET /api/v1/chats/c1/bans',
        'GET /api/v1/chats/c1/bans',
        'DELETE /api/v1/chats/c1/members/u1',
        'DELETE /api/v1/chats/c1/bans/u1',
        'GET /api/v1/chats/c1/requests',
      ]);
    });

    test('API: заявки и ссылки догружаются страницами по составному курсору', () async {
      Map<String, dynamic> req(int i) => {'user': _user('u$i'), 'created_at': i, 'via': 'public'};
      Map<String, dynamic> link(int i) => {'code': 'c$i', 'created_at': 1000 - i};
      final server = _Server({
        'GET /chats/c1/requests': (o) =>
            o.queryParameters['after'] == null ? [for (var i = 0; i < 500; i++) req(i)] : [req(500), req(501)],
        'GET /chats/c1/links': (o) =>
            o.queryParameters['before'] == null ? [for (var i = 0; i < 500; i++) link(i)] : [link(500)],
      });
      final api = _api(server);
      expect(await api.joinRequests('c1'), hasLength(502));
      expect(server.requests.last.queryParameters, {'limit': 500, 'after': 499, 'after_user': 'u499'});
      expect(await api.chatLinks('c1'), hasLength(501));
      expect(server.requests.last.queryParameters, {'limit': 500, 'before': 501, 'before_code': 'c499'});
    });

    test('пуш security', () {
      Uint8List b(Object o) => Uint8List.fromList(utf8.encode(jsonEncode(o)));
      final p = PushPayload.parse(
        b({
          'type': 'security',
          'server': 's',
          'chat_id': '',
          'message_id': '',
          'to': 'u1',
          'text': 'Кто-то ввёл ваш пароль, но не прошёл проверку кодом',
        }),
      )!;
      expect(p.security, isTrue);
      expect(p.text, startsWith('Кто-то ввёл'));
      // Без чата пуш сообщения по-прежнему мусор.
      expect(PushPayload.parse(b({'type': 'message', 'server': 's', 'chat_id': '', 'message_id': 'm'})), isNull);
    });
  });

  group('шаг кода при входе', () {
    Future<({List<String> codes, List<String> expired})> pump(
      WidgetTester tester,
      Future<void> Function(String code) submit,
    ) async {
      final codes = <String>[], expired = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TwoFactorLoginStep(
              username: 'alice',
              onSubmit: (c) {
                codes.add(c);
                return submit(c);
              },
              onBack: () {},
              onExpired: expired.add,
            ),
          ),
        ),
      );
      return (codes: codes, expired: expired);
    }

    testWidgets('экран входа: пароль → код; неверный код — на шаге; сгоревший билет — к паролю', (tester) async {
      final sessions = _TwoFactorSessions();
      final server = ServerInfo(
        server: 'example.org',
        api: 'https://chat.example.org/api/v1',
        version: '1',
        registration: 'invite_only',
        maxFileMb: 100,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionsProvider.overrideWith(() => sessions)],
          child: MaterialApp(home: LoginScreen(server: server)),
        ),
      );
      await tester.enterText(find.byType(TextField).at(0), 'alice');
      await tester.enterText(find.byType(TextField).at(1), 'secret-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Войти'));
      await tester.pumpAndSettle();
      expect(find.text('Код подтверждения'), findsOneWidget);
      expect(find.text('Регистрация'), findsNothing);

      await tester.enterText(find.byType(TextField), '111111');
      await tester.pumpAndSettle();
      expect(find.text('Неверный код'), findsOneWidget);
      expect(find.text('Код подтверждения'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '000000');
      await tester.pumpAndSettle();
      expect(sessions.tickets, ['tk1', 'tk1']);
      expect(find.text('Код подтверждения'), findsNothing);
      expect(find.textContaining('Время на ввод кода вышло'), findsOneWidget);
      // Пароль после выдачи билета не хранится — вводить заново.
      final password = tester.widgetList<TextField>(find.byType(TextField)).elementAt(1);
      expect(password.controller!.text, isEmpty);
    });

    testWidgets('шесть цифр уходят сами; неверный код — остаёмся на шаге', (tester) async {
      final r = await pump(tester, (c) async => throw ApiException(401, 'invalid_code', 'Неверный код'));
      expect(find.textContaining('@alice'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(r.codes, ['123456']);
      expect(find.text('Неверный код'), findsOneWidget);
      expect(r.expired, isEmpty);
      // Поле очищено для нового кода.
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    });

    testWidgets('код восстановления — кнопкой', (tester) async {
      final r = await pump(tester, (c) async {});
      await tester.tap(find.text('Использовать код восстановления'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'abcde-12345');
      await tester.pump();
      expect(r.codes, isEmpty);
      await tester.tap(find.text('Войти'));
      await tester.pumpAndSettle();
      expect(r.codes, ['ABCDE-12345']);
    });

    testWidgets('сгоревший билет — назад к паролю', (tester) async {
      final r = await pump(tester, (c) async => throw ApiException(401, 'ticket_invalid', ''));
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(r.expired.single, contains('Введите пароль ещё раз'));
    });

    testWidgets('429 — обратный отсчёт, кнопка выключена', (tester) async {
      final r = await pump(
        tester,
        (c) async => throw ApiException(429, 'rate_limited', 'Подождите', retryAfter: const Duration(seconds: 3)),
      );
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Попробуйте через 3 с'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle(); // ошибка под полем гаснет с анимацией
      expect(find.textContaining('Попробуйте через'), findsNothing);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
      expect(r.codes, ['123456']);
    });
  });

  group('экраны', () {
    setUpAll(() => initializeDateFormatting('ru'));

    testWidgets('включение 2FA: QR, пароль и код, коды восстановления', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = _Server({
        'POST /me/2fa/setup': (o) => {
          'secret': 'JBSWY3DPEHPK3PXP',
          'otpauth_uri': 'otpauth://totp/Burrow:me@example.org?secret=JBSWY3DPEHPK3PXP&issuer=Burrow',
        },
        'POST /me/2fa/enable': (o) => (o.data as Map)['password'] == 'right'
            ? {'recovery_codes': List.generate(10, (i) => 'ABCDE-1234$i')}
            : const _Fail(401, 'wrong_password', 'Текущий пароль неверный'),
        'GET /me': (o) => _user('me'),
      });
      await tester.pumpWidget(
        _app(
          _api(server),
          const TwoFactorScreen(),
          overrides: [meProvider.overrideWith((ref) => Stream.value(User.fromJson(_user('me'))))],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Выключена'), findsOneWidget);
      await tester.tap(find.text('Включить'));
      await tester.pumpAndSettle();
      expect(find.text('JBSW Y3DP EHPK 3PXP'), findsOneWidget);
      expect(find.text('Выйти на остальных устройствах'), findsOneWidget);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'wrong');
      await tester.enterText(fields.at(1), '123456');
      await tester.pumpAndSettle();
      expect(find.text('Неверный пароль'), findsOneWidget);
      expect(find.text('ABCDE-12340'), findsNothing);
      expect((server.requests.last.data as Map)['logout_others'], isTrue);

      // Код остался в поле — исправили пароль и нажали «Включить».
      await tester.enterText(fields.at(0), 'right');
      await tester.tap(find.widgetWithText(FilledButton, 'Включить'));
      await tester.pumpAndSettle();
      expect(find.text('ABCDE-12340'), findsOneWidget);
      expect(find.text('ABCDE-12349'), findsOneWidget);
      // Пока не отметили, что сохранили, — не уйти.
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Готово')).onPressed, isNull);
      await tester.tap(find.text('Я сохранил коды'));
      await tester.pump();
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Готово')).onPressed, isNotNull);
    });

    testWidgets('заблокированные: список и разблокировка с подтверждением', (tester) async {
      final server = _Server({
        'GET /chats/c1/bans': (o) => [
          {'user': _user('u1'), 'banned_by': 'me', 'created_at': DateTime(2026, 3, 5).millisecondsSinceEpoch},
          {'user': _user('u2'), 'banned_by': 'x', 'created_at': DateTime(2026, 3, 4).millisecondsSinceEpoch},
        ],
        'DELETE /chats/c1/bans/u1': (o) => null,
      });
      await tester.pumpWidget(
        _app(
          _api(server),
          const ChatBansScreen(chatId: 'c1'),
          overrides: [
            memberNamesProvider.overrideWith((ref, id) => {'me': 'Я сам'}),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Имя u1'), findsOneWidget);
      expect(find.textContaining('заблокировали вы'), findsOneWidget);
      expect(find.textContaining('5 мар'), findsOneWidget);

      await tester.tap(find.byTooltip('Разблокировать').first);
      await tester.pumpAndSettle();
      expect(find.text('Разблокировать?'), findsOneWidget);
      expect(find.textContaining('Имя u1 снова сможет'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Разблокировать'));
      await tester.pumpAndSettle();
      expect(server.calls.last, 'DELETE /api/v1/chats/c1/bans/u1');
      expect(find.text('Имя u1'), findsNothing);
      expect(find.text('Имя u2'), findsOneWidget);
    });

    testWidgets('заблокированных нет', (tester) async {
      final server = _Server({'GET /chats/c1/bans': (o) => <Object>[]});
      await tester.pumpWidget(
        _app(
          _api(server),
          const ChatBansScreen(chatId: 'c1'),
          overrides: [memberNamesProvider.overrideWith((ref, id) => const {})],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Никто не заблокирован'), findsOneWidget);
    });

    testWidgets('заявки: одобрить и отклонить', (tester) async {
      final pending = {'u1', 'u2'};
      final server = _Server({
        'GET /chats/c1/requests': (o) => [
          for (final id in pending) {'user': _user(id), 'created_at': 1700000000000, 'via': 'public'},
        ],
        'POST /chats/c1/requests/u1/approve': (o) => null,
        'POST /chats/c1/requests/u2/decline': (o) => null,
      });
      await tester.pumpWidget(
        _app(
          _api(server),
          const JoinRequestsScreen(chatId: 'c1'),
          overrides: [membersProvider.overrideWith((ref, id) => Stream.value(const {}))],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Имя u1'), findsOneWidget);
      expect(find.text('Имя u2'), findsOneWidget);

      await tester.tap(find.byTooltip('Принять').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Отклонить').first);
      await tester.pumpAndSettle();
      expect(
        server.calls,
        containsAll(['POST /api/v1/chats/c1/requests/u1/approve', 'POST /api/v1/chats/c1/requests/u2/decline']),
      );
      expect(find.text('Заявок нет'), findsOneWidget);
    });

    testWidgets('тип чата: занятое имя', (tester) async {
      final server = _Server({
        'GET /chats/c1': (o) => {'id': 'c1', 'type': 'group', 'title': 'Клуб', 'join_mode': 'invite'},
        'PATCH /chats/c1': (o) => const _Fail(409, 'public_name_taken', 'Это публичное имя уже занято'),
      });
      await tester.pumpWidget(_app(_api(server), const ChatAccessScreen(chatId: 'c1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Публичный'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'club_team');
      await tester.pump();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(server.requests.last.data, {'public_name': 'club_team', 'join_mode': 'open'});
      expect(find.text('Имя занято — попробуйте другое'), findsOneWidget);
      expect(
        chatAccessLabel(Chat.fromJson({'id': 'c', 'type': 'group', 'public_name': 'x', 'join_mode': 'invite'})),
        'Публичный, вступление по приглашениям',
      );
    });
  });
}
