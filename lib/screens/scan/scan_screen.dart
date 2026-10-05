import 'package:flutter/material.dart';

import 'camera_capture_page.dart';

/// Opened by Home's "Start Scanning" button.
///
/// Shows the card-scanning camera and closes with the [CapturedCard] once the
/// user taps "Use This Card".
class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CameraCapturePage(
      onSubmit: (CapturedCard card) {
        // TODO: hand `card.bytes` to the matching pipeline (identify API).
        debugPrint('Captured ${card.bytes.lengthInBytes} bytes for lookup.');
        Navigator.of(context).pop(card);
      },
    );
  }
}
