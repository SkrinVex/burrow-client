// Палитра «Нора» — см. docs/11-design.md в репозитории сервера.
// Тёплый графит, оранжевый акцент, своё сообщение — сплошной оранжевый.
import 'package:material_ui/material_ui.dart';

/// Цвета, которых нет в Material ColorScheme: пузыри и ссылки.
@immutable
class BurrowColors extends ThemeExtension<BurrowColors> {
  const BurrowColors({
    required this.bubbleOut,
    required this.onBubbleOut,
    required this.bubbleIn,
    required this.onBubbleIn,
    required this.link,
    required this.linkOnBubbleOut,
    required this.muted,
  });

  final Color bubbleOut;
  final Color onBubbleOut;
  final Color bubbleIn;
  final Color onBubbleIn;
  final Color link;
  final Color linkOnBubbleOut;
  final Color muted;

  static const dark = BurrowColors(
    bubbleOut: Color(0xFFFF8A3D),
    onBubbleOut: Color(0xFF1F1006),
    bubbleIn: Color(0xFF2A2622),
    onBubbleIn: Color(0xFFF2EBE4),
    link: Color(0xFFFFB27A),
    linkOnBubbleOut: Color(0xFF5A2302),
    muted: Color(0xFFA89D92),
  );

  static const light = BurrowColors(
    bubbleOut: Color(0xFFFFDCC2),
    onBubbleOut: Color(0xFF1F1A16),
    bubbleIn: Color(0xFFFFFFFF),
    onBubbleIn: Color(0xFF1F1A16),
    link: Color(0xFFB04A0C),
    linkOnBubbleOut: Color(0xFF9A3F08),
    muted: Color(0xFF6B6058),
  );

  @override
  BurrowColors copyWith({
    Color? bubbleOut,
    Color? onBubbleOut,
    Color? bubbleIn,
    Color? onBubbleIn,
    Color? link,
    Color? linkOnBubbleOut,
    Color? muted,
  }) => BurrowColors(
    bubbleOut: bubbleOut ?? this.bubbleOut,
    onBubbleOut: onBubbleOut ?? this.onBubbleOut,
    bubbleIn: bubbleIn ?? this.bubbleIn,
    onBubbleIn: onBubbleIn ?? this.onBubbleIn,
    link: link ?? this.link,
    linkOnBubbleOut: linkOnBubbleOut ?? this.linkOnBubbleOut,
    muted: muted ?? this.muted,
  );

  @override
  BurrowColors lerp(BurrowColors? other, double t) {
    if (other == null) return this;
    return BurrowColors(
      bubbleOut: Color.lerp(bubbleOut, other.bubbleOut, t)!,
      onBubbleOut: Color.lerp(onBubbleOut, other.onBubbleOut, t)!,
      bubbleIn: Color.lerp(bubbleIn, other.bubbleIn, t)!,
      onBubbleIn: Color.lerp(onBubbleIn, other.onBubbleIn, t)!,
      link: Color.lerp(link, other.link, t)!,
      linkOnBubbleOut: Color.lerp(linkOnBubbleOut, other.linkOnBubbleOut, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
    );
  }
}

extension BurrowTheme on BuildContext {
  BurrowColors get burrow => Theme.of(this).extension<BurrowColors>()!;
}

const _darkScheme = ColorScheme.dark(
  primary: Color(0xFFFF8A3D),
  onPrimary: Color(0xFF1F1006),
  secondary: Color(0xFFFFB27A),
  onSecondary: Color(0xFF1F1006),
  error: Color(0xFFFF6B6B),
  onError: Color(0xFF1F0606),
  surface: Color(0xFF141210),
  onSurface: Color(0xFFF2EBE4),
  onSurfaceVariant: Color(0xFFA89D92),
  surfaceContainerLowest: Color(0xFF0F0D0C),
  surfaceContainerLow: Color(0xFF191614),
  surfaceContainer: Color(0xFF1E1B18),
  surfaceContainerHigh: Color(0xFF2A2622),
  surfaceContainerHighest: Color(0xFF34302B),
  outline: Color(0xFF4A433C),
  outlineVariant: Color(0xFF3A342E),
);

const _lightScheme = ColorScheme.light(
  primary: Color(0xFFC2540F),
  onPrimary: Color(0xFFFFFFFF),
  secondary: Color(0xFFB04A0C),
  onSecondary: Color(0xFFFFFFFF),
  error: Color(0xFFC62828),
  onError: Color(0xFFFFFFFF),
  surface: Color(0xFFFAF6F1),
  onSurface: Color(0xFF1F1A16),
  onSurfaceVariant: Color(0xFF6B6058),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFFFFFFF),
  surfaceContainer: Color(0xFFFFFFFF),
  surfaceContainerHigh: Color(0xFFF1E9E1),
  surfaceContainerHighest: Color(0xFFE8DED4),
  outline: Color(0xFFC9BCB0),
  outlineVariant: Color(0xFFE3D8CD),
);

ThemeData _build(ColorScheme scheme, BurrowColors colors) {
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    extensions: [colors],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surfaceContainer,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4)),
  );
}

final burrowDarkTheme = _build(_darkScheme, BurrowColors.dark);
final burrowLightTheme = _build(_lightScheme, BurrowColors.light);
