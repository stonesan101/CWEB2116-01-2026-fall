import 'package:flutter/material.dart';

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