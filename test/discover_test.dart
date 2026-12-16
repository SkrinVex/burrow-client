import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/app_version.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Отвечает на любой запрос заданным телом.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.body, {this.contentType = 'application/json'});

  final String body;
  final String contentType;
  Uri? asked;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _, Future<void>? _) async {
    asked = o.uri;
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(_Adapter a) => Dio()..httpClientAdapter = a;

String _wk(String server, String api) => jsonEncode({'server': server, 'api': api, 'version': '0.1'});

Future<String> _code(Future<Object?> f) async {
  try {
    await f;
    return 'ok';
  } on ApiException catch (e) {
    return e.code;
  }
}

void main() {
  test('домен без схемы → https и /.well-known/burrow', () async {
    final a = _Adapter(_wk('nora.su', 'https://nora.su/api/v1'));
    final info = await ApiClient.discover('nora.su', dio: _dio(a));
    expect(a.asked.toString(), 'https://nora.su/.well-known/burrow');
    expect(info.api, 'https://nora.su/api/v1');
  });

  test('API на поддомене — можно', () async {
    final a = _Adapter(_wk('nora.su', 'https://api.nora.su/v1'));
    expect((await ApiClient.discover('nora.su', dio: _dio(a))).api, 'https://api.nora.su/v1');
  });

  test('короткий домен адресов: вводят burrow.nyxora.top, адреса @имя:nyxora.top', () async {
    final a = _Adapter(_wk('nyxora.top', 'https://burrow.nyxora.top/api/v1'));
    final info = await ApiClient.discover('burrow.nyxora.top', dio: _dio(a));
    expect(info.server, 'nyxora.top');
    final b = _Adapter(_wk('nyxora.top', 'https://burrow.nyxora.top/api/v1'));
    expect((await ApiClient.discover('nyxora.top', dio: _dio(b))).api, 'https://burrow.nyxora.top/api/v1');
    final tld = _Adapter(_wk('top', 'https://burrow.nyxora.top/api/v1'));
    expect(await _code(ApiClient.discover('burrow.nyxora.top', dio: _dio(tld))), 'server_mismatch');
  });

  test('подменённый ответ: другой сервер, чужой хост API, http — отказ', () async {
    for (final body in [
      _wk('evil.example', 'https://evil.example/api/v1'),
      _wk('nora.su', 'https://evil.example/api/v1'),
      _wk('nora.su', 'https://evilnora.su/api/v1'),
      _wk('nora.su', 'http://nora.su/api/v1'),
      _wk('nora.su', 'https://user@nora.su/api/v1'),
    ]) {
      expect(await _code(ApiClient.discover('nora.su', dio: _dio(_Adapter(body)))), 'server_mismatch', reason: body);
    }
  });

  test('не Burrow по адресу — понятная ошибка, а не падение', () async {
    final html = _Adapter('<html></html>', contentType: 'text/html');
    expect(await _code(ApiClient.discover('nora.su', dio: _dio(html))), 'not_burrow');
    final junk = _Adapter('{"server": 5}');
    expect(await _code(ApiClient.discover('nora.su', dio: _dio(junk))), 'not_burrow');
  });

  test('http, введённый явно, — режим разработки: API на том же адресе', () async {
    final a = _Adapter(_wk('nora.su', 'https://nora.su/api/v1'));
    final info = await ApiClient.discover('http://127.0.0.1:8080', dio: _dio(a));
    expect(info.api, 'http://127.0.0.1:8080/api/v1');
  });

  test('локальные адреса', () {
    for (final h in ['localhost', '127.0.0.1', '10.0.0.5', '172.20.1.1', '192.168.1.2', '[::1]', 'pi.local']) {
      expect(ApiClient.isLocalHost(h), isTrue, reason: h);
    }
    for (final h in ['nora.su', '8.8.8.8', '172.32.0.1', '[2a00::1]']) {
      expect(ApiClient.isLocalHost(h), isFalse, reason: h);
    }
  });

  test('сервер требует версию новее — понятная ошибка и ссылка ещё до входа', () async {
    String wk(Map<String, Object> client) =>
        jsonEncode({'server': 'nora.su', 'api': 'https://nora.su/api/v1', 'client': client});
    const mine = AppVersion(0, 1, 54);
    try {
      await ApiClient.discover(
        'nora.su',
        dio: _dio(
          _Adapter(wk({'min_version': '0.1.60', 'download_url': 'https://nora.su/get', 'direct_updates': false})),
        ),
        mine: mine,
      );
      fail('должна быть ошибка');
    } on ClientOutdatedException catch (e) {
      expect(e.code, 'client_outdated');
      expect(e.minVersion, '0.1.60');
      expect(e.directUpdates, isFalse);
      expect(e.message, contains('0.1.60'));
      expect(e.message, contains('0.1.54'));
      expect(e.downloadUrl, 'https://nora.su/get');
    }
    // Порог не выше нашей версии и только «последняя версия» — входить можно.
    final ok = await ApiClient.discover(
      'nora.su',
      dio: _dio(_Adapter(wk({'min_version': '0.1.54', 'latest_version': '0.2.0'}))),
      mine: mine,
    );
    expect(ok.latestClientVersion, '0.2.0');
    // Сборка разработчика проходит всегда.
    expect((await ApiClient.discover('nora.su', dio: _dio(_Adapter(wk({'min_version': '9.9.9'}))))).server, 'nora.su');
  });
}
