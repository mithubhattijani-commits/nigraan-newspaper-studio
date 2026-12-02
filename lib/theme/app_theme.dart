import 'package:flutter/material.dart';

/// Material 3 theme: deep newspaper green + masthead red accent.
abstract final class AppTheme {
  static const seed = Color(0xFF0B5136);
  static const accent = Color(0xFFB71C1C);
  static const gold = Color(0xFFC9A227);

  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      secondary: accent,
      tertiary: gold,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      // Bundled OFL Urdu fonts (see assets/licenses/).
      fontFamilyFallback: const [
        'Noto Nastaliq Urdu',
        'Gulzar',
        'Noto Naskh Arabic',
      ],
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        centerTitle: true,
      ),
      cardTheme: CardThemeData(
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
      ),
    );
  }
}
