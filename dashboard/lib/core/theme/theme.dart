import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Carries the design-system palette through the widget tree.
@immutable
class DsTheme extends ThemeExtension<DsTheme> {
  const DsTheme(this.p);
  final DsPalette p;

  static DsTheme of(BuildContext context) => Theme.of(context).extension<DsTheme>()!;

  @override
  DsTheme copyWith({DsPalette? p}) => DsTheme(p ?? this.p);

  @override
  DsTheme lerp(ThemeExtension<DsTheme>? other, double t) => t < 0.5 ? this : (other as DsTheme? ?? this);
}

TextTheme _textTheme(DsPalette p) {
  TextStyle s(double size, FontWeight w, {Color? c, double? h, double ls = 0}) =>
      TextStyle(fontFamily: DsFont.ui, fontSize: size, fontWeight: w, color: c ?? p.text, height: h, letterSpacing: ls);
  return TextTheme(
    displaySmall: s(30, FontWeight.w700, h: 1.15, ls: -0.6),
    headlineMedium: s(22, FontWeight.w600, h: 1.2, ls: -0.3),
    titleLarge: s(17, FontWeight.w600, h: 1.3, ls: -0.1),
    titleMedium: s(14, FontWeight.w600, h: 1.35),
    bodyLarge: s(14, FontWeight.w400, h: 1.5),
    bodyMedium: s(13, FontWeight.w400, h: 1.5),
    bodySmall: s(12, FontWeight.w400, c: p.muted, h: 1.45),
    labelLarge: s(13, FontWeight.w500, h: 1.2),
    labelMedium: s(12, FontWeight.w500, c: p.muted, h: 1.2, ls: 0.1),
    labelSmall: s(11, FontWeight.w600, c: p.muted, h: 1.2, ls: 0.6),
  );
}

ThemeData buildTheme(DsPalette p) {
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.violet,
    onSecondary: p.onAccent,
    error: p.error,
    onError: p.onAccent,
    surface: p.surface,
    onSurface: p.text,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: p.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.bg,
    fontFamily: DsFont.ui,
    textTheme: _textTheme(p),
    dividerColor: p.border,
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.compact,
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: DsRadius.mdAll)),
        side: WidgetStatePropertyAll(BorderSide(color: p.border)),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent.withValues(alpha: 0.14) : Colors.transparent),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.muted),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: p.accent.withValues(alpha: 0.14),
      surfaceTintColor: Colors.transparent,
      side: BorderSide(color: p.border),
      shape: RoundedRectangleBorder(borderRadius: DsRadius.mdAll),
      checkmarkColor: p.accent,
      labelStyle: TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted),
      secondaryLabelStyle: TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600, color: p.accent),
      showCheckmark: false,
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: p.text, side: BorderSide(color: p.borderStrong), shape: RoundedRectangleBorder(borderRadius: DsRadius.mdAll), textStyle: const TextStyle(fontFamily: DsFont.ui, fontSize: 13, fontWeight: FontWeight.w600)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: p.accent, textStyle: const TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600))),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.accent.withValues(alpha: 0.14),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? p.accent : p.muted)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(fontFamily: DsFont.ui, fontSize: 12, fontWeight: FontWeight.w600, color: s.contains(WidgetState.selected) ? p.text : p.muted)),
    ),
    extensions: [DsTheme(p)],
  );
}

final ThemeData darkTheme = buildTheme(DsPalette.dark);
final ThemeData lightTheme = buildTheme(DsPalette.light);
