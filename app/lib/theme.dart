import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Plico design tokens, from the owner's brand board: a deep navy UI, a coral
/// brand colour, an amber primary action, cream for warm light, emerald for
/// "cleared". The names stay role-based so every screen picks them up.
abstract final class C {
  // Navy surfaces, darkest first.
  static const canvas = Color(0xFF070B17); // nav rail, behind everything
  static const background = Color(0xFF11182B); // app background
  static const surface1 = Color(0xFF151D33); // panels
  static const surface2 = Color(0xFF1C2640); // raised: sheets, dialogs, inputs
  static const surface3 = Color(0xFF2A3552); // hover, tracks
  static const border = Color(0x17F4EDDB); // cream at 9%
  static const borderStrong = Color(0x29F4EDDB); // cream at 16%

  // Brand.
  static const navy = Color(0xFF12203B); // the P on light surfaces
  static const navyOnDark = Color(0xFF4A6196); // the P on dark surfaces
  static const brand = Color(0xFFE67354); // coral: wordmark, brand moments
  static const peach = Color(0xFFF6AE73);
  static const cream = Color(0xFFF4EDDB);
  static const onCream = Color(0xFF12203B);

  // Signals.
  static const amber = Color(0xFFFCA845); // the primary action
  static const amberLight = Color(0xFFFFC37A);
  static const onAmber = Color(0xFF2B1600);
  static const emerald = Color(0xFF109B72); // cleared, correct
  static const emeraldLight = Color(0xFF3CCB9A);
  static const coral = Color(0xFFEF5A4C); // errors, muted mic, destructive
  static const sky = Color(0xFF7CC4F2);
  static const rose = Color(0xFFFFBCB0);

  // Ink.
  static const text = Color(0xFFF5F2EA); // cream-tinted white
  static const subtle = Color(0xFFA9B0C2);
  static const muted = Color(0xFF737D96);
}

abstract final class R {
  static const sm = 4.0;
  static const base = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

String? get _devanagari => GoogleFonts.notoSansDevanagari().fontFamily;

/// Display sizes (20 and up) use Lexend, the brand face; everything smaller
/// uses Figtree, which stays clear at small sizes.
const _displayFrom = 20.0;

TextStyle sans({
  double size = 14,
  FontWeight weight = FontWeight.w400,
  Color color = C.text,
  double? height,
  double? spacing,
}) {
  final display = size >= _displayFrom;
  final base = display
      ? GoogleFonts.lexend(
          fontSize: size,
          fontWeight: weight,
          color: color,
          height: height ?? (size >= 28 ? 1.12 : 1.2),
          letterSpacing: spacing ?? (size >= 28 ? -0.02 * size : -0.01 * size),
        )
      : GoogleFonts.figtree(
          fontSize: size,
          fontWeight: weight,
          color: color,
          height: height,
          letterSpacing: spacing,
        );
  final fallback = _devanagari;
  return fallback == null ? base : base.copyWith(fontFamilyFallback: [fallback]);
}

TextStyle mono({double size = 12, Color color = C.text, FontWeight weight = FontWeight.w400}) =>
    GoogleFonts.jetBrainsMono(fontSize: size, color: color, fontWeight: weight);

/// A small label: the body face a step smaller, sentence case, untracked.
TextStyle label({Color color = C.subtle, double size = 12}) =>
    sans(size: size, weight: FontWeight.w600, color: color);

/// The Plico wordmark, set in the brand face.
TextStyle wordmark({double size = 22}) =>
    GoogleFonts.lexend(fontSize: size, fontWeight: FontWeight.w700, color: C.brand, letterSpacing: -0.02 * size);

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: C.amber,
      onPrimary: C.onAmber,
      secondary: C.emerald,
      onSecondary: Color(0xFF00241A),
      tertiary: C.brand,
      error: C.coral,
      surface: C.background,
      onSurface: C.text,
    ),
    scaffoldBackgroundColor: C.background,
  );
  return base.copyWith(
    textTheme: GoogleFonts.figtreeTextTheme(base.textTheme).apply(
      bodyColor: C.text,
      displayColor: C.text,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: C.surface2,
      contentTextStyle: sans(size: 14),
      behavior: SnackBarBehavior.floating,
      actionTextColor: C.amberLight,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: C.surface1,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.xl)),
      ),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: C.surface2),
    inputDecorationTheme: const InputDecorationTheme(
      border: InputBorder.none,
      hintStyle: TextStyle(color: C.muted),
    ),
  );
}
