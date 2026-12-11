import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

/// Плавающая карточка: не касается краёв экрана, поэтому скруглена целиком.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(20), this.onTap, this.color});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color ?? Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(Radii.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Нижняя плашка: прилегает к нижнему краю, скруглена только сверху.
class BottomBar extends StatelessWidget {
  const BottomBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: Radii.bottomBar,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(top: false, child: child),
    );
  }
}

/// Заголовок группы настроек над карточкой.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Text(
        text,
        style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Отступы списка, при которых на широком экране (ПК) содержимое не
/// растягивается во всю ширину, а стоит колонкой посередине, как в настройках
/// Telegram Desktop. Прокручивать при этом можно где угодно по ширине окна.
EdgeInsets readablePadding(BuildContext context, {double top = 16, double bottom = 32, double maxWidth = 720}) {
  final w = MediaQuery.sizeOf(context).width;
  final side = w > maxWidth + 24 ? (w - maxWidth) / 2 : 12.0;
  return EdgeInsets.fromLTRB(side, top, side, bottom);
}
