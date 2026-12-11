import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/scan_feedback.dart';
import '../../models/scan_result.dart';
import '../../services/card_details_api.dart';
import '../../services/feedback_api.dart';
import '../../services/scan_history_repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/spinning_poke_ball.dart';
import '../auth/auth_service.dart';
import 'card_picker.dart';
import 'feedback_panel.dart';
import 'variant_picker.dart';

/// What the scanner hands to the result screen through the route arguments.
class ResultScreenArgs {
  const ResultScreenArgs({
    this.imageBytes,
    this.result = ScanResult.placeholder,
    this.canSave = false,
    this.saved = false,
    this.scanId,
    this.feedback,
  });

  /// The saved scan on the server, for "Was this correct?" (Story #58).
  final String? scanId;

  /// The answer the user already gave, from History.
  final ScanFeedback? feedback;

  /// The photo the user just captured; kept in memory only.
  final Uint8List? imageBytes;
  final ScanResult result;

  /// True for a new scan, which can be saved to History. False when the
  /// result was opened from History, where it is already saved.
  final bool canSave;

  /// True when the server already saved the new scan (Story #56).
  final bool saved;
}

/// Shows what the scanner identified: the card's picture, name, set and
/// number from TCGdex, the confidence, with feedback and Scan Again.
///
/// When the scanner couldn't recognise the card, or its details can't be
/// looked up, it says so and offers Retake instead (Story #53).
///
/// Guests see the full result too; saving it asks them to log in or create
/// an account first (Story #48).
///
/// Pops with `true` when the user taps Scan Again or Retake, and `false` (or
/// nothing) when they are done.
class ResultScreen extends StatefulWidget {
  const ResultScreen({
    super.key,
    required this.authService,
    required this.result,
    this.imageBytes,
    this.loadCardDetails,
    this.askForVariant = false,
    this.historyRepository,
    this.saved = false,
    this.scanId,
    this.feedback,
    this.saveFeedback,
    this.searchCards,
  });

  final AuthService authService;
  final ScanResult result;
  final Uint8List? imageBytes;

  /// Looks up the matched card; without one a matched card can't be shown.
  final CardDetailsLoader? loadCardDetails;

  /// True for a new scan: when the card has two or more versions, ask
  /// which one it is as soon as its details load (Story #94).
  final bool askForVariant;

  /// Where Save to History stores the scan; the button is hidden when null.
  final ScanHistoryRepository? historyRepository;

  /// Whether the scan is already in History.
  final bool saved;

  /// The saved scan, and the answer already given to "Was this correct?".
  final String? scanId;
  final ScanFeedback? feedback;

  /// Saves an answer; the question is hidden without one (Story #58).
  final FeedbackSaver? saveFeedback;

  /// Finds the right card after a No; null until card search (#57) exists.
  final CardSearcher? searchCards;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

enum _SaveState { idle, saving, saved }

class _ResultScreenState extends State<ResultScreen> {
  /// The matched card's details, when there is a card to look up.
  Future<CardDetails?>? _details;

  /// The version the user picked (Story #94); the first one until then.
  CardVariant? _variant;
  bool _askedVariant = false;

  late _SaveState _save = widget.saved ? _SaveState.saved : _SaveState.idle;

  late String? _scanId = widget.scanId;
  late ScanFeedback? _feedback = widget.feedback;

  /// An answer being saved, or kept for Retry after it failed.
  ScanFeedback? _pending;
  bool _sending = false;
  String? _feedbackError;

  /// A scan that is saved, or can be once the user is signed in.
  bool get _canAskFeedback =>
      widget.saveFeedback != null &&
      (_scanId != null || widget.historyRepository != null);

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  void _loadDetails() {
    final cardId = widget.result.cardId;
    final load = widget.loadCardDetails;
    if (widget.result.known && cardId != null) {
      _details = load == null ? Future.value(null) : _safeLoad(load, cardId);
      if (widget.askForVariant) _details!.then(_offerVariants);
    }
  }

