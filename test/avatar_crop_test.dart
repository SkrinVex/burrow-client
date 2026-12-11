import 'dart:typed_data';

import 'package:burrow/features/profile/avatar_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('большое фото обрезается быстро и получается JPEG 512×512', (tester) async {
    // 4000×3000 — как фото с камеры телефона.
    final src = img.Image(width: 4000, height: 3000);
    img.fillRect(src, x1: 0, y1: 0, x2: 1999, y2: 2999, color: img.ColorRgb8(255, 120, 0));
    img.fillRect(src, x1: 2000, y1: 0, x2: 3999, y2: 2999, color: img.ColorRgb8(30, 30, 200));
    final bytes = Uint8List.fromList(img.encodeJpg(src, quality: 80));

    Uint8List? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await Navigator.of(context)
                    .push<Uint8List>(MaterialPageRoute(builder: (_) => AvatarCropScreen(bytes: bytes))),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 500));
    // Декодирование идёт в движке — ждём по-настоящему.
    for (var i = 0; i < 50 && find.text('Готово').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    expect(find.text('Готово'), findsOneWidget);

    final sw = Stopwatch()..start();
    tester.widget<FilledButton>(find.byType(FilledButton)).onPressed!();
    for (var i = 0; i < 100 && result == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    sw.stop();
    expect(find.text('Не удалось обработать картинку'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'всё ещё крутится');
    expect(result, isNotNull);
    final out = img.decodeJpg(result!)!;
    expect(out.width, avatarSide);
    expect(out.height, avatarSide);
    expect(result!.length, lessThan(200 * 1024));
    // По центру квадрата — граница двух половин: слева оранжевый, справа синий.
    expect(out.getPixel(50, 256).r, greaterThan(200));
    expect(out.getPixel(460, 256).b, greaterThan(150));
    expect(sw.elapsed.inSeconds, lessThan(5), reason: 'раньше на телефоне это занимало минуту');
  });
}
