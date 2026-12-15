import 'package:material_ui/material_ui.dart';

/// Spacing scale (logical pixels). Every layout uses these, never raw numbers.
abstract final class DsSpace {
  static const double x1 = 4;
  static const double x2 = 8;
  static const double x3 = 12;
  static const double x4 = 16;
  static const double x5 = 24;
  static const double x6 = 32;
  static const double x7 = 48;
}

abstract final class DsRadius {
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
}

abstract final class DsFont {
  static const String ui = 'Inter';
  static const String mono = 'JetBrainsMono';
}

abstract final class DsMotion {
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration base = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 420);
  static const Curve ease = Curves.easeOutCubic;
}

/// One complete colour set. Dark is the default; light shares every role.
class DsPalette {
  const DsPalette({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.raised,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.onAccent,
    required this.info,
    required this.violet,
    required this.warn,
    required this.error,
    required this.ok,
  });

  final Brightness brightness;
  final Color bg;
  final Color surface;
  final Color raised;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color muted;

  /// Decorative only (hairlines, disabled glyphs). Never used for text that must be read.
  final Color faint;
  final Color accent;
  final Color onAccent;
  final Color info;
  final Color violet;
  final Color warn;
  final Color error;
  final Color ok;

  static const dark = DsPalette(
    brightness: Brightness.dark,
    bg: Color(0xFF080B0D),
    surface: Color(0xFF0F1417),
    raised: Color(0xFF151B1F),
    border: Color(0xFF222B31),
    borderStrong: Color(0xFF2F3A42),
    text: Color(0xFFE8EEF1),
    muted: Color(0xFF93A1AB),
    faint: Color(0xFF5E6C76),
    accent: Color(0xFF2DD4BF),
    onAccent: Color(0xFF04201C),
    info: Color(0xFF60A5FA),
    violet: Color(0xFFA78BFA),
    warn: Color(0xFFF5B342),
    error: Color(0xFFF87171),
    ok: Color(0xFF4ADE80),
  );

  static const light = DsPalette(
    brightness: Brightness.light,
    bg: Color(0xFFF6F8F9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFF0F3F5),
    border: Color(0xFFDDE3E7),
    borderStrong: Color(0xFFC4CDD3),
    text: Color(0xFF0E1417),
    muted: Color(0xFF56646E),
    faint: Color(0xFF9AA7B0),
    accent: Color(0xFF0F766E),
    onAccent: Color(0xFFFFFFFF),
    info: Color(0xFF1D4ED8),
    violet: Color(0xFF6D28D9),
    warn: Color(0xFF92400E),
    error: Color(0xFFB91C1C),
    ok: Color(0xFF15803D),
  );
}
