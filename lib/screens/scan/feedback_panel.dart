import 'package:flutter/material.dart';

import '../../models/scan_feedback.dart';
import '../../theme/app_theme.dart';
import '../../widgets/spinning_poke_ball.dart';

/// Yes and No for "Was this correct?", the saved answer, and the saving and
/// failed states (Story #58).
class FeedbackPanel extends StatelessWidget {
  const FeedbackPanel({
    super.key,
    required this.saved,
    required this.saving,
    required this.error,
    required this.onAnswer,
    required this.onRetry,
  });

  final ScanFeedback? saved;
  final bool saving;

  /// Why the last answer wasn't saved; it is kept for [onRetry].
  final String? error;
  final ValueChanged<bool> onAnswer;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    Widget button(bool correct, IconData icon, String label) {
      final selected = saved?.isCorrect == correct;
      return Expanded(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor:
                selected ? AppColors.surface : AppColors.textPrimary,
            backgroundColor: selected ? AppColors.yellow : null,
            side: BorderSide(
              color: selected ? AppColors.yellow : AppColors.textSecondary,
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          onPressed: saving ? null : () => onAnswer(correct),
          icon: Icon(icon),
          label: Text(label),
        ),
      );
    }

    final message = error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            button(true, Icons.thumb_up_alt_outlined, 'Yes'),
            const SizedBox(width: 12),
            button(false, Icons.thumb_down_alt_outlined, 'No'),
          ],
        ),
        if (saving)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Row(
              children: [
                SpinningPokeBall(size: 28, period: Duration(seconds: 2)),
                SizedBox(width: 12),
                Flexible(
                  child: Text('Saving your answer…', style: AppTextStyles.body),
                ),
              ],
            ),
          )
        else if (message != null) ...[
          const SizedBox(height: 12),
          Text(message, style: AppTextStyles.body.copyWith(color: AppColors.red)),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: AppColors.yellow),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ] else if (saved != null) ...[
          const SizedBox(height: 12),
          Text(saved!.summary, style: AppTextStyles.body),
        ],
      ],
    );
  }
}

/// Shown next to the category when the scanner isn't sure (Story #58).
class LowConfidenceBadge extends StatelessWidget {
  const LowConfidenceBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: AppColors.red,
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.help_outline, size: 16, color: AppColors.textPrimary),
          SizedBox(width: 6),
          Flexible(
            child: Text('Not sure about this one', style: AppTextStyles.badge),
          ),
        ],
      ),
    );
  }
}
