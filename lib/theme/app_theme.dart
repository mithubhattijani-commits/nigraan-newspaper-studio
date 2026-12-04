import 'package:flutter/material.dart';

/// Magic Box arrangement/theme: Nigraan red + blue, clean light UI,
/// red centered app bar, rounded cards and fixed bottom navigation.
abstract final class AppTheme {
  static const nigraanRed = Color(0xFFEF0017);
  static const nigraanBlue = Color(0xFF3D5AFE);
  static const nigraanDark = Color(0xFF1A1A2E);
  static const gold = Color(0xFFFFB300);
  // Backwards-compatible names used by editor screens.
  static const seed = nigraanRed;
  static const accent = nigraanBlue;

  static ThemeData get light {
    const scheme = ColorScheme.light(
      primary: nigraanRed,
      secondary: nigraanBlue,
      tertiary: gold,
      surface: Colors.white,
    );
    return _build(scheme, const Color(0xFFF6F6F8));
  }

  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      primary: nigraanRed,
      secondary: nigraanBlue,
      tertiary: gold,
      surface: nigraanDark,
    );
    return _build(scheme, nigraanDark);
  }

  static ThemeData _build(ColorScheme scheme, Color background) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamilyFallback: const [
        'Noto Nastaliq Urdu',
        'Gulzar',
        'Noto Naskh Arabic',
      ],
      appBarTheme: const AppBarTheme(
        backgroundColor: nigraanRed,
        foregroundColor: Colors.white,
        centerTitle: true,
        elevation: 2,
      ),
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: nigraanRed,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: nigraanBlue,
          side: const BorderSide(color: nigraanBlue),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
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
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        selectedItemColor: nigraanRed,
        unselectedItemColor: Colors.grey,
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: true,
      ),
    );
  }
}
