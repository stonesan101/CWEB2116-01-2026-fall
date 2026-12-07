import 'package:flutter/material.dart';

import 'app.dart';
import 'models/app_preferences.dart';
import 'config/app_config.dart';

Future<void> main() async {
  // Needed before reading saved preferences from the device.
  WidgetsFlutterBinding.ensureInitialized();
  AppConfig.validate();
  final preferences = await AppPreferences.load();

  runApp(
    ObjectScannerApp(baseUrl: AppConfig.apiBaseUrl, preferences: preferences),
  );
}
