import 'dart:async';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/features/chat/message_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Поиск пропускает пустые страницы, игнорирует устаревший ответ и листает совпадения', (t) async {
    final old = Completer<MessageSearchPage>();
    final selected = <String>[];
    final calls = <int?>[];
    MessageSearchHit hit(String id) => MessageSearchHit(id: id, text: 'Список', sender: 'bob', createdAt: 1);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageSearch(
            search: (query, before) async {
              if (query == 'старый') return old.future;
              calls.add(before);
              if (before == null) return (hits: <MessageSearchHit>[], nextBefore: 50);
              if (before == 50) return (hits: [hit('a')], nextBefore: 30);
              return (hits: [hit('b')], nextBefore: null);
            },
            onSelect: selected.add,
            onClose: () {},
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), 'старый');
    await t.pump(const Duration(milliseconds: 500));
    await t.enterText(find.byType(TextField), 'список');
    await t.pump(const Duration(milliseconds: 500));
    old.complete((hits: [hit('wrong')], nextBefore: null));
    await t.pump();
    expect(selected, ['a']);
    expect(find.text('1 из 1+'), findsOneWidget);
    await t.tap(find.byTooltip('К более старому'));
    await t.pump();
    expect(find.text('2 из 2'), findsOneWidget);
    await t.tap(find.byTooltip('К более новому'));
    await t.pump();
    expect(calls, [null, 50, 30]);
    expect(selected, ['a', 'b', 'a']);
  });
}
