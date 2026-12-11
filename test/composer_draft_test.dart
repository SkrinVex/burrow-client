import 'package:burrow/app/theme.dart';
import 'package:burrow/features/chat/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget host({required List<String> saved, String? draft, String? editing, bool show = true}) => MaterialApp(
    theme: burrowDarkTheme,
    home: Scaffold(
      body: show
          ? Composer(
              chatId: 'c1',
              api: null,
              myUserId: 'me',
              myDomain: 'example.org',
              onSend: (_, _) {},
              onTyping: () {},
              editing: editing,
              loadDraft: () async => draft,
              saveDraft: saved.add,
            )
          : const SizedBox(),
    ),
  );

  String fieldText(WidgetTester t) => t.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('черновик восстанавливается при входе и сохраняется при выходе', (t) async {
    final saved = <String>[];
    await t.pumpWidget(host(saved: saved, draft: 'привет, как'));
    await t.pumpAndSettle();
    expect(fieldText(t), 'привет, как');
    expect(saved, isEmpty, reason: 'восстановленный черновик не пишется заново');

    await t.enterText(find.byType(TextField), 'привет, как дела?');
    await t.pump(const Duration(milliseconds: 700));
    expect(saved, ['привет, как дела?']);

    // Ушли из чата раньше, чем сработал таймер, — черновик всё равно сохранён.
    await t.enterText(find.byType(TextField), 'привет, как дела? Что нового');
    await t.pumpWidget(host(saved: saved, show: false));
    expect(saved.last, 'привет, как дела? Что нового');
  });

  testWidgets('правка сообщения не затирает черновик', (t) async {
    final saved = <String>[];
    await t.pumpWidget(host(saved: saved, draft: 'недописанное'));
    await t.pumpAndSettle();
    await t.pumpWidget(host(saved: saved, draft: 'недописанное', editing: 'старый текст'));
    await t.pumpAndSettle();
    expect(fieldText(t), 'старый текст');
    await t.pump(const Duration(milliseconds: 700));
    expect(saved, isEmpty);

    await t.pumpWidget(host(saved: saved, draft: 'недописанное'));
    await t.pumpAndSettle();
    expect(fieldText(t), 'недописанное');
    expect(saved, isEmpty);
  });
}
