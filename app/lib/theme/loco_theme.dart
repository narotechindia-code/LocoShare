import 'package:flutter/material.dart';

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
  ];
}

class LocoTheme {
  static ThemeData light(Color accent) {
    final softAccent = Color.lerp(accent, Colors.white, 0.72)!;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'CalSans',
      scaffoldBackgroundColor: LocoColors.warmBackground,
      colorScheme: ColorScheme.light(
        primary: accent,
        onPrimary: LocoColors.mainText,
        secondary: softAccent,
        onSecondary: LocoColors.mainText,
        surface: LocoColors.cardBackground,
        onSurface: LocoColors.mainText,
        error: LocoColors.error,
        outline: LocoColors.borders,
      ),
      cardTheme: CardThemeData(
        color: LocoColors.cardBackground,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: LocoColors.borders, width: 1),
        ),
        margin: EdgeInsets.zero,
      ),
      dividerColor: LocoColors.borders,
      appBarTheme: const AppBarTheme(
        backgroundColor: LocoColors.warmBackground,
        foregroundColor: LocoColors.mainText,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      textTheme: _textTheme(LocoColors.mainText, LocoColors.secondaryText),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: LocoColors.mainText,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 15,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: LocoColors.mainText,
          side: const BorderSide(color: LocoColors.borders),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: LocoColors.cardBackground,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: LocoColors.borders),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: LocoColors.borders),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.8),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }

  static ThemeData dark(Color accent) {
    final softAccent = Color.lerp(accent, LocoColors.darkCard, 0.82)!;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'CalSans',
      scaffoldBackgroundColor: LocoColors.darkBackground,
      colorScheme: ColorScheme.dark(
        primary: accent,
        onPrimary: LocoColors.mainText,
        secondary: softAccent,
        onSecondary: LocoColors.darkText,
        surface: LocoColors.darkCard,
        onSurface: LocoColors.darkText,
        error: LocoColors.error,
        outline: LocoColors.darkBorder,
      ),
      cardTheme: CardThemeData(
        color: LocoColors.darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: LocoColors.darkBorder, width: 1),
        ),
        margin: EdgeInsets.zero,
      ),
      dividerColor: LocoColors.darkBorder,
      appBarTheme: const AppBarTheme(
        backgroundColor: LocoColors.darkBackground,
        foregroundColor: LocoColors.darkText,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      textTheme: _textTheme(LocoColors.darkText, LocoColors.darkSecondaryText),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: LocoColors.mainText,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 15,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: LocoColors.darkText,
          side: const BorderSide(color: LocoColors.darkBorder),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'CalSans',
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: LocoColors.darkSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: LocoColors.darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: LocoColors.darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.8),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }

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
