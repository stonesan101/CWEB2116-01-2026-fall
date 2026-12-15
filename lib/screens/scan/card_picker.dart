import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/scan_feedback.dart';
import '../../services/feedback_api.dart';
import '../../theme/app_theme.dart';
import '../../widgets/spinning_poke_ball.dart';

/// Asks which card it really is, after the user said a result was wrong
/// (Story #58). Picking a card gives a wrong answer with that card, Not sure
/// gives one without a card, and Cancel gives null.
Future<ScanFeedback?> showCardPicker(BuildContext context, CardSearcher? search) =>
    showModalBottomSheet<ScanFeedback>(
      context: context,
      isScrollControlled: true,
      // Keeps the top (and Cancel) below the status bar.
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: AppShapes.sheet,
      builder: (_) => _CardPicker(search: search),
    );

class _CardPicker extends StatefulWidget {
  const _CardPicker({required this.search});

  final CardSearcher? search;

  @override
  State<_CardPicker> createState() => _CardPickerState();
}

class _CardPickerState extends State<_CardPicker> {
  static const _minLength = 2;
  static const _debounce = Duration(milliseconds: 300);

  Timer? _timer;
  String _query = '';
  Future<List<CardChoice>>? _results;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _query = text.trim();
    if (_query.length < _minLength) {
      setState(() => _results = null);
      return;
    }
    _timer = Timer(_debounce, _search);
  }

  void _search() {
    // FutureBuilder shows a failure; it isn't an uncaught error.
    final results = widget.search!(_query)..ignore();
    setState(() {
      _results = results;
    });
  }

  @override
  Widget build(BuildContext context) {
    final search = widget.search;
    // Stays above the keyboard and the Android nav bar (PR #85 review).
    final media = MediaQuery.of(context);
    final bottom = media.viewInsets.bottom + media.padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (media.size.height - bottom - media.padding.top) * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Which card is it?', style: AppTextStyles.panelTitle),
                ),
                IconButton(
                  tooltip: 'Cancel',
                  color: AppColors.textSecondary,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            if (search == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  "Card search isn't available yet. Tap Not sure to tell us "
                  'this result was wrong.',
                  style: AppTextStyles.body,
                ),
              )
            else ...[
              TextField(
                autofocus: true,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: AppTextStyles.option,
                cursorColor: AppColors.yellow,
                decoration: const InputDecoration(
                  hintText: 'Search by card name',
                  hintStyle: AppTextStyles.body,
                  prefixIcon: Icon(Icons.search, color: AppColors.textSecondary),
                  filled: true,
                  fillColor: AppColors.background,
                  border: OutlineInputBorder(borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(child: _resultsView()),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.textPrimary,
                side: const BorderSide(color: AppColors.textSecondary),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () =>
                  Navigator.of(context).pop(const ScanFeedback.wrong()),
              child: const Text('Not sure'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultsView() {
    final results = _results;
    if (results == null) {
      return const _Note('Type at least two letters of the card name.');
    }
    return FutureBuilder<List<CardChoice>>(
      future: results,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: SpinningPokeBall(size: 48, period: Duration(seconds: 2)),
            ),
          );
        }
        if (snapshot.hasError) {
          final error = snapshot.error;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Note(error is FeedbackException
                  ? error.message
                  : 'Cards could not be searched.'),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppColors.yellow),
                onPressed: _search,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          );
        }
        final cards = snapshot.data!;
        if (cards.isEmpty) return const _Note('No cards found.');
        return ListView.builder(
          shrinkWrap: true,
          itemCount: cards.length,
          itemBuilder: (context, i) {
            final card = cards[i];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(card.name, style: AppTextStyles.option),
              subtitle: card.subtitle.isEmpty
                  ? null
                  : Text(card.subtitle, style: AppTextStyles.body),
              onTap: () => Navigator.of(context).pop(ScanFeedback.wrong(card)),
            );
          },
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(text, style: AppTextStyles.body, textAlign: TextAlign.center),
      );
}
