import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/app_version.dart';
import 'package:burrow/core/sync/sync_engine.dart' show AccountInfo;
import 'package:burrow/features/update/update_required.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Сервер с порогом версии: пока [outdated], на всё отвечает 426.
class _Server implements HttpClientAdapter {
  bool outdated = true;
  final headers = <String, Object?>{};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _, Future<void>? _) async {
    headers.addAll(o.headers);
    final json = {
      Headers.contentTypeHeader: ['application/json'],
    };
    if (outdated) {
      return ResponseBody.fromString(
        jsonEncode({
          'error': {
            'code': 'client_outdated',
            'message': 'Приложение устарело',
            'min_version': '0.1.60',
            'direct_updates': false,
            'download_url': 'https://example.org/get',
          },
        }),
        426,
        headers: json,
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'id': 'u1', 'username': 'bob', 'address': '@bob:example.org', 'display_name': 'Боб'}),
      200,
      headers: json,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('версии сравниваются по числам, а не по строкам', () {
    final v = AppVersion.tryParse('0.1.9')!;
    expect(v < AppVersion.tryParse('0.1.10')!, isTrue);
    expect(AppVersion.tryParse('0.2.0')! < AppVersion.tryParse('0.1.99')!, isFalse);
    expect(AppVersion.tryParse('0.1.54'), const AppVersion(0, 1, 54));
    for (final bad in ['', 'dev', '0.1-dev', '1.2', '1.2.3.4', 'v1.2.3', '1.2.x']) {
      expect(AppVersion.tryParse(bad), isNull, reason: bad);
    }
  });

  test('olderThan: сборка разработчика и пустой порог никогда не устаревают', () {
    const mine = AppVersion(0, 1, 54);
    expect(olderThan('0.1.60', mine: mine), isTrue);
    expect(olderThan('0.1.54', mine: mine), isFalse);
    expect(olderThan('0.1.3', mine: mine), isFalse);
    expect(olderThan(null, mine: mine), isFalse);
    expect(olderThan('мусор', mine: mine), isFalse);
    // В тестах версия не передана — это сборка разработчика.
    expect(currentVersion, isNull);
    expect(olderThan('99.0.0'), isFalse);
    expect(clientHeader, endsWith('/dev'));
  });

  test('ссылка на скачивание — только http(s)', () {
    expect(OutdatedInfo.fromError({'min_version': '1.0.0', 'download_url': 'https://x.org/a'}).url, 'https://x.org/a');
    // http — только в локальной сети: по открытой сети файл подменили бы в пути.
    expect(OutdatedInfo.fromError({'download_url': 'http://192.168.1.5/app.apk'}).url, 'http://192.168.1.5/app.apk');
    for (final bad in [
      'intent://x',
      'file:///etc/passwd',
      'javascript:alert(1)',
      'https://',
      'http://evil.org/a.apk',
    ]) {
      expect(OutdatedInfo.fromError({'download_url': bad}).url, defaultDownloadUrl, reason: bad);
    }
  });

  test('раздел client в /.well-known/burrow', () {
    final wk = {
      'server': 'example.org',
      'api': 'https://example.org/api/v1',
      'features': ['chat_links'],
      'client': {'min_version': '0.1.50', 'latest_version': '0.1.60', 'download_url': 'https://example.org/get'},
    };
    final info = ServerInfo.fromJson(wk);
    expect(info.minClientVersion, '0.1.50');
    expect(info.latestClientVersion, '0.1.60');
    expect(info.downloadUrl, 'https://example.org/get');
    final f = ServerFeatures.fromWellKnown(jsonEncode(wk));
    expect(f.has('chat_links'), isTrue);
    expect(f.latestClientVersion, '0.1.60');
    // Старый сервер без раздела — ничего не требует.
    final old = ServerInfo.fromJson({'server': 'example.org', 'api': 'https://example.org/api/v1'});
    expect(old.minClientVersion, isNull);
    expect(old.directUpdates, isTrue);
    expect(f.directUpdates, isTrue);
    expect(OutdatedInfo.fromError({}).directUpdates, isTrue);
    final disabled = {
      ...wk,
      'client': {'direct_updates': false},
    };
    expect(ServerInfo.fromJson(disabled).directUpdates, isFalse);
    expect(ServerFeatures.fromWellKnown(disabled).directUpdates, isFalse);
    expect(ServerFeatures.fromWellKnown({'features': <String>[]}).latestClientVersion, isNull);
  });

  test('426 client_outdated запоминается для сервера, успешный ответ снимает отказ', () async {
    const base = 'https://example.org/api/v1';
    final server = _Server();
    final dio = Dio(BaseOptions(baseUrl: base, headers: {clientHeaderName: clientHeader}))..httpClientAdapter = server;
    final api = ApiClient(apiBase: base, dio: dio);

    await expectLater(api.me(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'client_outdated')));
    expect(server.headers[clientHeaderName], clientHeader);
    final info = ClientOutdated.of(base)!;
    expect(info.minVersion, '0.1.60');
    expect(info.url, 'https://example.org/get');
    expect(info.directUpdates, isFalse);
    // Другой сервер этот отказ не касается.
    expect(ClientOutdated.of('https://other.org/api/v1'), isNull);

    // Выход и /about сервер пускает при любой версии — их успех отказ не снимает.
    server.outdated = false;
    await api.logout();
    expect(ClientOutdated.of(base), isNotNull);
    expect((await api.me()).username, 'bob');
    expect(ClientOutdated.of(base), isNull);
  });

  testWidgets('экран обновления: версия, сервер, кнопки, другие аккаунты', (t) async {
    const acc = AccountInfo(
      id: 'a',
      userId: 'u',
      username: 'alice',
      domain: 'example.org',
      apiBase: 'https://example.org/api/v1',
      token: 't',
      deviceId: 'd',
    );
    const other = AccountInfo(
      id: 'b',
      userId: 'u2',
      username: 'bob',
      domain: 'other.org',
      apiBase: 'https://other.org/api/v1',
      token: 't',
      deviceId: 'd',
    );
    await t.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: UpdateRequiredScreen(
            account: acc,
            info: OutdatedInfo(minVersion: '0.1.60'),
            others: [other],
          ),
        ),
      ),
    );
    expect(find.text('Нужно обновить приложение'), findsOneWidget);
    expect(find.text('Сервер example.org работает с Burrow 0.1.60 и новее.'), findsOneWidget);
    expect(find.textContaining('У вас $appVersion'), findsOneWidget);
    expect(find.text('Страница последнего релиза'), findsOneWidget);
    expect(find.text('Проверить снова'), findsOneWidget);
    expect(find.text('@bob:other.org'), findsOneWidget);
  });
}
