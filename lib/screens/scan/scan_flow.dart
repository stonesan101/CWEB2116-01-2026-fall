import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/scan_result.dart';
import 'camera_capture_page.dart';
import 'result_screen.dart';

/// Opens the scanner, then the result for the captured card. Scan Again on
/// the result screen goes straight back to the scanner.
///
/// Shared by every "Start Scanning" button (Home, empty History).
Future<void> startScanFlow(BuildContext context) async {
  while (true) {
    if (!context.mounted) return;
    final card = await Navigator.pushNamed(context, AppRoutes.scan);
    if (!context.mounted || card is! CapturedCard) return;

    // Placeholder result until the identify API is connected.
    final scanAgain = await Navigator.pushNamed(
      context,
      AppRoutes.result,
      arguments: ResultScreenArgs(
        imageBytes: card.bytes,
        result: ScanResult.placeholder,
      ),
    );
    if (scanAgain != true) return;
  }
}
