import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/features/reports/warnings.dart';
import 'package:burrow/features/voice_room/group_activity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends ApiClient {
  _Api() : super(apiBase: 'https://test.local/api/v1');
  String? sent;
  @override
  Future<List<ModerationWarning>> warnings({String? userId}) async => [];
  @override
  Future<void> warnUser(String userId, String comment) async {
    sent = '$userId/$comment';
  }
}

void main() {
  test('Позиции событий в пустой группе, между сообщениями и в конце', () {
    const events = [GroupEvent(2, 'join', 'a'), GroupEvent(4, 'voice_start', 'b'), GroupEvent(7, 'voice_end', 'a')];
    expect(GroupEvent.positions(events, [], hasOlder: false)[0], events);
    expect(GroupEvent.positions(events, [3, 6], hasOlder: true), {
      1: [events[1]],
      2: [events[2]],
    });
  });
  testWidgets('Предупреждение требует комментария и отправляется выбранному пользователю', (t) async {
    final api = _Api();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () => issueWarning(context, api, 'b', 'bob'), child: const Text('Начать')),
          ),
        ),
      ),
    );
    await t.tap(find.text('Начать'));
    await t.pumpAndSettle();
    await t.tap(find.text('Отправить'));
    await t.pumpAndSettle();
    expect(api.sent, isNull);
    expect(find.text('Укажите причину предупреждения'), findsOneWidget);
    await t.enterText(find.byType(TextField), '  Не рассылайте спам  ');
    await t.tap(find.text('Отправить'));
    await t.pumpAndSettle();
    expect(api.sent, 'b/Не рассылайте спам');
    expect(find.byType(AlertDialog), findsNothing);
  });
}
