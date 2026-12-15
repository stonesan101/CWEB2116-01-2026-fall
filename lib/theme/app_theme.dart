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

  /// Drop shadow under raised cards.
  static const shadow = Colors.black;
}

/// Shared text sizes so screens don't hard-code font sizes.
abstract final class AppTextStyles {
  /// App bar titles such as "Scan Result".
  static const screenTitle = TextStyle(fontSize: 24, fontWeight: FontWeight.bold);

  /// Titles of the dark panels (Confidence, Description, ...).
  static const panelTitle = TextStyle(
    color: AppColors.textPrimary,
    fontSize: 16,
    fontWeight: FontWeight.bold,
  );

  /// Body text inside panels.
  static const body = TextStyle(color: AppColors.textSecondary, height: 1.4);

  /// Small label under the card name, e.g. "151 · 025/165".
  static const subtitle = TextStyle(
    color: AppColors.textSecondary,
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );

  /// Small bold label on a colored badge, e.g. "Not sure about this one".
  static const badge = TextStyle(
    color: AppColors.textPrimary,
    fontWeight: FontWeight.w600,
  );

  /// Small note under a value, e.g. "TCGplayer market price".
  static const caption = TextStyle(
    color: AppColors.textSecondary,
    fontSize: 12,
    fontStyle: FontStyle.italic,
  );

  /// A choice in a pick list, e.g. "Poké Ball pattern".
  static const option = TextStyle(color: AppColors.textPrimary, fontSize: 16);

  /// A price next to a choice, e.g. "$0.30".
  static const price = TextStyle(
    color: AppColors.yellow,
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );
}

abstract final class AppShapes {
  /// Rounded card with a faint light edge so dark panels read as raised.
  static final card = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
  );

  /// Bottom sheets, rounded at the top like the cards.
  static const sheet = RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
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
