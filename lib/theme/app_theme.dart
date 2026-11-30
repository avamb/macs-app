import 'package:flutter/material.dart';

/// Colours copied from arena-site `src/styles/tokens.css`.
class Tokens {
  static const logo = Color(0xFF001489);

  // Light
  static const bg = Color(0xFFF6F7FB);
  static const surface = Color(0xFFFCFCFE);
  static const surface2 = Color(0xFFEDEFF6);
  static const fg = Color(0xFF0B1020);
  static const fg2 = Color(0xFF4D536B);
  static const line = Color(0xFFDDE0EB);
  static const accent = Color(0xFF001489);
  static const accentFg = Color(0xFFF7F8FF);
  static const accentSoft = Color(0xFFE7EAF9);

  // Dark
  static const darkBg = Color(0xFF0B1020);
  static const darkSurface = Color(0xFF121831);
  static const darkSurface2 = Color(0xFF182043);
  static const darkFg = Color(0xFFEEF0F8);
  static const darkFg2 = Color(0xFFB2B7D0);
  static const darkLine = Color(0xFF242D4F);
  static const darkAccent = Color(0xFF6F8CFF);
  static const darkAccentFg = Color(0xFF0B1020);
  static const darkAccentSoft = Color(0xFF1A2452);

  // Scan results: the same in both themes so a result is recognised at once.
  static const resultGreen = Color(0xFF15803D);
  static const resultRed = Color(0xFFB91C1C);
  static const resultYellow = Color(0xFFFBBF24);
  static const onResultDark = Color(0xFF1A1300);
  static const error = Color(0xFFB91C1C);

  /// Smallest touch target (dp) of any interactive control.
  static const minTouch = Size(48, 48);
}

class AppTheme {
  static ThemeData light() => _build(
        const ColorScheme(
          brightness: Brightness.light,
          primary: Tokens.accent,
          onPrimary: Tokens.accentFg,
          primaryContainer: Tokens.accentSoft,
          onPrimaryContainer: Tokens.accent,
          secondary: Color(0xFF0F9F9A),
          onSecondary: Colors.white,
          error: Tokens.error,
          onError: Colors.white,
          surface: Tokens.surface,
          onSurface: Tokens.fg,
          onSurfaceVariant: Tokens.fg2,
          surfaceContainerHighest: Tokens.surface2,
          outline: Tokens.line,
          outlineVariant: Tokens.line,
        ),
        Tokens.bg,
      );

  static ThemeData dark() => _build(
        const ColorScheme(
          brightness: Brightness.dark,
          primary: Tokens.darkAccent,
          onPrimary: Tokens.darkAccentFg,
          primaryContainer: Tokens.darkAccentSoft,
          onPrimaryContainer: Tokens.darkFg,
          secondary: Color(0xFF2DD4C8),
          onSecondary: Tokens.darkAccentFg,
          error: Color(0xFFF87171),
          onError: Tokens.darkAccentFg,
          surface: Tokens.darkSurface,
          onSurface: Tokens.darkFg,
          onSurfaceVariant: Tokens.darkFg2,
          surfaceContainerHighest: Tokens.darkSurface2,
          outline: Tokens.darkLine,
          outlineVariant: Tokens.darkLine,
        ),
        Tokens.darkBg,
      );

  static ThemeData _build(ColorScheme scheme, Color background) => ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: background,
        // System fonts on every platform (no bundled font).
        visualDensity: VisualDensity.adaptivePlatformDensity,
        appBarTheme: AppBarTheme(
          backgroundColor: background,
          foregroundColor: scheme.onSurface,
          elevation: 0,
          scrolledUnderElevation: 1,
        ),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(minimumSize: Tokens.minTouch)),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch)),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(minimumSize: Tokens.minTouch)),
        cardTheme: CardThemeData(
          color: scheme.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: scheme.outline),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: scheme.surface,
          indicatorColor: scheme.primaryContainer,
        ),
      );
}
