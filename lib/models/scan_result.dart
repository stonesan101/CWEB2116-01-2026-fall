import 'package:flutter/foundation.dart';

/// What the result screen shows about one identified object.
///
/// UI-safe on purpose: it holds only what the user should see. Server IDs,
/// endpoints, model versions and raw responses stay in the API layer.
/// [cardId] is only used to look up the card's details; it is never shown.
@immutable
class ScanResult {
  const ScanResult({
    required this.objectName,
    required this.confidence,
    required this.category,
    required this.description,
    this.cardId,
    this.known = true,
    this.lowConfidence = false,
  });

  /// Mock result used until the identify API is connected.
  static const placeholder = ScanResult(
    objectName: 'Pikachu',
    confidence: 0.93,
    category: 'Pokémon Card',
    // User-facing text: no mention of APIs, servers or other internals.
    description:
        'An Electric-type Pokémon card. Card details such as set, rarity and '
        'number will appear here soon.',
  );

  final String objectName;

  /// Model confidence from 0.0 to 1.0.
  final double confidence;
  final String category;
  final String description;

  /// TCGdex id of the matched card (Story #53), or null when there is no
  /// card to look up.
  final String? cardId;

  /// False when the scanner couldn't recognise the card; the Result screen
  /// then offers a retake instead of a result.
  final bool known;

  /// True when the confidence is below the active model's threshold, so the
  /// app says it isn't sure (Story #58).
  final bool lowConfidence;

  /// Name to show; never blank.
  String get displayName =>
      objectName.trim().isEmpty ? 'Unknown object' : objectName.trim();

  /// Confidence as a whole percentage, clamped to 0-100. A missing (NaN)
  /// value counts as 0% so bad data never looks like a confident result.
  int get confidencePercent {
    if (confidence.isNaN) return 0;
    return (confidence.clamp(0.0, 1.0) * 100).round();
  }

  ConfidenceLevel get confidenceLevel {
    final percent = confidencePercent;
    if (percent >= 80) return ConfidenceLevel.high;
    if (percent >= 50) return ConfidenceLevel.medium;
    return ConfidenceLevel.low;
  }
}

enum ConfidenceLevel {
  high('High confidence'),
  medium('Medium confidence'),
  low('Low confidence - try scanning again');

  const ConfidenceLevel(this.label);

  final String label;
}
