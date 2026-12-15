import 'package:flutter/foundation.dart';

/// A card the user can pick as the right one (Story #58). [id] is the TCGdex
/// id the server knows it by.
@immutable
class CardChoice {
  const CardChoice({
    required this.id,
    required this.name,
    this.setName,
    this.number,
  });

  final String id;
  final String name;
  final String? setName;
  final String? number;

  /// "Test Set · 133", or empty when neither is known.
  String get subtitle => [setName, number].nonNulls.join(' · ');
}

/// The user's answer to "Was this correct?".
@immutable
class ScanFeedback {
  const ScanFeedback.correct() : isCorrect = true, correctedCard = null;

  /// Wrong; [correctedCard] is null when the user wasn't sure which card it is.
  const ScanFeedback.wrong([this.correctedCard]) : isCorrect = false;

  final bool isCorrect;
  final CardChoice? correctedCard;

  /// How History describes the answer.
  String get summary => isCorrect
      ? 'You said: correct'
      : correctedCard == null
      ? 'You said: wrong'
      : 'You said: it was ${correctedCard!.name}';
}
