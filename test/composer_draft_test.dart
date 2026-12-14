import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/api_client.dart';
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

  testWidgets('тап по кнопке записи переключает микрофон и кружок без лишней иконки в поле текста', (t) async {
    final api = ApiClient(apiBase: 'http://localhost');
    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: Composer(
            chatId: 'c1',
            api: api,
            myUserId: 'me',
            myDomain: 'example.org',
            onSend: (_, _) {},
            onTyping: () {},
            onSendVoice: (_) async => null,
            supportsVideoNotes: true,
            onSendVideoNote: (_) async => null,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.suffixIcon, isNull);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(find.byIcon(Icons.videocam_rounded), findsNothing);

    await t.tap(find.byIcon(Icons.mic_rounded));
    await t.pump();
    expect(find.byIcon(Icons.videocam_rounded), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsNothing);

    await t.tap(find.byIcon(Icons.videocam_rounded));
    await t.pump();
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
  });
}
