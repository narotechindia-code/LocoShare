import 'package:flutter/material.dart';
import '../models/models.dart';

class LocoColors {
  static const Color primaryYellow = Color(0xFFFFD54F);
  static const Color softYellow = Color(0xFFFFF1B8);
  static const Color warmBackground = Color(0xFFFFFDF7);
  static const Color cardBackground = Color(0xFFFFFFFF);
  static const Color mainText = Color(0xFF171717);
  static const Color secondaryText = Color(0xFF686868);
  static const Color borders = Color(0xFFEAE6DA);
  static const Color success = Color(0xFF188038);
  static const Color error = Color(0xFFD93025);

  // Dark theme tokens
  static const Color darkBackground = Color(0xFF141310);
  static const Color darkCard = Color(0xFF1F1D18);
  static const Color darkSurface = Color(0xFF28251E);
  static const Color darkText = Color(0xFFF6F3EA);
  static const Color darkSecondaryText = Color(0xFFA8A295);
  static const Color darkBorder = Color(0xFF343028);

  // Pastel category tile colors matching reference
  static const Color videoTileBg = Color(0xFFFFF0F0);
  static const Color videoTileAccent = Color(0xFFE53935);
  static const Color photoTileBg = Color(0xFFEFF6FF);
  static const Color photoTileAccent = Color(0xFF2563EB);
  static const Color historyTileBg = Color(0xFFECFDF5);
  static const Color historyTileAccent = Color(0xFF10B981);
  static const Color filesTileBg = Color(0xFFFFF7ED);
  static const Color filesTileAccent = Color(0xFFF59E0B);

  static const List<Color> accentPresets = [
    Color(0xFFFFD54F), // Mild Yellow (Default)
    Color(0xFF64B5F6), // Sky Blue
    Color(0xFF69D2A8), // Mint Green
    Color(0xFFFF8A65), // Warm Coral
    Color(0xFFB39DDB), // Soft Lavender
    Color(0xFFBD93F9), // Dracula Purple
    Color(0xFFFF79C6), // Dracula Pink
    Color(0xFF50FA7B), // Dracula Green
  ];
}

class _Palette {
  final Color bg;
  final Color card;
  final Color inputFill;
  final Color border;
  final Color text;
  final Color subText;
  final bool isDark;
  const _Palette({
    required this.bg,
    required this.card,
    required this.inputFill,
    required this.border,
    required this.text,
    required this.subText,
    required this.isDark,
  });
}