  /// After a new scan, asks once which version it is when there is a
  /// choice. A failed lookup asks nothing.
  void _offerVariants(CardDetails? card) {
    if (!mounted || _askedVariant || card == null || card.variants.length < 2) {
      return;
    }
    _askedVariant = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pickVariant(card);
    });
  }

  /// Opens the version pop-up; skipping it keeps the current version.
  Future<void> _pickVariant(CardDetails card) async {
    final chosen = await showVariantPicker(
      context,
      variants: card.variants,
      selected: _variant ?? card.variants.first,
    );
    if (chosen != null && mounted) setState(() => _variant = chosen);
  }

  void _retryDetails() => setState(_loadDetails);

  /// A loader that throws counts as a failed lookup.
  static Future<CardDetails?> _safeLoad(
      CardDetailsLoader load, String cardId) async {
    try {
      return await load(cardId);
    } catch (_) {
      return null;
    }
  }

  /// Saves the scan to History. Guests are asked to log in or create an
  /// account first, then the save carries on.
  Future<void> _saveScan() async {
    final repository = widget.historyRepository;
    if (repository == null || _save != _SaveState.idle) return;

    // Set before anything is awaited, so a second tap does nothing.
    setState(() => _save = _SaveState.saving);

    final signedIn =
        await widget.authService.isLoggedIn() ||
        (mounted && await _askToLogIn());
    if (!mounted) return;
    if (!signedIn) {
      setState(() => _save = _SaveState.idle);
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      _scanId = (await repository.saveScan(
        widget.result,
        thumbnail: widget.imageBytes,
      )).id;
      message = 'Saved to History';
      if (mounted) setState(() => _save = _SaveState.saved);
    } on ScanHistoryException catch (e) {
      message = e.message;
      if (mounted) setState(() => _save = _SaveState.idle);
    } catch (_) {
      // Never show raw errors (paths, URLs, stack traces) to the user.
      message = 'The scan could not be saved.';
      if (mounted) setState(() => _save = _SaveState.idle);
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Offers Log in or Create account. True once the user is signed in.
  Future<bool> _askToLogIn({
    String title = 'Log in to save',
    String message =
        'Log in or create a free account to save this scan to your History.',
  }) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          title,
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          message,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
            ),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(AppRoutes.register),
            style: TextButton.styleFrom(foregroundColor: AppColors.yellow),
            child: const Text('Create account'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(AppRoutes.login),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.yellow,
              foregroundColor: AppColors.surface,
            ),
            child: const Text('Log in'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return false;

    final navigator = Navigator.of(context);
    if (choice == AppRoutes.register) {
      // A new account still has to log in, so Login opens next.
      final created = await navigator.pushNamed(AppRoutes.register);
      if (created != true || !mounted) return false;
    }
    await navigator.pushNamed(
      AppRoutes.login,
      arguments: const LoginRouteArgs(returnOnSuccess: true),
    );
    return widget.authService.isLoggedIn();
  }

  /// Yes saves at once; No asks which card it is first. A scan that isn't
  /// saved yet needs a signed-in user, and is saved before the answer.
  Future<void> _answer(bool correct) async {
    if (_sending) return;
    if (_scanId == null &&
        !await widget.authService.isLoggedIn() &&
        !(mounted &&
            await _askToLogIn(
              title: 'Log in to give feedback',
              message:
                  'Log in or create a free account to tell us whether we '
                  'got your card right.',
            ))) {
      return;
    }
    if (!mounted) return;
    final feedback = correct
        ? const ScanFeedback.correct()
        : await showCardPicker(context, widget.searchCards);
    if (feedback == null || !mounted) return;
    _pending = feedback;
    await _sendFeedback();
  }

  Future<void> _sendFeedback() async {
    final feedback = _pending!;
    setState(() {
      _sending = true;
      _feedbackError = null;
    });
    String? error;
    try {
      final id = _scanId ??= (await widget.historyRepository!.saveScan(
        widget.result,
        thumbnail: widget.imageBytes,
      )).id;
      if (mounted) setState(() => _save = _SaveState.saved);
      await widget.saveFeedback!(id, feedback);
    } on FeedbackException catch (e) {
      error = e.message;
    } on ScanHistoryException catch (e) {
      error = e.message;
    } catch (_) {
      // Never show raw errors (paths, URLs, stack traces) to the user.
      error = 'Your answer could not be saved.';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _feedbackError = error;
      if (error == null) {
        _feedback = feedback;
        _pending = null;
      }
    });
    if (error == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Thanks for your feedback!')),
        );
    }
  }

  Widget _feedbackPanel() => _Panel(
        title: 'Was this correct?',
        child: FeedbackPanel(
          saved: _feedback,
          saving: _sending,
          error: _feedbackError,
          onAnswer: _answer,
          onRetry: _sendFeedback,
        ),
      );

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
          title: const Text('Scan Result', style: AppTextStyles.screenTitle),
        ),
        // No Android stretch effect when scrolling past the end: the lists
        // are short, and stretching the card panels looked broken.
        body: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
          child: _buildResult(context),
        ),
      ),
    );
  }

  Widget _buildResult(BuildContext context) {
    final result = widget.result;
    if (!result.known) return _notRecognised();

    final details = _details;
    // No card to look up (e.g. the mock result): show what we were given.
    if (details == null) return _resultList(context, null);

    return FutureBuilder<CardDetails?>(
      future: details,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _Loading(message: 'Looking up your card…');
        }
        // A failed lookup (offline, TCGdex down) never hides a good match:
        // show what the scanner found and offer to load the details again.
        final card = snapshot.data;
        return _resultList(context, card, detailsMissing: card == null);
      },
    );
  }

  Widget _notRecognised() => _NotRecognised(
        imageBytes: widget.imageBytes,
        onRetake: () => Navigator.of(context).pop(true),
        onDone: () => Navigator.of(context).pop(false),
      );

  Widget _resultList(
    BuildContext context,
    CardDetails? card, {
    bool detailsMissing = false,
  }) {
    final result = widget.result;
    final name = card?.name ?? result.displayName;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        card?.imageUrl == null
            ? _CapturedImage(bytes: widget.imageBytes)
            : _CardArt(
                url: card!.imageUrl!,
                name: name,
                fallback: _CapturedImage(bytes: widget.imageBytes),
              ),
        const SizedBox(height: 20),

        // Name, set and number, and category
        Text(
          name,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (card != null) ...[
          const SizedBox(height: 4),
          Text('${card.setName} · ${card.number}', style: AppTextStyles.subtitle),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _CategoryChip(category: result.category),
            if (result.lowConfidence) const LowConfidenceBadge(),
          ],
        ),
        const SizedBox(height: 20),

        // Unsure results ask first (Story #58).
        if (_canAskFeedback && result.lowConfidence) ...[
          _feedbackPanel(),
          const SizedBox(height: 16),
        ],

        _ConfidenceCard(result: result),
        const SizedBox(height: 16),

        if (card != null)
          _Panel(
            title: 'Card details',
            child: _CardFacts(
              card: card,
              variant: _variant,
              onChangeVariant: () => _pickVariant(card),
            ),
          )
        else if (detailsMissing)
          _Panel(
            title: 'Card details',
            child: _DetailsMissing(onRetry: _retryDetails),
          )
        else
          _Panel(
            title: 'Description',
            child: Text(
              result.description.trim().isEmpty
                  ? 'No description available yet.'
                  : result.description,
              style: AppTextStyles.body,
            ),
          ),
        if (_canAskFeedback && !result.lowConfidence) ...[
          const SizedBox(height: 16),
          _feedbackPanel(),
        ],
        const SizedBox(height: 24),

        if (widget.historyRepository != null) ...[
          _SaveButton(state: _save, onPressed: _saveScan),
          const SizedBox(height: 12),
        ],
        _PrimaryButton(
          icon: Icons.camera_alt,
          label: 'Scan Again',
          onPressed: () => Navigator.of(context).pop(true),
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

/// Yellow full-width action, as on the dashboard.
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.yellow,
        foregroundColor: AppColors.surface,
        padding: const EdgeInsets.symmetric(vertical: 14),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

/// Save to History; shows progress, then stays as a disabled "Saved".
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.state, required this.onPressed});

  final _SaveState state;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.yellow,
        disabledForegroundColor: AppColors.textSecondary,
        side: BorderSide(
          color: state == _SaveState.idle
              ? AppColors.yellow
              : AppColors.textSecondary,
        ),
        padding: const EdgeInsets.symmetric(vertical: 14),
      ),
      onPressed: state == _SaveState.idle ? onPressed : null,
      icon: switch (state) {
        _SaveState.saving => const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        _SaveState.saved => const Icon(Icons.check),
        _SaveState.idle => const Icon(Icons.bookmark_add_outlined),
      },
      label: Text(state == _SaveState.saved ? 'Saved' : 'Save to History'),
    );
  }
}

