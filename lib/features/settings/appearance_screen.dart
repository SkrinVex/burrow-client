import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/appearance.dart';
import '../../app/theme.dart';
import '../../widgets/panel.dart';
import 'wallpaper.dart';

class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(preferencesProvider(''));
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    Future<void> change(Options values) async {
      try {
        await ref.read(preferencesProvider('').notifier).update((p) => {...p, ...values});
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось сохранить оформление')));
        }
      }
    }

    Widget swatch(Palette palette) {
      final colors = palette.colors(dark);
      final s = palette.scheme(dark);
      final selected = palette == prefs.palette;
      return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: s.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => change({'palette': palette.name}),
            child: Container(
              width: 100,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(width: 2, color: selected ? scheme.primary : s.outlineVariant),
              ),
              child: Column(
                children: [
                  Container(
                    height: 50,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: s.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.topLeft,
                          child: Container(
                            width: 43,
                            height: 16,
                            decoration: BoxDecoration(color: colors.bubbleIn, borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        Align(
                          alignment: Alignment.bottomRight,
                          child: Container(
                            width: 47,
                            height: 17,
                            decoration: BoxDecoration(color: colors.bubbleOut, borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        if (selected)
                          Center(
                            child: CircleAvatar(
                              backgroundColor: s.primary,
                              radius: 12,
                              child: Icon(Icons.check_rounded, size: 17, color: s.onPrimary),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    palette.label,
                    style: TextStyle(color: s.onSurface, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Палитра и пузыри')),
      body: SafeArea(
        child: ListView(
          padding: readablePadding(context),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(child: ColoredBox(color: scheme.surfaceContainerHighest)),
                  const Positioned.fill(child: ChatWallpaper(chat: null, scroll: null)),
                  const SampleMessages(),
                ],
              ),
            ),
            const SectionLabel('Цвет приложения'),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [for (final p in Palette.values) swatch(p)],
            ),
            const SectionLabel('Мои сообщения'),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    runSpacing: 6,
                    spacing: 6,
                    children: [
                      for (final p in <Palette?>[null, ...Palette.values])
                        ChoiceChip(
                          selected: prefs.bubblePalette == p,
                          label: Text(p?.label ?? 'Как в теме'),
                          avatar: p == null ? null : CircleAvatar(backgroundColor: p.seed),
                          onSelected: (_) => change({'bubbles': p?.name}),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text('Скругление пузырей'),
                  Slider(
                    value: prefs.radius,
                    min: 6,
                    max: 26,
                    divisions: 10,
                    label: prefs.radius.round().toString(),
                    onChanged: (v) => change({'radius': v}),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Уголок у последнего сообщения'),
                    value: prefs.tails,
                    onChanged: (v) => change({'tails': v}),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () =>
                  change({'palette': Palette.burrow.name, 'bubbles': null, 'radius': Radii.bubble, 'tails': true}),
              child: const Text('Вернуть оформление «Нора»'),
            ),
          ],
        ),
      ),
    );
  }
}
