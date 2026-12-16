import 'package:burrow/features/chat/middle_scroll.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Щелчок колесом включает прокрутку обратного списка, повторный останавливает', (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiddleScroll(
            controller: controller,
            child: ListView.builder(
              reverse: true,
              controller: controller,
              itemCount: 100,
              itemBuilder: (_, i) => SizedBox(height: 50, child: Text('$i')),
            ),
          ),
        ),
      ),
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
    const center = Offset(300, 250);
    await mouse.addPointer(location: center);
    await mouse.down(center);
    await mouse.up();
    await t.pump();
    await mouse.moveTo(const Offset(300, 150));
    await t.pump(const Duration(milliseconds: 32));
    expect(controller.offset, greaterThan(0));
    await mouse.down(const Offset(300, 150));
    await mouse.up();
    await t.pump();
    final stopped = controller.offset;
    await t.pump(const Duration(milliseconds: 50));
    expect(controller.offset, stopped);
    await mouse.removePointer();
  });
}
