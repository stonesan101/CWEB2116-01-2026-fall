import 'package:flutter/material.dart';

import '../../app_routes.dart';
import 'result_screen.dart';
import 'scan_screen.dart';

/// Opens the scanner, then the result for the identified card. Scan Again on
/// the result screen goes straight back to the scanner.
///
/// Shared by every "Start Scanning" button (Home, empty History).
Future<void> startScanFlow(BuildContext context) async {
  while (true) {
    if (!context.mounted) return;
    final card = await Navigator.pushNamed(context, AppRoutes.scan);
    if (!context.mounted || card is! IdentifiedCard) return;

    final scanAgain = await Navigator.pushNamed(
      context,
      AppRoutes.result,
      arguments: ResultScreenArgs(
        imageBytes: card.bytes,
        result: card.result,
        canSave: true,
        saved: card.saved,
        scanId: card.scanId,
      ),
    );
    if (scanAgain != true) return;
  }
}
