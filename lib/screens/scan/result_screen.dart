import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/scan_result.dart';
import '../../theme/app_theme.dart';
import '../../widgets/sign_in_required.dart';
import '../auth/auth_service.dart';

/// What the scanner hands to the result screen through the route arguments.
class ResultScreenArgs {
  const ResultScreenArgs({
    this.imageBytes,
    this.result = ScanResult.placeholder,
  });

  /// The photo the user just captured; kept in memory only.
  final Uint8List? imageBytes;
  final ScanResult result;
}

/// The user's answer to "Was this result correct?".
enum ResultFeedback { correct, incorrect }

/// Shows what the scanner identified: the captured photo, name, confidence,
/// category and description, with feedback and Scan Again.
///
/// Pops with `true` when the user taps Scan Again, and `false` (or nothing)
/// when they are done.
class ResultScreen extends StatefulWidget {
  const ResultScreen({
    super.key,
    required this.authService,
    required this.result,
    this.imageBytes,
  });

  final AuthService authService;
  final ScanResult result;
  final Uint8List? imageBytes;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  /// Results belong to the signed-in user, so check the session first.
  late final Future<bool> _signedIn;

  ResultFeedback? _feedback;

  @override
  void initState() {
    super.initState();
    _signedIn = widget.authService.isLoggedIn();
  }

  void _giveFeedback(ResultFeedback feedback) {
    setState(() => _feedback = feedback);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Thanks for your feedback!')),
      );
  }

  @override
  Widget build(BuildContext context) {
    // Same glow background and transparent header as the Home dashboard.
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.6, -1.1),
          radius: 1.3,
          colors: [AppColors.glow, AppColors.background],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          scrolledUnderElevation: 0,
          leading: IconButton(
            tooltip: 'Back to Home',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(false),
          ),
          title: const Text(
            'Scan Result',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        body: FutureBuilder<bool>(
          future: _signedIn,
          builder: (context, snapshot) {
            // Show nothing until the session check has finished.
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(
                child: CircularProgressIndicator(color: AppColors.yellow),
              );
            }
            // A failed check counts as signed out.
            if (snapshot.data != true) {
              return SignInRequired(
                message: 'Log in to see the results of your scans.',
                onLogIn: () => Navigator.pushNamed(context, AppRoutes.login),
              );
            }
            return _buildResult(context);
          },
        ),
      ),
    );
  }

  Widget _buildResult(BuildContext context) {
    final result = widget.result;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        _CapturedImage(bytes: widget.imageBytes),
        const SizedBox(height: 20),

        // Name and category
        Text(
          result.displayName,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: _CategoryChip(category: result.category),
        ),
        const SizedBox(height: 20),

        _ConfidenceCard(result: result),
        const SizedBox(height: 16),

        _Panel(
          title: 'Description',
          child: Text(
            result.description.trim().isEmpty
                ? 'No description available yet.'
                : result.description,
            style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
        ),
        const SizedBox(height: 16),

        _Panel(
          title: 'Was this result correct?',
          child: _FeedbackButtons(
            selected: _feedback,
            onSelected: _giveFeedback,
          ),
        ),
        const SizedBox(height: 24),

        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.yellow,
            foregroundColor: AppColors.surface,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.camera_alt),
          label: const Text('Scan Again'),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// The captured photo, or a placeholder when there is none.
class _CapturedImage extends StatelessWidget {
  const _CapturedImage({required this.bytes});

  final Uint8List? bytes;

  @override
  Widget build(BuildContext context) {
    final image = bytes;
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 280,
        child: image == null || image.isEmpty
            ? const _ImagePlaceholder()
            : Image.memory(
                image,
                fit: BoxFit.contain,
                semanticLabel: 'Captured photo',
                // A corrupt photo shows the placeholder instead of crashing.
                errorBuilder: (_, _, _) => const _ImagePlaceholder(),
              ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.image_not_supported_outlined,
            size: 48,
            color: AppColors.textSecondary,
          ),
          SizedBox(height: 8),
          Text(
            'No photo available',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.category});

  final String category;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.yellow),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.style, size: 16, color: AppColors.yellow),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              category.trim().isEmpty ? 'Uncategorized' : category,
              style: const TextStyle(
                color: AppColors.yellow,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfidenceCard extends StatelessWidget {
  const _ConfidenceCard({required this.result});

  final ScanResult result;

  Color get _levelColor => switch (result.confidenceLevel) {
    ConfidenceLevel.high => AppColors.online,
    ConfidenceLevel.medium => AppColors.yellow,
    ConfidenceLevel.low => AppColors.red,
  };

  @override
  Widget build(BuildContext context) {
    final percent = result.confidencePercent;
    return _Panel(
      title: 'Confidence',
      trailing: Text(
        '$percent%',
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.bold,
        ),
      ),
      child: Semantics(
        label: 'Confidence $percent percent, ${result.confidenceLevel.label}',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 10,
                color: _levelColor,
                backgroundColor: AppColors.background,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              result.confidenceLevel.label,
              style: TextStyle(color: _levelColor),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedbackButtons extends StatelessWidget {
  const _FeedbackButtons({required this.selected, required this.onSelected});

  final ResultFeedback? selected;
  final ValueChanged<ResultFeedback> onSelected;

  @override
  Widget build(BuildContext context) {
    Widget button(ResultFeedback value, IconData icon, String label) {
      final isSelected = selected == value;
      return Expanded(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: isSelected
                ? AppColors.surface
                : AppColors.textPrimary,
            backgroundColor: isSelected ? AppColors.yellow : null,
            side: BorderSide(
              color: isSelected ? AppColors.yellow : AppColors.textSecondary,
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          onPressed: () => onSelected(value),
          icon: Icon(icon),
          label: Text(label),
        ),
      );
    }

    return Row(
      children: [
        button(ResultFeedback.correct, Icons.thumb_up_alt_outlined, 'Yes'),
        const SizedBox(width: 12),
        button(ResultFeedback.incorrect, Icons.thumb_down_alt_outlined, 'No'),
      ],
    );
  }
}

/// Dark rounded card with a title, matching the dashboard cards.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
