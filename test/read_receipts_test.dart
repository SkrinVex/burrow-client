import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/app/providers.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/features/chat/message_info_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _ReadsServer implements HttpClientAdapter {
  _ReadsServer(this.handler);

  final Map<String, dynamic> Function(RequestOptions o) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _, Future<void>? _) async => ResponseBody.fromString(
    jsonEncode(handler(o)),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

ApiClient _client(Map<String, dynamic> Function(RequestOptions o) handler) {
  final dio = Dio(BaseOptions(baseUrl: 'https://nora.su/api/v1'))..httpClientAdapter = _ReadsServer(handler);
  return ApiClient(apiBase: 'https://nora.su/api/v1', token: 'tok', dio: dio);
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ru');
  });

  testWidgets('ReadReceiptsMenuTile отображает число прочитавших в группе и прослушивание в личке', (t) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final groupApi = _client(
      (_) => {
        'message_id': 'm1',
        'chat_id': 'c1',
        'read_count': 2,
        'total_others': 4,
        'readers': [
          {
            'user': {'id': 'u1', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
            'read_at': nowMs,
          },
          {
            'user': {'id': 'u2', 'username': 'carol', 'address': '@carol:nora.su', 'display_name': 'Кэрол'},
            'read_at': 0,
          },
        ],
      },
    );

    var tapped = false;
    MessageReads? loaded;
    await t.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(null)],
        child: MaterialApp(
          home: Scaffold(
            body: ReadReceiptsMenuTile(
              api: groupApi,
              messageId: 'm1',
              direct: false,
              onLoaded: (r) => loaded = r,
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('2 прочитали из 4'), findsOneWidget);
    expect(loaded?.readCount, 2);
    await t.tap(find.text('2 прочитали из 4'));
    expect(tapped, isTrue);

    final voiceApi = _client(
      (_) => {
        'message_id': 'm2',
        'chat_id': 'c2',
        'read_count': 1,
        'total_others': 1,
        'readers': [
          {
            'user': {'id': 'u1', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
            'read_at': nowMs,
            'listened_at': nowMs,
          },
        ],
      },
    );

    await t.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(null)],
        child: MaterialApp(
          home: Scaffold(
            body: ReadReceiptsMenuTile(
              key: const ValueKey('voice'),
              api: voiceApi,
              messageId: 'm2',
              direct: true,
              voice: true,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Прослушано'), findsOneWidget);
  });

  testWidgets('showMessageInfoSheet показывает список прочитавших и переходит в профиль участника', (t) async {
    String? pushedRoute;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = _client(
      (_) => {
        'message_id': 'm1',
        'chat_id': 'c1',
        'read_count': 2,
        'total_others': 2,
        'readers': [
          {
            'user': {'id': 'u1', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
            'read_at': nowMs,
            'listened_at': nowMs,
          },
          {
            'user': {'id': 'u2', 'username': 'carol', 'address': '@carol:nora.su', 'display_name': 'Кэрол'},
            'read_at': 0,
          },
        ],
      },
    );

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Center(
              child: Builder(
                builder: (ctx) => FilledButton(
                  onPressed: () =>
                      unawaited(showMessageInfoSheet(ctx, api: api, messageId: 'm1', direct: false, videoNote: true)),
                  child: const Text('Открыть'),
                ),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/user/:address',
          builder: (_, s) {
            pushedRoute = s.pathParameters['address'];
            return const Scaffold(body: Text('Профиль'));
          },
        ),
      ],
    );

    await t.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(null)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.text('Открыть'));
    await t.pumpAndSettle();

    expect(find.text('Данные сообщения'), findsOneWidget);
    expect(find.text('2 из 2'), findsOneWidget);
    expect(find.text('Боб'), findsOneWidget);
    expect(find.text('Кэрол'), findsOneWidget);
    expect(find.textContaining('Просмотрено'), findsOneWidget);

    await t.tap(find.text('Боб'));
    await t.pumpAndSettle();
    expect(pushedRoute, '@bob:nora.su');
  });
}
