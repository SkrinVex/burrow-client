import 'dart:convert';

import 'package:burrow/features/chat/reactions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

bool _validServerReaction(String e) {
  final bytes = utf8.encode(e);
  final runes = e.runes.toList();
  if (e.isEmpty || bytes.length > 32 || runes.length > 8) return false;
  for (final r in runes) {
    if (r == 0x200D || r == 0xFE0F || r == 0x20E3) continue;
    if (r >= 0x1F3FB && r <= 0x1F3FF) continue;
    if (r >= 0xE0020 && r <= 0xE007F) continue;
    if (r < 0x2000) {
      final keycapBase = r == 0x23 || r == 0x2A || (r >= 0x30 && r <= 0x39) || r == 0xA9 || r == 0xAE;
      if (!keycapBase) return false;
      continue;
    }
    if (r <= 0x1F || (r >= 0x7F && r <= 0x9F) || r == 0x2028 || r == 0x2029) return false;
  }
  return true;
}

void main() {
  test('набор реакций содержит «👌», не пуст, без дублей и проходит проверку сервера', () {
    expect(quickReactions, contains('👌'));
    expect(allReactions, contains('👌'));
    expect(allReactions.length, greaterThanOrEqualTo(40));
    expect(allReactions.toSet().length, allReactions.length);
    for (final e in [...quickReactions, ...allReactions]) {
      expect(_validServerReaction(e), isTrue, reason: 'Недопустимая реакция: $e');
    }
  });

  testWidgets('ReactionPickerBar показывает «👌», раскрывает полную сетку и выбирает эмодзи', (t) async {
    var expanded = false;
    final picked = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ReactionPickerBar(
              selected: const {'🔥'},
              expanded: expanded,
              onToggleExpand: () => setState(() => expanded = !expanded),
              onPick: picked.add,
            ),
          ),
        ),
      ),
    );

    expect(find.text('👌'), findsOneWidget);
    expect(find.text('🚀'), findsNothing);

    await t.tap(find.byTooltip('Больше реакций'));
    await t.pumpAndSettle();

    expect(find.text('🚀'), findsOneWidget);
    await t.tap(find.text('👌'));
    expect(picked, ['👌']);
  });
}
