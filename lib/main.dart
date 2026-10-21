import 'package:flutter/material.dart';
import 'app.dart';
import 'models/app_preferences.dart';

String _resolveBaseUrl() {
  // Override per build to use another server, e.g.
  //   flutter run --dart-define=API_BASE_URL=http://192.168.1.20:8080
  const configured = String.fromEnvironment('API_BASE_URL');
  if (configured.isNotEmpty) {
    return configured;
  }
  // Same address everywhere. On Android (real phone or emulator), first run
  //   adb reverse tcp:8080 tcp:8080
  // so the device's localhost:8080 reaches the server on this computer.
  // (The old emulator-only address 10.0.2.2 failed on real phones.)
  return 'http://localhost:8080';
}

Future<void> main() async {
  // Needed before reading saved preferences from the device.
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await AppPreferences.load();

  runApp(
    ObjectScannerApp(baseUrl: _resolveBaseUrl(), preferences: preferences),
  );
}