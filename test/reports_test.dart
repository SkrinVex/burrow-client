import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:burrow/app/providers.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/reports/admin_report_detail_screen.dart';
import 'package:burrow/features/reports/admin_reports_screen.dart';
import 'package:burrow/features/reports/report_sheet.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _FakeReportAdapter implements HttpClientAdapter {
  _FakeReportAdapter({this.duplicate = false, this.isDirect = false, this.supportsReports = true});

  final bool duplicate;
  final bool isDirect;
  final bool supportsReports;
  final requests = <({String method, String path, Object? data, Map<String, dynamic> query})>[];
  String status = 'open';
  bool msgDeleted = false;
  int extraMessages = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _, Future<void>? _) async {
    requests.add((method: o.method, path: o.uri.path, data: o.data, query: o.uri.queryParameters));
    if (o.method == 'GET' && o.uri.path == '/.well-known/burrow') {
      return ResponseBody.fromString(
        jsonEncode({
          'features': [if (supportsReports) 'reports', 'message_reads'],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (o.method == 'POST' && o.uri.path == '/api/v1/reports') {
      if (duplicate) {
        return ResponseBody.fromString(
          jsonEncode({
            'error': {'code': 'duplicate_report', 'message': 'already'},
          }),
          409,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({
          'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa',
          'status': 'open',
          'target_type': (o.data as Map)['target_type'],
          'target_id': (o.data as Map)['target_id'],
          'reason': (o.data as Map)['reason'],
          'created_at': 1700000000000,
        }),
        201,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (o.method == 'GET' && o.uri.path == '/admin/v1/reports') {
      return ResponseBody.fromString(
        jsonEncode({
          'open_count': status == 'open' ? 1 : 0,
          'reports': [
            if (status == (o.uri.queryParameters['status'] ?? 'open'))
              {
                'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa',
                'target_type': 'message',
                'target_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6bbb',
                'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
                'target_user_id': 'u2',
                'reason': 'spam',
                'details': 'Рассылка рекламы',
                'status': status,
                'created_at': 1700000000000,
                'reporter': {'id': 'u3', 'username': 'carol', 'address': '@carol:nora.su', 'display_name': 'Кэрол'},
                'target_user': {'id': 'u2', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
                'target_chat': {
                  'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
                  'type': isDirect ? 'direct' : 'channel',
                  'title': isDirect ? '' : 'Закрытый спам',
                  'about': '',
                  'public_name': null,
                  'avatar_media': null,
                  'member_count': isDirect ? 2 : 15,
                },
                'preview': 'Купите курс по ссылке',
                'same_target_open_count': 2,
              },
          ],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (o.method == 'GET' && o.uri.path == '/admin/v1/reports/0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa') {
      return ResponseBody.fromString(
        jsonEncode({
          'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa',
          'target_type': 'message',
          'target_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6bbb',
          'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
          'target_user_id': 'u2',
          'reason': 'spam',
          'details': 'Рассылка рекламы',
          'status': status,
          'resolution_action': status == 'resolved' ? 'resolve' : '',
          'created_at': 1700000000000,
          'reporter': {'id': 'u3', 'username': 'carol', 'address': '@carol:nora.su', 'display_name': 'Кэрол'},
          'target_user': {'id': 'u2', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
          'target_chat': {
            'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
            'type': isDirect ? 'direct' : 'channel',
            'title': isDirect ? '' : 'Закрытый спам',
            'about': '',
            'public_name': null,
            'avatar_media': null,
            'member_count': isDirect ? 2 : 15,
          },
          'reported_message_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6bbb',
          'other_reports_count': 1,
          'messages': [
            {
              'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6bbb',
              'client_msg_id': 'cm1',
              'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
              'chat_seq': 5,
              'sender_id': 'u2',
              'sender': '@bob:nora.su',
              'created_at': 1700000000000,
              'deleted': msgDeleted,
              'content': {'type': 'text', 'text': 'Купите курс по ссылке'},
            },
            for (var i = 1; i <= extraMessages; i++)
              {
                'id': 'context-$i',
                'client_msg_id': 'context-$i',
                'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
                'chat_seq': 5 + i,
                'sender_id': 'u2',
                'sender': '@bob:nora.su',
                'created_at': 1700000000000 + i,
                'content': {'type': 'text', 'text': 'Сообщение $i'},
              },
          ],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (o.method == 'GET' && o.uri.path == '/admin/v1/reports/0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6eee') {
      return ResponseBody.fromString(
        jsonEncode({
          'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6eee',
          'target_type': 'message',
          'target_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6fff',
          'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
          'target_user_id': 'u2',
          'reason': 'spam',
          'details': 'Вторая жалоба',
          'status': 'open',
          'created_at': 1700000001000,
          'reporter': {'id': 'u3', 'username': 'carol', 'address': '@carol:nora.su', 'display_name': 'Кэрол'},
          'target_user': {'id': 'u2', 'username': 'bob', 'address': '@bob:nora.su', 'display_name': 'Боб'},
          'target_chat': {
            'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
            'type': 'channel',
            'title': 'Закрытый спам',
            'about': '',
            'public_name': null,
            'avatar_media': null,
            'member_count': 15,
          },
          'reported_message_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6fff',
          'other_reports_count': 0,
          'messages': [
            {
              'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6fff',
              'client_msg_id': 'cm2',
              'chat_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
              'chat_seq': 6,
              'sender_id': 'u2',
              'sender': '@bob:nora.su',
              'created_at': 1700000001000,
              'deleted': false,
              'content': {'type': 'text', 'text': 'Второе нарушение'},
            },
          ],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (o.method == 'DELETE' && o.uri.path.contains('/messages/')) {
      msgDeleted = true;
      return ResponseBody.fromString('', 204);
    }

    if (o.method == 'POST' && o.uri.path.endsWith('/resolve')) {
      final act = (o.data as Map)['action'] as String;
      status = act == 'dismiss' ? 'dismissed' : 'resolved';
      return ResponseBody.fromString(
        jsonEncode({
          'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa',
          'target_type': 'message',
          'target_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6bbb',
          'reason': 'spam',
          'status': status,
          'resolution_action': act,
          'created_at': 1700000000000,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

ApiClient _api(_FakeReportAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://nora.su/api/v1'))..httpClientAdapter = adapter;
  // В widget-тесте декодируем большие ответы без отдельного изолята.
  if (adapter.extraMessages > 0) dio.transformer = SyncTransformer();
  return ApiClient(apiBase: 'https://nora.su/api/v1', token: 'tok', dio: dio);
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ru');
  });

  setUp(() => ServerFeatures.forget());
  tearDown(() => ServerFeatures.forget());

  testWidgets('showReportSheet отправляет жалобу с причиной и комментарием и обрабатывает 409 duplicate_report', (
    t,
  ) async {
    final adapter = _FakeReportAdapter();
    final api = _api(adapter);
    var submitted = false;

    await t.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(null)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => FilledButton(
                onPressed: () async {
                  submitted = await showReportSheet(
                    ctx,
                    api: api,
                    targetType: 'chat',
                    targetId: '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
                    targetTitle: 'Закрытый спам',
                    linkCode: 'invite123',
                  );
                },
                child: const Text('Пожаловаться'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Пожаловаться'));
    await t.pumpAndSettle();

    await t.tap(find.text('Оскорбления и травля'));
    await t.ensureVisible(find.byType(TextField));
    await t.enterText(find.byType(TextField), 'Спам-ссылки');
    await t.ensureVisible(find.text('Отправить жалобу'));
    await t.tap(find.text('Отправить жалобу'));
    await t.pumpAndSettle();

    expect(submitted, isTrue);
    final req = adapter.requests.last;
    expect(req.path, '/api/v1/reports');
    expect(req.data, {
      'target_type': 'chat',
      'target_id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ccc',
      'reason': 'harassment',
      'details': 'Спам-ссылки',
      'link_code': 'invite123',
    });

    final dupAdapter = _FakeReportAdapter(duplicate: true);
    final dupApi = _api(dupAdapter);
    await t.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(null)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => FilledButton(
                onPressed: () => unawaited(
                  showReportSheet(
                    ctx,
                    api: dupApi,
                    targetType: 'user',
                    targetId: '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6ddd',
                    targetTitle: 'Боб',
                  ),
                ),
                child: const Text('Пожаловаться duplicat'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Пожаловаться duplicat'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Отправить жалобу'));
    await t.tap(find.text('Отправить жалобу'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.textContaining('уже на рассмотрении'));
    expect(find.textContaining('уже на рассмотрении'), findsOneWidget);
  });

  testWidgets('AdminReportsScreen и AdminReportDetailScreen загружают жалобы и скрывают delete_chat для direct', (
    t,
  ) async {
    final adapter = _FakeReportAdapter(isDirect: true)..extraMessages = 1000;
    final api = _api(adapter);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const acc = AccountInfo(
      id: 'alice:nora.su',
      userId: 'u1',
      username: 'alice',
      domain: 'nora.su',
      apiBase: 'https://nora.su/api/v1',
      token: 'tok',
      deviceId: 'd1',
    );
    final engine = SyncEngine(db: db, api: api, account: acc);
    addTearDown(engine.dispose);
    await engine.ensureAccount();

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(api),
          engineProvider.overrideWithValue(engine),
          mediaCacheProvider.overrideWithValue(null),
          meProvider.overrideWith(
            (_) => Stream.value(
              User(id: 'u1', username: 'alice', address: '@alice:nora.su', displayName: 'Алиса', isAdmin: true),
            ),
          ),
        ],
        child: const MaterialApp(home: AdminReportsScreen()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Жалобы'), findsOneWidget);
    expect(find.textContaining('Купите курс по ссылке'), findsOneWidget);

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(api),
          engineProvider.overrideWithValue(engine),
          mediaCacheProvider.overrideWithValue(null),
          meProvider.overrideWith(
            (_) => Stream.value(
              User(id: 'u1', username: 'alice', address: '@alice:nora.su', displayName: 'Алиса', isAdmin: true),
            ),
          ),
        ],
        child: const MaterialApp(home: AdminReportDetailScreen(reportId: '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa')),
      ),
    );
    await t.pumpAndSettle();
    final decision = find.text('Решение модератора');
    expect(t.getTopLeft(decision).dy, lessThan(t.getTopLeft(find.text('Контекст переписки')).dy));
    expect(find.text('Удалить группу целиком'), findsNothing);
    expect(find.text('Удалить канал целиком'), findsNothing);

    final scrollable = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.text('Объект жалобы'), 300, scrollable: scrollable);
    await t.pumpAndSettle();
    expect(find.text('Объект жалобы'), findsOneWidget);
    expect(find.byTooltip('Удалить это сообщение'), findsOneWidget);
    expect(find.text('Сообщение 1000'), findsNothing);
    expect(decision.hitTestable(), findsNothing);

    await t.tap(find.byTooltip('Решение модератора'));
    await t.pumpAndSettle();
    expect(decision.hitTestable(), findsOneWidget);
    await t.ensureVisible(find.text('Отметить решённой'));
    await t.pumpAndSettle();
    await t.tap(find.text('Отметить решённой'));
    await t.pumpAndSettle();
    expect(adapter.status, 'resolved');
    expect(find.text('Отметить решённой'), findsNothing);
    expect(t.getTopLeft(decision).dy, lessThan(t.getTopLeft(find.text('Контекст переписки')).dy));
    expect(find.text('Жалоба отмечена решённой'), findsAtLeastNWidgets(1));
  });

  test('SyncEngine обрабатывает admin.report_new и admin.report_updated и обновляет openReportsCount', () async {
    final adapter = _FakeReportAdapter();
    final api = _api(adapter);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const acc = AccountInfo(
      id: 'alice:nora.su',
      userId: 'u1',
      username: 'alice',
      domain: 'nora.su',
      apiBase: 'https://nora.su/api/v1',
      token: 'tok',
      deviceId: 'd1',
    );
    final engine = SyncEngine(db: db, api: api, account: acc);
    addTearDown(engine.dispose);
    await engine.ensureAccount();

    final seen = <ReportEvent>[];
    final sub = engine.reportEvents.listen(seen.add);
    addTearDown(sub.cancel);

    await engine.applyEvents([
      SyncEvent(
        seq: 1,
        type: 'admin.report_new',
        data: {
          'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa',
          'target_type': 'chat',
          'target_id': 'c1',
          'reason': 'spam',
          'title': 'Спам-канал',
          'reporter_name': 'Кэрол',
          'open_count': 3,
        },
      ),
      SyncEvent(
        seq: 2,
        type: 'admin.report_updated',
        data: {'id': '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa', 'status': 'resolved', 'open_count': 2},
      ),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(seen.length, 2);
    expect(seen[0].kind, ReportEventKind.added);
    expect(seen[0].openCount, 3);
    expect(seen[1].kind, ReportEventKind.updated);
    expect(seen[1].openCount, 2);
    expect(engine.openReportsCount, 2);
  });

  testWidgets(
    'AdminReportsScreen сообщает об отсутствии поддержки, а AdminReportDetailScreen обновляется по reportId',
    (t) async {
      final noSupportApi = _api(_FakeReportAdapter(supportsReports: false));
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(noSupportApi),
            engineProvider.overrideWithValue(null),
            mediaCacheProvider.overrideWithValue(null),
            meProvider.overrideWith(
              (_) => Stream.value(
                User(id: 'u1', username: 'alice', address: '@alice:nora.su', displayName: 'Алиса', isAdmin: true),
              ),
            ),
          ],
          child: const MaterialApp(home: AdminReportsScreen()),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Жалобы не поддерживаются этим сервером'), findsOneWidget);

      ServerFeatures.forget();
      final api = _api(_FakeReportAdapter());
      Widget detailTree(String id) => ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(api),
          engineProvider.overrideWithValue(null),
          mediaCacheProvider.overrideWithValue(null),
          meProvider.overrideWith(
            (_) => Stream.value(
              User(id: 'u1', username: 'alice', address: '@alice:nora.su', displayName: 'Алиса', isAdmin: true),
            ),
          ),
        ],
        child: MaterialApp(home: AdminReportDetailScreen(reportId: id)),
      );

      await t.pumpWidget(detailTree('0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa'));
      await t.pumpAndSettle();
      expect(find.textContaining('Рассылка рекламы'), findsOneWidget);

      await t.pumpWidget(detailTree('0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6eee'));
      await t.pumpAndSettle();
      expect(find.textContaining('Вторая жалоба'), findsOneWidget);
      expect(find.textContaining('Рассылка рекламы'), findsNothing);
    },
  );
}
