import 'package:burrow/app/theme.dart';
import 'package:burrow/widgets/skeleton.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final channel in [false, true]) {
    testWidgets('заготовка переписки (канал: $channel) рисуется без ошибок и озвучивается', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: burrowDarkTheme,
          home: Scaffold(body: ChatSkeleton(channel: channel)),
        ),
      );
      await t.pump(const Duration(milliseconds: 700));
      expect(t.takeException(), isNull);
      expect(find.bySemanticsLabel('Загрузка сообщений'), findsOneWidget);
    });
  }

  testWidgets('заготовка списка чатов', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: burrowLightTheme,
        home: const Scaffold(body: ChatListSkeleton()),
      ),
    );
    await t.pump(const Duration(milliseconds: 700));
    expect(t.takeException(), isNull);
    expect(find.bySemanticsLabel('Загрузка чатов'), findsOneWidget);
  });
}
