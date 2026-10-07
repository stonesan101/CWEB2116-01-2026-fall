import 'package:flutter/material.dart';

/// Shared palette so every screen uses the same Pokémon-inspired colors.
abstract final class AppColors {
  static const background = Color(0xFF0F1229);
  static const surface = Color(0xFF212550);
  static const red = Color(0xFFE3350D);
  static const blue = Color(0xFF3B4CCA);
  static const blueDark = Color(0xFF2A3A9E);
  static const yellow = Color(0xFFFFCB05);
  static const textPrimary = Colors.white;
  static const textSecondary = Color(0xFFD9E1FF);
  static const online = Color(0xFF4CAF50);

  /// Lighter indigo used for the soft glow behind the dashboard.
  static const glow = Color(0xFF262C78);
}

abstract final class AppShapes {
  /// Rounded card with a faint light edge so dark panels read as raised.
  static final card = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
  );
}

abstract final class AppTheme {
  static final ThemeData light = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFFE53935),
      secondary: const Color(0xFFFFCB05),
      brightness: Brightness.light,
    ),
  );
}
