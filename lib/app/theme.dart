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
    this.radius = Radii.bubble,
    this.tails = true,
  });

  final Color bubbleOut;
  final Color onBubbleOut;
  final Color bubbleIn;
  final Color onBubbleIn;
  final Color link;
  final Color linkOnBubbleOut;
  final Color muted;
  final double radius;
  final bool tails;
  BorderRadius corners(bool mine, bool tail) => BorderRadius.only(
    topLeft: Radius.circular(radius),
    topRight: Radius.circular(radius),
    bottomLeft: Radius.circular(!mine && tail && tails ? 6 : radius),
    bottomRight: Radius.circular(mine && tail && tails ? 6 : radius),
  );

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
    double? radius,
    bool? tails,
  }) => BurrowColors(
    bubbleOut: bubbleOut ?? this.bubbleOut,
    onBubbleOut: onBubbleOut ?? this.onBubbleOut,
    bubbleIn: bubbleIn ?? this.bubbleIn,
    onBubbleIn: onBubbleIn ?? this.onBubbleIn,
    link: link ?? this.link,
    linkOnBubbleOut: linkOnBubbleOut ?? this.linkOnBubbleOut,
    muted: muted ?? this.muted,
    radius: radius ?? this.radius,
    tails: tails ?? this.tails,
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
      radius: radius + (other.radius - radius) * t,
      tails: t < .5 ? tails : other.tails,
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

/// Радиусы. Правило: край, прилегающий к краю экрана, не скругляется
/// (верхняя плашка — скруглена только снизу, нижняя — только сверху),
/// а всё, что «плавает» и не касается краёв, скруглено целиком.
abstract final class Radii {
  static const bar = 28.0; // верхняя и нижняя плашки
  static const card = 24.0; // плавающие карточки
  static const tile = 22.0; // строки списка чатов
  static const bubble = 20.0;
  static const field = 18.0;
  static const pill = 999.0;

  static const topBar = BorderRadius.vertical(bottom: Radius.circular(bar));
  static const bottomBar = BorderRadius.vertical(top: Radius.circular(bar));
}

InputBorder _field() => const UnderlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(Radii.field)),
  borderSide: BorderSide.none,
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
      toolbarHeight: 64,
      shape: const RoundedRectangleBorder(borderRadius: Radii.topBar),
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    ),
    // Заливное поле: подпись живёт внутри, без рамки и «выреза» под неё.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      border: _field(),
      enabledBorder: _field(),
      focusedBorder: _field(),
      errorBorder: _field(),
      focusedErrorBorder: _field(),
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (states) => TextStyle(color: states.contains(WidgetState.error) ? scheme.error : scheme.primary),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      highlightElevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.tile)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      showDragHandle: true,
      dragHandleColor: scheme.outline,
      shape: const RoundedRectangleBorder(borderRadius: Radii.bottomBar),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
    ),
    // Без «предиктивного» перехода назад на Android: он оставлял навигатор в состоянии
    // «жест назад идёт», и экран переставал реагировать на касания.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card))),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.tile)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
  );
}

final burrowDarkTheme = _build(_darkScheme, BurrowColors.dark);
final burrowLightTheme = _build(_lightScheme, BurrowColors.light);

enum Palette {
  burrow('Нора', 0xffff8a3d),
  rose('Пион', 0xffdb4888),
  violet('Ирис', 0xff8655de),
  ocean('Океан', 0xff2783da),
  mint('Мята', 0xff159477);

  const Palette(this.label, this.rgb);
  final String label;
  final int rgb;
  Color get seed => Color(rgb);

  ColorScheme scheme(bool dark) {
    if (this == burrow) return dark ? _darkScheme : _lightScheme;
    return ColorScheme.fromSeed(seedColor: seed, brightness: dark ? Brightness.dark : Brightness.light);
  }

  BurrowColors colors(bool dark) {
    if (this == burrow) return dark ? BurrowColors.dark : BurrowColors.light;
    final s = scheme(dark);
    final light = scheme(false);
    return BurrowColors(
      bubbleIn: dark ? s.surfaceContainerHigh : Colors.white,
      onBubbleIn: s.onSurface,
      bubbleOut: dark ? s.primary : light.primaryContainer,
      onBubbleOut: light.onPrimaryContainer,
      link: s.primary,
      linkOnBubbleOut: light.onPrimaryContainer,
      muted: s.onSurfaceVariant,
    );
  }
}

ThemeData appearanceTheme({
  required bool dark,
  required Palette palette,
  Palette? bubbles,
  required double radius,
  required bool tails,
}) {
  final base = palette.colors(dark);
  final out = (bubbles ?? palette).colors(dark);
  return _build(
    palette.scheme(dark),
    base.copyWith(
      bubbleOut: out.bubbleOut,
      onBubbleOut: out.onBubbleOut,
      linkOnBubbleOut: out.linkOnBubbleOut,
      radius: radius,
      tails: tails,
    ),
  );
}
