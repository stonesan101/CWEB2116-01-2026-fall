import 'package:flutter/foundation.dart';

import 'scan_feedback.dart';
import 'scan_result.dart';

/// One past scan in the user's history.
@immutable
class ScanHistoryEntry {
  const ScanHistoryEntry({
    required this.id,
    required this.result,
    required this.scannedAt,
    this.thumbnail,
    this.feedback,
  });

  /// Internal ID used only to delete the entry. Never shown on screen.
  final String id;
  final ScanResult result;
  final DateTime scannedAt;

  /// Photo bytes when they are already in memory; otherwise the repository
  /// fetches them, so the UI never loads an image URL itself.
  final Uint8List? thumbnail;

  /// The user's answer to "Was this correct?", or null (Story #58).
  final ScanFeedback? feedback;
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Oct 12, 2026 · 3:42 PM"
String formatScanDate(DateTime time) {
  final hour12 = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  final period = time.hour < 12 ? 'AM' : 'PM';
  return '${_months[time.month - 1]} ${time.day}, ${time.year} · '
      '$hour12:$minute $period';
}
