import 'dart:async';

import 'package:burrow/app/providers.dart';
import 'package:burrow/app/server_features.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/api/server_features.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/features/chats/new_chat_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Directory extends ApiClient {
  _Directory() : super(apiBase: 'https://test.local/api/v1');
  final chatsAsked = <String>[];
  final peopleAsked = <String>[];
  final delayed = Completer<List<User>>();
  String? opened;

  @override
  Future<List<LinkChatPreview>> searchPublicChats(String query) async {
    chatsAsked.add(query);
    if (query == 'сбой') throw ApiException.network();
    return [LinkChatPreview(id: 'channel', type: 'channel', title: 'Котики', publicName: 'cats', membersCount: 123)];
  }

  @override
  Future<List<User>> searchUsers(String query) async {
    peopleAsked.add(query);
    if (query == 'ко') return delayed.future;
    return [User(id: 'user', displayName: 'Котов', username: 'kotov', address: '@kotov:test.local')];
  }

  @override
  Future<Chat> openDirect(String peer) async {
    opened = peer;
    throw ApiException.network();
  }
}

void main() {
  late _Directory api;
  setUp(() => api = _Directory());
  Future<void> open(WidgetTester t, {bool browse = true, bool legacy = false, List<ChatRow> chats = const []}) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(api),
          sessionProvider.overrideWithValue(const AsyncData(null)),
          activeSupportsProvider.overrideWith(
            (_, feature) => feature == ServerFeatures.chatSearch || (!legacy && feature == ServerFeatures.publicSearch),
          ),
          chatsProvider.overrideWith((_) => Stream.value(chats)),
        ],
        child: MaterialApp(
          theme: burrowDarkTheme,
          home: NewChatScreen(searchOnly: browse),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t, String q) async {
    await t.enterText(find.byType(TextField), q);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.pump(const Duration(milliseconds: 30));
  }

  testWidgets('Сразу видны каналы, поиск людей по фрагменту открывает полный адрес', (t) async {
    await open(t);
    expect(find.text('Котики'), findsOneWidget);
    expect(api.peopleAsked, isEmpty);
    await enter(t, 'к');
    expect(api.chatsAsked, ['']);
    await enter(t, 'кот');
    expect(api.peopleAsked, ['кот']);
    expect(find.text('Котов'), findsOneWidget);
    expect(find.text('Котики'), findsOneWidget);
    await t.tap(find.text('Котов'));
    await t.pump();
    expect(api.opened, '@kotov:test.local');
    await t.tap(find.byTooltip('Очистить'));
    await t.pumpAndSettle();
    expect(find.text('Котов'), findsNothing);
    expect(find.text('Котики'), findsOneWidget);
  });

  testWidgets('Новый чат игнорирует устаревший ответ и не ищет адрес другого сервера', (t) async {
    await open(t, browse: false);
    await enter(t, 'ко');
    await enter(t, 'кот');
    api.delayed.complete([User(id: 'old', displayName: 'Коля', username: 'kolya', address: '@kolya:test.local')]);
    await t.pumpAndSettle();
    expect(find.text('Коля'), findsNothing);
    expect(find.text('Котов'), findsOneWidget);
    await enter(t, '@other:other.host');
    expect(api.peopleAsked, ['ко', 'кот']);
    expect(api.chatsAsked, ['ко', 'кот']);
    expect(find.text('Котов'), findsNothing);
  });

  testWidgets('Ошибка поиска каналов не скрывает людей, повтор не дублирует запрос людей', (t) async {
    await open(t);
    await enter(t, 'сбой');
    expect(find.text('Котов'), findsOneWidget);
    await t.tap(find.textContaining('Повторить'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(api.peopleAsked, ['сбой']);
    expect(api.chatsAsked, ['', 'сбой', 'сбой']);
  });

  testWidgets('Старый сервер ищет только публичные чаты и сохраняет точный адрес', (t) async {
    await open(t, legacy: true);
    expect(api.chatsAsked, isEmpty);
    await enter(t, '@kot');
    expect(api.peopleAsked, isEmpty);
    expect(api.chatsAsked, ['@kot']);
    expect(find.text('Открыть по адресу'), findsOneWidget);
  });
}
