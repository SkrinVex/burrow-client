import 'dart:async';

import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/links/social_links.dart';
import 'package:burrow/features/profile/social_links.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _VerifyServer extends Interceptor {
  _VerifyServer({this.hasVerifyFeature = true});

  final bool hasVerifyFeature;
  int verifyCalls = 0;
  final completers = <Completer<List<Map<String, dynamic>>>>[];
  bool asyncMode = false;

  @override
  void onRequest(RequestOptions o, RequestInterceptorHandler h) {
    if (o.uri.path == '/.well-known/burrow') {
      h.resolve(
        Response(
          requestOptions: o,
          statusCode: 200,
          data: {
            'server': 'test.local',
            'api': 'http://test.local/api/v1',
            'features': [ServerFeatures.profileLinks, if (hasVerifyFeature) ServerFeatures.profileLinksVerify],
          },
        ),
      );
      return;
    }
    final path = o.uri.path.replaceFirst('/api/v1', '');
    if (o.method == 'POST' && path == '/me/links/verify') {
      verifyCalls++;
      final raw = (o.data as Map<String, dynamic>)['links'] as List;
      if (asyncMode) {
        final c = Completer<List<Map<String, dynamic>>>();
        completers.add(c);
        c.future.then((results) {
          h.resolve(Response(requestOptions: o, statusCode: 200, data: {'results': results}));
        });
        return;
      }
      final results = [
        for (final item in raw)
          {
            'kind': (item as Map)['kind'],
            'value': item['value'],
            'status': item['value'] == 'missing_user'
                ? 'not_found'
                : (item['value'] == 'discord_user' ? 'unverifiable' : 'exists'),
            'reason': item['value'] == 'missing_user' ? 'Профиль не найден' : '',
          },
      ];
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {'results': results}));
      return;
    }
    h.reject(DioException(requestOptions: o));
  }
}

