import 'dart:io';
import 'dart:math' as math;

import 'package:burrow/app/appearance.dart';
import 'package:burrow/app/theme.dart';
import 'package:burrow/features/chat/reactions.dart';
import 'package:burrow/features/settings/appearance_screen.dart';
import 'package:burrow/features/settings/wallpaper.dart';
import 'package:burrow/features/update/update_required.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final palette in Palette.values) {
    for (final dark in [true, false]) {
      test('Контраст текста: ${palette.name}, тёмная $dark', () {
        final s = palette.scheme(dark);
        final c = palette.colors(dark);
        for (final pair in [
          (s.onSurface, s.surfaceContainer),
          (s.primary, s.surfaceContainer),
          (s.onSurfaceVariant, s.surfaceContainer),
          (s.onPrimary, s.primary),
          (c.onBubbleOut, c.bubbleOut),
          (c.onBubbleIn, c.bubbleIn),
          (c.linkOnBubbleOut, c.bubbleOut),
        ]) {
          expect(ratio(pair.$1, pair.$2), greaterThanOrEqualTo(4.5), reason: '$pair');
        }
      });
    }
  }
  test('Палитра пузырей не меняет приложение, персиковая тема осталась прежней', () {
    final data = <String, dynamic>{'palette': 'burrow', 'bubbles': 'violet', 'tails': false, 'radius': 12};
    final theme = data.buildTheme(false);
    expect(theme.colorScheme, burrowLightTheme.colorScheme);
    final colors = theme.extension<BurrowColors>()!;
    expect(colors.bubbleOut, Palette.violet.colors(false).bubbleOut);
    expect(colors.corners(true, true), BorderRadius.circular(12));
    expect(<String, dynamic>{}.buildTheme(false).extension<BurrowColors>()!.bubbleOut, BurrowColors.light.bubbleOut);
  });
  test('Чат наследует общий фон, заменяет его или скрывает только у себя', () {
    final wallpaper = const Wallpaper('wall-123.png', 1.8).adjust(x: -2, y: 2, zoom: 8, blur: 32, motion: true);
    final data = {
      'wall': wallpaper.toJson(),
      wallKey('chat'): false,
      wallKey('second'): const Wallpaper('wall-223.png', .4).toJson(),
    };
    expect(Wallpaper.resolve(data, 'first')!.motion, true);
    expect(Wallpaper.resolve(data, 'chat'), null);
    expect(Wallpaper.resolve(data, 'second')!.name, 'wall-223.png');
    expect(Wallpaper.from({'name': '../private', 'aspect': 1}), null);
    expect([wallpaper.x, wallpaper.y, wallpaper.blur, wallpaper.zoom], [-1, 1, 18, 4]);
    for (final size in const [Size(360, 800), Size(1200, 600)]) {
      final fit = wallpaper.fitted(size);
      expect(fit.width, greaterThanOrEqualTo(size.width));
      expect(fit.height, greaterThanOrEqualTo(size.height));
    }
  });
  test('Конкурентные изменения сохраняются, выход стирает только нужную учётную запись', () async {
    final dir = await Directory.systemTemp.createTemp();
    const ch = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ch, (call) async => dir.path);
    final container = ProviderContainer();
    addTearDown(() async {
      container.dispose();
      messenger.setMockMethodCallHandler(ch, null);
      await dir.delete(recursive: true);
    });
    final alice = preferencesProvider('alice'), bob = preferencesProvider('bob');
    await Future.wait([
      for (final emoji in ['😊', '🔥', '😊']) container.read(alice.notifier).update((o) => o.withReaction(emoji)),
      container.read(alice.notifier).update((o) => {...o, 'wall': false}),
      container.read(bob.notifier).update((o) => o.withReaction('👌')),
    ]);
    container.invalidate(alice);
    await container.read(alice.notifier).ready;
    expect(container.read(alice).recent, ['😊', '🔥']);
    expect(container.read(alice)['wall'], false);
    await container.read(alice.notifier).wipe();
    expect(container.read(alice), isEmpty);
    expect(container.read(bob).recent, ['👌']);
  });
  for (final desktop in [false, true]) {
    testWidgets('Обрезка фона, масштаб и движение, ПК = $desktop', (t) async {
      await t.binding.setSurfaceSize(desktop ? const Size(1200, 840) : const Size(320, 700));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: burrowLightTheme,
            home: WallpaperEditor('alice', 'chat', Directory.systemTemp, const Wallpaper('wall-10.png', 3)),
          ),
        ),
      );
      final center = t.getCenter(find.byType(SampleMessages));
      if (desktop) {
        await t.sendEventToBinding(PointerScrollEvent(position: center, scrollDelta: const Offset(0, -240)));
      } else {
        final left = await t.startGesture(center - const Offset(25, 0));
        final right = await t.startGesture(center + const Offset(25, 0));
        for (final delta in [45.0, 65.0]) {
          await left.moveTo(center - Offset(delta, 0));
          await right.moveTo(center + Offset(delta, 0));
          await t.pump();
        }
        await left.up();
        await right.up();
      }
      await t.pump();
      expect(t.widget<Slider>(find.byType(Slider).first).value, greaterThan(1));
      await t.dragFrom(center, const Offset(85, 0), kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
      await t.pump();
      final preview = find.descendant(of: find.byType(WallpaperEditor), matching: find.byType(Image));
      expect((t.widget<Image>(preview.first).alignment as Alignment).x, lessThan(0));
      await t.ensureVisible(find.byType(SwitchListTile));
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('Последняя реакция впереди без дубликатов в обеих панелях', (t) async {
    for (final expanded in [false, true]) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReactionPickerBar(
              recent: const ['👑', '👍'],
              selected: const {'👑'},
              expanded: expanded,
              onToggleExpand: () {},
              onPick: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('👑'), findsOneWidget);
      expect(find.text('👍'), findsOneWidget);
      expect(t.getTopLeft(find.text('👑')).dx, lessThan(t.getTopLeft(find.text('👍')).dx));
    }
  });
  testWidgets('Плашка обновления и палитры помещаются на узком экране', (t) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    for (final theme in [burrowLightTheme, burrowDarkTheme]) {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            availableUpdateProvider.overrideWithValue((
              version: '0.1.120',
              url: 'https://github.com/SkrinVex/burrow-client/releases/latest',
              directUpdates: true,
            )),
          ],
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: UpdateBanner()),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Позже'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(theme: theme, home: const AppearanceScreen()),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Пион'), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    }
  });
}
