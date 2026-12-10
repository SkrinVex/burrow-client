import 'package:material_ui/material_ui.dart';

/// Круглая аватарка с первой буквой. Картинки — позже (медиа, этап 2).
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.title, this.size = 48, this.icon});

  final String title;
  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final letter = title.trim().isEmpty ? '?' : title.trim().characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
      child: icon != null
          ? Icon(icon, color: scheme.onPrimary, size: size * 0.5)
          : Text(
              letter,
              style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w700, fontSize: size * 0.42),
            ),
    );
  }
}
