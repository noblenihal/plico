import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Design tokens from the Stitch "Plico" design system.
abstract final class C {
  static const canvas = Color(0xFF090D16);
  static const background = Color(0xFF0B1326);
  static const surface1 = Color(0xFF0F172A);
  static const surface2 = Color(0xFF1E293B);
  static const surface3 = Color(0xFF334155);
  static const border = Color(0x14FFFFFF);
  static const borderStrong = Color(0x1AFFFFFF);

  static const amber = Color(0xFFF59E0B);
  static const amberLight = Color(0xFFFFC174);
  static const emerald = Color(0xFF10B981);
  static const emeraldLight = Color(0xFF4EDEA3);
  static const coral = Color(0xFFEF4444);
  static const sky = Color(0xFF38BDF8);
  static const rose = Color(0xFFFFBCB7);

  static const text = Color(0xFFF8FAFC);
  static const subtle = Color(0xFF94A3B8);
  static const muted = Color(0xFF64748B);
}

abstract final class R {
  static const sm = 4.0;
  static const base = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

String? get _devanagari => GoogleFonts.notoSansDevanagari().fontFamily;

TextStyle sans({
  double size = 14,
  FontWeight weight = FontWeight.w400,
  Color color = C.text,
  double? height,
  double? spacing,
}) {
  final base = GoogleFonts.plusJakartaSans(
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

/// Uppercase operational label, e.g. LANGUAGE, URGENT.
TextStyle label({Color color = C.subtle, double size = 12}) =>
    sans(size: size, weight: FontWeight.w600, color: color, spacing: 1.2);

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: C.amber,
      onPrimary: Color(0xFF2A1700),
      secondary: C.emerald,
      onSecondary: Color(0xFF002113),
      error: C.coral,
      surface: C.background,
      onSurface: C.text,
    ),
    scaffoldBackgroundColor: C.background,
  );
  return base.copyWith(
    textTheme: GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(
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