/// The spinning Poké Ball with an optional message, used while loading.
class _Loading extends StatelessWidget {
  const _Loading({this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SpinningPokeBall(size: 96, period: Duration(seconds: 2)),
          if (message != null) ...[
            const SizedBox(height: 16),
            Text(message!, style: AppTextStyles.body),
          ],
        ],
      ),
    );
  }
}

/// Shown when the card wasn't recognised or its details couldn't be found.
class _NotRecognised extends StatelessWidget {
  const _NotRecognised({
    required this.imageBytes,
    required this.onRetake,
    required this.onDone,
  });

  final Uint8List? imageBytes;
  final VoidCallback onRetake;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        _CapturedImage(bytes: imageBytes),
        const SizedBox(height: 20),
        _Panel(
          title: "We couldn't recognise this card",
          leading: const Icon(Icons.help_outline, color: AppColors.yellow),
          child: const Text(
            'Make sure the whole card is inside the frame, in focus and '
            'well lit, then take the photo again.',
            style: AppTextStyles.body,
          ),
        ),
        const SizedBox(height: 24),
        _PrimaryButton(icon: Icons.camera_alt, label: 'Retake', onPressed: onRetake),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
          onPressed: onDone,
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// The matched card's picture from TCGdex, or [fallback] if it won't load.
///
/// Some networks never answer the image request (a DNS filter returning
/// 0.0.0.0, for example), so after [timeout] the fallback is shown instead of
/// a Poké Ball spinning forever.
class _CardArt extends StatefulWidget {
  const _CardArt({
    required this.url,
    required this.name,
    required this.fallback,
  });

