import 'package:burrow/app/providers.dart';
import 'package:burrow/app/server_features.dart';
import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/features/voice_room/activity.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends ApiClient {
  _Api() : super(apiBase: 'https://local/api/v1');
  int calls = 0;
  @override
  Future<Map<String, int>> activeVoiceRooms() async => ++calls == 1 ? {'one': 3} : {};
}

void main() {
  testWidgets('Один запрос для всех групп, пустая комната исчезает и опрос останавливается', (t) async {
    final api = _Api();
    var opened = false;
    await t.pumpWidget(
      ProviderScope(
        overrides: [activeSupportsProvider.overrideWith((_, _) => true), apiProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const VoiceActivity('one'),
                const VoiceActivity('two'),
                VoiceActivity('one', onJoin: () => opened = true),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(api.calls, 1);
    expect(find.text('3'), findsOneWidget);
    await t.tap(find.text('Открыть'));
    expect(opened, true);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(api.calls, 2);
    expect(find.text('Открыть'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 15));
    expect(api.calls, 2);
  });
}
