import 'package:flutter/material.dart';
import 'app.dart';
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

void main() {
  runApp(ObjectScannerApp(baseUrl: _resolveBaseUrl()));
}