  final String url;
  final String name;
  final Widget fallback;

  static const timeout = Duration(seconds: 15);

  @override
  State<_CardArt> createState() => _CardArtState();
}

class _CardArtState extends State<_CardArt> {
  Timer? _timer;
  bool _loaded = false;
  bool _gaveUp = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_CardArt.timeout, () {
      if (mounted && !_loaded) setState(() => _gaveUp = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gaveUp) return widget.fallback;
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: AppColors.shadow,
      shape: AppShapes.card,
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 280,
        child: Image.network(
          widget.url,
          fit: BoxFit.contain,
          semanticLabel: '${widget.name} card',
          // The Poké Ball spins until the first frame arrives.
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (frame == null && !wasSynchronouslyLoaded) {
              return const Center(
                child: SpinningPokeBall(size: 64, period: Duration(seconds: 2)),
              );
            }
            _loaded = true;
            _timer?.cancel();
            return child;
          },
          errorBuilder: (_, _, _) {
            _timer?.cancel();
            return widget.fallback;
          },
        ),
      ),
    );
  }
}

/// Shown in place of the set and number when TCGdex couldn't be reached.
class _DetailsMissing extends StatelessWidget {
  const _DetailsMissing({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Card details couldn't be loaded right now.",
          style: AppTextStyles.body,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textPrimary,
            side: const BorderSide(color: AppColors.textSecondary),
          ),
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}

/// Set, number, rarity and price, one per row. A card with two or more
/// versions also shows the chosen version, and only its price (Story #94).
class _CardFacts extends StatelessWidget {
  const _CardFacts({
    required this.card,
    required this.variant,
    required this.onChangeVariant,
  });

  final CardDetails card;

  /// The version the user picked, or null for the first one.
  final CardVariant? variant;
  final VoidCallback onChangeVariant;

  @override
  Widget build(BuildContext context) {
    final valueStyle = AppTextStyles.body.copyWith(color: AppColors.textPrimary);
    Widget row(String label, List<Widget> value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 90,
                child: Text(label, style: AppTextStyles.body),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: value,
                ),
              ),
            ],
          ),
        );
    Widget text(String value) => Text(value, style: valueStyle);

    final source = card.priceSource;
    final versions = card.variants;
    if (versions.length >= 2) {
      final chosen = variant ?? versions.first;
      final price = chosen.price;
      return Column(
        children: [
          row('Set', [text(card.setName)]),
          row('Number', [text(card.number)]),
          if (card.rarity != null) row('Rarity', [text(card.rarity!)]),
          row('Version', [
            text(chosen.label),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: AppColors.yellow,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onChangeVariant,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Change'),
            ),
          ]),
          row('Price', [
            if (price == null)
              const Text('No price for this version', style: AppTextStyles.body)
            else ...[
              text(price.formatted),
              Text(
                price.currency == 'EUR'
                    ? 'Cardmarket trend price'
                    : 'TCGplayer market price',
                style: AppTextStyles.caption,
              ),
            ],
          ]),
        ],
      );
    }
    return Column(
      children: [
        row('Set', [text(card.setName)]),
        row('Number', [text(card.number)]),
        if (card.rarity != null) row('Rarity', [text(card.rarity!)]),
        // Story #86: TCGdex's price for each version of the card.
        row('Price', [
          if (card.prices.isEmpty)
            Text('No price available', style: AppTextStyles.body)
          else
            for (final price in card.prices)
              text('${price.formatted} · ${price.variant}'),
          if (card.prices.isNotEmpty && source != null)
            Text(source, style: AppTextStyles.caption),
        ]),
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
      shadowColor: AppColors.shadow,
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

/// Dark rounded card with a title, matching the dashboard cards.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.child,
    this.trailing,
    this.leading,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: AppColors.shadow,
      shape: AppShapes.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 8)],
                Expanded(child: Text(title, style: AppTextStyles.panelTitle)),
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
