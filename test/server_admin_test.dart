import 'package:burrow/app/providers.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/features/settings/server_admin_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Сервер в памяти: отдаёт настройки и запоминает PATCH.
class _FakeServer extends Interceptor {
  final patches = <Object?>[];
  var registration = 'invite_only';
  var minVersion = '';
  var directUpdates = true;

  Map<String, dynamic> get settings => {
    'settings': [
      {
        'key': 'registration',
        'type': 'enum',
        'value': registration,
        'default': 'invite_only',
        'overridden': registration != 'invite_only',
        'options': ['invite_only', 'open', 'closed'],
        'title': 'Регистрация',
      },
      {
        'key': 'limits.max_file_mb',
        'type': 'int',
        'value': 2048,
        'default': 2048,
        'overridden': false,
        'unit': 'МБ',
        'title': 'Максимальный размер файла',
        'min': 1,
        'max': 1048576,
      },
      {'key': 'push.preview', 'type': 'bool', 'value': true, 'default': true, 'overridden': false, 'title': 'Текст'},
      {
        'key': 'client.direct_updates',
        'type': 'bool',
        'value': directUpdates,
        'default': true,
        'overridden': !directUpdates,
        'title': 'Скачивание обновлений в приложении',
      },
      {
        'key': 'client.min_version',
        'type': 'version',
        'value': minVersion,
        'default': '',
        'overridden': minVersion.isNotEmpty,
        'title': 'Минимальная версия приложения',
      },
    ],
  };

  @override
  void onRequest(RequestOptions o, RequestInterceptorHandler h) {
    if (o.path.endsWith('/admin/v1/stats')) {
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {'users': 3, 'chats': 5, 'messages': 42}));
      return;
    }
    if (o.method == 'PATCH') {
      patches.add(o.data);
      registration = (o.data as Map)['registration'] as String? ?? registration;
      directUpdates = (o.data as Map)['client.direct_updates'] as bool? ?? directUpdates;
      minVersion = (o.data as Map)['client.min_version'] as String? ?? minVersion;
    }
    h.resolve(Response(requestOptions: o, statusCode: 200, data: settings));
  }
}

void main() {
  testWidgets('администратор меняет регистрацию без перезапуска', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = _FakeServer();
    final dio = Dio(BaseOptions(baseUrl: 'https://chat.example.org/api/v1'))..interceptors.add(server);
    final api = ApiClient(apiBase: 'https://chat.example.org/api/v1', dio: dio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: ServerAdminScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Максимальный размер файла'), findsOneWidget);
    expect(find.text('2 ГБ'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);

    await tester.tap(find.text('Закрыта'));
    await tester.pumpAndSettle();
    expect(server.patches, [
      {'registration': 'closed'},
    ]);
    expect(find.textContaining('Новые аккаунты не создаются'), findsOneWidget);
  });

  testWidgets('минимальная версия приложения: ввод строкой, Enter сохраняет без ошибок', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = _FakeServer();
    final dio = Dio(BaseOptions(baseUrl: 'https://chat.example.org/api/v1'))..interceptors.add(server);
    final api = ApiClient(apiBase: 'https://chat.example.org/api/v1', dio: dio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: ServerAdminScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Приложение'), findsOneWidget);
    expect(find.text('не задано'), findsOneWidget);

    await tester.tap(find.text('Минимальная версия приложения'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0.1.60');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(server.patches, [
      {'client.min_version': '0.1.60'},
    ]);
    expect(find.text('0.1.60'), findsOneWidget);

    await tester.tap(find.text('Скачивание обновлений в приложении'));
    await tester.pumpAndSettle();
    expect(server.patches.last, {'client.direct_updates': false});
    expect(server.directUpdates, isFalse);
  });
}
