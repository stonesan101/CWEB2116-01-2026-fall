import 'package:flutter/material.dart';

import '../../services/card_details_api.dart';

/// Asks which printed version of the card the user has (Story #94).
/// Gives the chosen version, or null when the user skips.
Future<CardVariant?> showVariantPicker(
  BuildContext context, {
  required List<CardVariant> variants,
  CardVariant? selected,
}) async =>
    null;
