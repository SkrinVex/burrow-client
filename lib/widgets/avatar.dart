import 'package:material_ui/material_ui.dart';

/// Круглая аватарка с первой буквой. Цвет — из тёплой палитры, стабильный для имени.
/// Картинки — позже (медиа, этап 2).
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.title, this.size = 48, this.icon, this.seed});

  final String title;
  final double size;
  final IconData? icon;

  /// От чего зависит цвет (id пользователя или чата); по умолчанию — от имени.
  final String? seed;

  static const _palette = [
    (Color(0xFFFF8A3D), Color(0xFF1F1006)), // оранжевый «Норы»
    (Color(0xFFE0614A), Color(0xFF240A05)), // терракота
    (Color(0xFFF2B33D), Color(0xFF241804)), // янтарь
    (Color(0xFFD9708F), Color(0xFF250A12)), // брусника
    (Color(0xFF9DBA5A), Color(0xFF141C06)), // мох
    (Color(0xFF6FAFB8), Color(0xFF061A1D)), // речная вода
  ];

  @override
  Widget build(BuildContext context) {
    final letter = title.trim().isEmpty ? '?' : title.trim().characters.first.toUpperCase();
    final key = seed ?? title;
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final (bg, fg) = icon != null ? _palette.first : _palette[h % _palette.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: icon != null
          ? Icon(icon, color: fg, size: size * 0.5)
          : Text(
              letter,
              style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: size * 0.42),
            ),
    );
  }
}
