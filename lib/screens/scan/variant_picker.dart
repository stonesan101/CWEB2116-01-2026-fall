import 'package:flutter/material.dart';

import '../../services/card_details_api.dart';
import '../../theme/app_theme.dart';

/// Asks which printed version of the card the user has: Normal, Reverse
/// Holo, Poké Ball pattern, ... (Story #94). Each version shows its price,
/// and [selected] is marked.
///
/// Gives the chosen version, or null when the user skips (Skip, the close
/// button, a tap outside or Back).
Future<CardVariant?> showVariantPicker(
  BuildContext context, {
  required List<CardVariant> variants,
  CardVariant? selected,
}) =>
    showModalBottomSheet<CardVariant>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: AppShapes.sheet,
      builder: (_) => _VariantPicker(variants: variants, selected: selected),
    );

class _VariantPicker extends StatelessWidget {
  const _VariantPicker({required this.variants, required this.selected});

  final List<CardVariant> variants;
  final CardVariant? selected;

  @override
  Widget build(BuildContext context) {
    // SafeArea keeps Skip above the Android navigation bar.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Which version is your card?',
                      style: AppTextStyles.panelTitle,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Skip',
                    color: AppColors.textSecondary,
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Text(
                'Prices differ between versions. Pick the one you scanned.',
                style: AppTextStyles.body,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final variant in variants)
                      _VariantTile(
                        variant: variant,
                        selected: variant.label == selected?.label,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Skip'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One version with its price below it; the current choice has a yellow
/// check.
class _VariantTile extends StatelessWidget {
  const _VariantTile({required this.variant, required this.selected});

  final CardVariant variant;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final price = variant.price;
    return ListTile(
      selected: selected,
      selectedTileColor: AppColors.background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(
        selected ? Icons.check_circle : Icons.radio_button_unchecked,
        color: selected ? AppColors.yellow : AppColors.textSecondary,
      ),
      title: Text(variant.label, style: AppTextStyles.option),
      // Under the name, so long names keep the full width on small phones.
      subtitle: Text(
        price?.formatted ?? 'No price',
        style: price == null ? AppTextStyles.caption : AppTextStyles.price,
      ),
      onTap: () => Navigator.of(context).pop(variant),
    );
  }
}