class LocoTheme {
  static List<BoxShadow> softShadow(
    bool isDark, {
    bool elevated = false,
    Color? accentGlow,
  }) {
    return [
      BoxShadow(
        color: isDark
            ? Colors.black.withValues(alpha: elevated ? 0.58 : 0.42)
            : Colors.black.withValues(alpha: elevated ? 0.12 : 0.065),
        blurRadius: elevated ? 26 : 16,
        spreadRadius: elevated ? -2 : -3,
        offset: Offset(0, elevated ? 10 : 5),
      ),
      if (!isDark)
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.03),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      if (accentGlow != null)
        BoxShadow(
          color: accentGlow.withValues(alpha: isDark ? 0.24 : 0.20),
          blurRadius: 22,
          spreadRadius: -4,
          offset: const Offset(0, 8),
        ),
    ];
  }

  static BoxDecoration elevatedBox({
    required Color color,
    required bool isDark,
    double radius = 18,
    bool elevated = false,
    Color? accentGlow,
    Border? border,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: border,
      boxShadow: softShadow(isDark, elevated: elevated, accentGlow: accentGlow),
    );
  }

  static _Palette paletteFor(LocoThemePreset preset) {
    return switch (preset) {
      LocoThemePreset.snowWhite => const _Palette(
          bg: Color(0xFFF8F9FA),
          card: Color(0xFFFFFFFF),
          inputFill: Color(0xFFFFFFFF),
          border: Color(0xFFE5E7EB),
          text: Color(0xFF111827),
          subText: Color(0xFF6B7280),
          isDark: false,
        ),
      LocoThemePreset.goldenWhite => const _Palette(
          bg: Color(0xFFFFFDF4),
          card: Color(0xFFFFFFFF),
          inputFill: Color(0xFFFFFBF0),
          border: Color(0xFFEAE3CF),
          text: Color(0xFF1B1914),
          subText: Color(0xFF6E6857),
          isDark: false,
        ),
      LocoThemePreset.mildWhite => const _Palette(
          bg: Color(0xFFF2F0EA),
          card: Color(0xFFFAF9F5),
          inputFill: Color(0xFFFAF9F5),
          border: Color(0xFFDFDCD3),
          text: Color(0xFF1F1F1D),
          subText: Color(0xFF6A6862),
          isDark: false,
        ),
      LocoThemePreset.githubDark => const _Palette(
          bg: Color(0xFF0D1117),
          card: Color(0xFF161B22),
          inputFill: Color(0xFF0D1117),
          border: Color(0xFF30363D),
          text: Color(0xFFF0F6FC),
          subText: Color(0xFF8B949E),
          isDark: true,
        ),
      LocoThemePreset.pureDark => const _Palette(
          bg: Color(0xFF000000),
          card: Color(0xFF0E0E11),
          inputFill: Color(0xFF141418),
          border: Color(0xFF232329),
          text: Color(0xFFFFFFFF),
          subText: Color(0xFFA1A1AA),
          isDark: true,
        ),
      LocoThemePreset.draculaDark => const _Palette(
          bg: Color(0xFF282A36),
          card: Color(0xFF343746),
          inputFill: Color(0xFF21222C),
          border: Color(0xFF44475A),
          text: Color(0xFFF8F8F2),
          subText: Color(0xFFBD93F9),
          isDark: true,
        ),
    };
  }

  static ThemeData build(LocoThemePreset preset, Color accent) {
    final pal = paletteFor(preset);
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : const Color(0xFF171717);
    final softAccent = pal.isDark
        ? Color.lerp(accent, pal.card, 0.78)!
        : Color.lerp(accent, Colors.white, 0.78)!;
    final snackBg = pal.isDark ? const Color(0xFF2A2D36) : const Color(0xFF1E2025);

    return ThemeData(
      useMaterial3: true,
      brightness: pal.isDark ? Brightness.dark : Brightness.light,
      fontFamily: 'CalSans',
      scaffoldBackgroundColor: pal.bg,
      colorScheme: (pal.isDark ? ColorScheme.dark : ColorScheme.light)(
        primary: accent,
        onPrimary: onAccent,
        secondary: softAccent,
        onSecondary: pal.text,
        surface: pal.card,
        onSurface: pal.text,
        error: LocoColors.error,
        outline: pal.border,
      ),
      cardTheme: CardThemeData(
        color: pal.card,
        surfaceTintColor: Colors.transparent,
        shadowColor: pal.isDark ? Colors.black : Colors.black.withValues(alpha: 0.24),
        elevation: pal.isDark ? 10 : 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide.none,
        ),
        margin: EdgeInsets.zero,
      ),
      dividerColor: pal.border,
      appBarTheme: AppBarTheme(
        backgroundColor: pal.bg,
        foregroundColor: pal.text,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: snackBg,
        contentTextStyle: const TextStyle(fontFamily: 'CalSans', color: Colors.white),
        behavior: SnackBarBehavior.floating,
        showCloseIcon: true,
        closeIconColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      textTheme: _textTheme(pal.text, pal.subText),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 15,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pal.text,
          side: BorderSide(color: pal.border),
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: pal.inputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: pal.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: pal.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.8),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }

  static ThemeData light(Color accent) => build(LocoThemePreset.goldenWhite, accent);
  static ThemeData dark(Color accent) => build(LocoThemePreset.githubDark, accent);

  static TextTheme _textTheme(Color primary, Color secondary) {
    return TextTheme(
      headlineLarge: TextStyle(fontFamily: 'CalSans', fontSize: 28, fontWeight: FontWeight.w400, color: primary),
      headlineMedium: TextStyle(fontFamily: 'CalSans', fontSize: 22, fontWeight: FontWeight.w400, color: primary),
      titleLarge: TextStyle(fontFamily: 'CalSans', fontSize: 18, fontWeight: FontWeight.w400, color: primary),
      titleMedium: TextStyle(fontFamily: 'CalSans', fontSize: 16, fontWeight: FontWeight.w400, color: primary),
      bodyLarge: TextStyle(fontFamily: 'CalSans', fontSize: 15, fontWeight: FontWeight.w400, color: primary),
      bodyMedium: TextStyle(fontFamily: 'CalSans', fontSize: 13.5, fontWeight: FontWeight.w400, color: secondary),
      labelLarge: TextStyle(fontFamily: 'CalSans', fontSize: 14, fontWeight: FontWeight.w400, color: primary),
    );
  }
}