void main() {
  test('LinkVerifyResult.fromJson корректно разбирает статусы exists, not_found и unverifiable', () {
    final e = LinkVerifyResult.fromJson({'kind': 'github', 'value': 'octocat', 'status': 'exists'});
    final n = LinkVerifyResult.fromJson({
      'kind': 'github',
      'value': 'nobody',
      'status': 'not_found',
      'reason': 'Не существует',
    });
    final u = LinkVerifyResult.fromJson({'kind': 'discord', 'value': 'user'});

    expect(e.exists, isTrue);
    expect(n.notFound, isTrue);
    expect(n.reason, 'Не существует');
    expect(u.unverifiable, isTrue);
  });

  test('ApiClient.verifyProfileLinks уважает флаг profile_links_verify', () async {
    final offSrv = _VerifyServer(hasVerifyFeature: false);
    final offDio = Dio(BaseOptions(baseUrl: 'http://off.local/api/v1'))..interceptors.add(offSrv);
    final offApi = ApiClient(apiBase: 'http://off.local/api/v1', dio: offDio);

    final offRes = await offApi.verifyProfileLinks(const [ProfileLink('github', 'alice')]);
    expect(offRes.single.unverifiable, isTrue);
    expect(offSrv.verifyCalls, 0);

    final onSrv = _VerifyServer(hasVerifyFeature: true);
    final onDio = Dio(BaseOptions(baseUrl: 'http://on.local/api/v1'))..interceptors.add(onSrv);
    final onApi = ApiClient(apiBase: 'http://on.local/api/v1', dio: onDio);

    final onRes = await onApi.verifyProfileLinks(const [
      ProfileLink('github', 'alice'),
      ProfileLink('github', 'missing_user'),
    ]);
    expect(onRes[0].exists, isTrue);
    expect(onRes[1].notFound, isTrue);
    expect(onSrv.verifyCalls, 1);
  });

  testWidgets('SocialLinksEditor проверяет ссылки, помечает not_found и отбрасывает устаревшие ответы', (t) async {
    final srv = _VerifyServer(hasVerifyFeature: true);
    final dio = Dio(BaseOptions(baseUrl: 'http://verify.local/api/v1'))..interceptors.add(srv);
    final api = ApiClient(apiBase: 'http://verify.local/api/v1', dio: dio);
    final key = GlobalKey<SocialLinksEditorState>();

    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SocialLinksEditor(
              key: key,
              initial: const [
                ProfileLink('github', 'real_user'),
                ProfileLink('github', 'missing_user'),
                ProfileLink('discord', 'discord_user'),
              ],
              api: api,
              verifySupported: true,
            ),
          ),
        ),
      ),
    );

    await t.tap(find.text('Проверить'));
    await t.pumpAndSettle();

    expect(srv.verifyCalls, 1);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.help_outline_rounded), findsOneWidget);
    expect(find.text('Профиль не найден'), findsOneWidget);
    expect(key.currentState!.hasNotFound, isTrue);

    // Автоматическая debounce-проверка и защита от устаревшего ответа.
    srv.asyncMode = true;
    final fields = find.byType(TextField);
    await t.enterText(fields.at(1), 'first_name');
    await t.pump(const Duration(milliseconds: 750));
    expect(srv.completers.length, 1);

    await t.enterText(fields.at(1), 'second_name');
    await t.pump(const Duration(milliseconds: 750));
    expect(srv.completers.length, 2);

    // Прилетает старый ответ на first_name с not_found — игнорируется.
    srv.completers[0].complete([
      {'kind': 'github', 'value': 'first_name', 'status': 'not_found', 'reason': 'Старый ответ'},
    ]);
    await t.pump();
    expect(find.text('Старый ответ'), findsNothing);

    // Прилетает актуальный ответ на second_name.
    srv.completers[1].complete([
      {'kind': 'github', 'value': 'second_name', 'status': 'exists', 'reason': ''},
    ]);
    await t.pumpAndSettle();
    expect(key.currentState!.hasNotFound, isFalse);
  });

  testWidgets('SocialLinksEditor скрывает кнопку проверки при verifySupported: false', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: const Scaffold(
          body: SocialLinksEditor(initial: [ProfileLink('github', 'alice')], verifySupported: false),
        ),
      ),
    );
    expect(find.text('Проверить'), findsNothing);
  });

  test('validateSocial: паритет с сервером для vk.ru, www. и m.', () {
    expect(validateSocial('vk', 'https://vk.ru/durov'), isNull);
    expect(validateSocial('vk', 'https://m.vk.ru/durov'), isNull);
    expect(validateSocial('vk', 'https://www.vk.ru/durov'), isNull);
    expect(validateSocial('vk', 'https://www.m.vk.com/durov'), isNull);
    expect(validateSocial('vk', 'https://evil.vk.ru/durov'), isNotNull);
  });

  testWidgets('SocialLinksEditor показывает сообщение при rate_limited (429)', (t) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.endsWith('/.well-known/burrow')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'features': [ServerFeatures.profileLinksVerify],
                },
              ),
            );
            return;
          }
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: options,
                statusCode: 429,
                data: {
                  'error': {'code': 'rate_limited', 'message': 'Слишком много проверок'},
                },
              ),
            ),
          );
        },
      ),
    );
    final api = ApiClient(apiBase: 'http://rate-limit.test/api/v1', token: 'tok', dio: dio);
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: SocialLinksEditor(initial: const [ProfileLink('github', 'alice')], api: api, verifySupported: true),
        ),
      ),
    );
    await t.tap(find.text('Проверить'));
    await t.pumpAndSettle();
    expect(find.text('Слишком много проверок'), findsOneWidget);
  });

  test('validateSocial: отклоняет TLD короче 2 символов, "..", спецсимволы и dot-сегменты', () {
    expect(validateSocial('site', 'https://a.c/path'), isNotNull);
    expect(validateSocial('site', 'https://a.co/path'), isNull);
    expect(validateSocial('site', 'https://example.com/{bad}'), isNotNull);
    expect(validateSocial('site', 'https://example.com/a|b'), isNotNull);
    expect(validateSocial('site', 'https://example.com/a^b'), isNotNull);
    expect(validateSocial('site', 'https://example.com/a/../b'), isNotNull);
    expect(validateSocial('site', 'https://example.com/a/.'), isNotNull);
    expect(validateSocial('github', 'al..ice'), isNotNull);
    expect(validateSocial('github', '.'), isNotNull);
    expect(validateSocial('github', '@.'), isNotNull);
    expect(validateSocial('github', 'alice-dev'), isNull);
  });
}
