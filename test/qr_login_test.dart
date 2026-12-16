import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/auth/qr_login.dart';
import 'package:burrow/features/auth/qr_login_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

const base = 'https://test.local/api/v1';
final server = ServerInfo.fromJson({
  'server': 'test.local',
  'api': base,
  'features': ['qr_login'],
});
final challenge = LoginChallenge.fromJson({'scan': 's' * 43, 'poll': 'p' * 43, 'check': '123456', 'ttl': 120});

class _Api extends ApiClient {
  _Api() : super(apiBase: base);
  int polls = 0, cancels = 0;
  @override
  Future<LoginChallenge> startQR(String platform) async => challenge;
  @override
  Future<LoginResult?> pollQR(LoginChallenge qr) async {
    polls++;
    if (polls < 2) return null;
    throw const TwoFactorRequired('ticket');
  }

  @override
  Future<void> cancelQR(LoginChallenge qr) async {
    cancels++;
  }
}

void main() {
  test('Код не раскрывает секрет входа, связывается с доменом и конкретным HTTPS API', () {
    expect(server.qrLogin, isTrue);
    expect(ServerInfo.fromJson({'server': 'test.local', 'api': base}).qrLogin, isFalse);
    final raw = challenge.encode(server.server, server.api);
    expect(raw, isNot(contains(challenge.proof()['poll']!)));
    expect(raw, isNot(contains('123456')));
    expect(qrLoginScan(raw, server.server, '$base/'), challenge.scan);
    expect(qrLoginScan(raw, 'other', base), isNull);
    expect(qrLoginScan(raw, server.server, '$base/other'), isNull);
    expect(qrLoginScan(raw, server.server, 'http://test.local/api/v1'), isNull);
    expect(qrLoginScan('$raw:extra', server.server, base), isNull);
  });
  Future<void> open(WidgetTester t, _Api api, ValueChanged<Object?> result) async {
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result(
                  await showDialog<Object>(
                    context: context,
                    builder: (_) => QrLoginDialog(server: server, api: api),
                  ),
                );
              },
              child: const Text('QR'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('QR'));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);
  }

  testWidgets('Без подтверждения не входим, после подтверждения переходим к 2FA', (t) async {
    final api = _Api();
    Object? result;
    await open(t, api, (r) => result = r);
    await t.pump(const Duration(seconds: 2));
    expect(api.polls, 1);
    expect(result, isNull);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect((result as TwoFactorRequired).ticket, 'ticket');
    expect(api.cancels, 0);
  });
  testWidgets('Отмена отзывает код и останавливает опрос', (t) async {
    final api = _Api();
    await open(t, api, (_) {});
    await t.tap(find.text('Отмена'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 5));
    expect(api.cancels, 1);
    expect(api.polls, 0);
  });
}
