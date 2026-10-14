import 'package:flutter/material.dart';
import 'app.dart';
import 'models/app_preferences.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;

String _resolveBaseUrl() {
  if (kIsWeb) {
    return 'http://localhost:8080';
  }
  if (Platform.isAndroid) {
    return 'http://10.0.2.2:8080';
  }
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