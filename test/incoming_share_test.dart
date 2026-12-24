import 'package:burrow/core/share/incoming_share.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Запрос из Android после пересоздания Activity доставляется один раз', (t) async {
    const channel = MethodChannel('burrow/share');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = <String>['cold'];
    final received = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'takeInitial');
      return pending.isEmpty ? null : {'text': pending.removeAt(0)};
    });
    addTearDown(() {
      IncomingShareService.stop();
      messenger.setMockMethodCallHandler(channel, null);
    });
    IncomingShareService.listen((p) => received.add(p.text));
    await t.pump();
    pending.add('warm');
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('shareAvailable')),
      (_) {},
    );
    await IncomingShareService.checkPending();
    await t.pump();
    expect(received, ['cold', 'warm']);
    expect(pending, isEmpty);
  });
}
