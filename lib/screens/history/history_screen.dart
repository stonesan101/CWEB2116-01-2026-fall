import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/scan_history_entry.dart';
import '../../services/scan_history_repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/spinning_poke_ball.dart';
import '../auth/auth_service.dart';
import '../scan/result_screen.dart';
import '../scan/scan_flow.dart';

/// The signed-in user's past scans, newest first. Tapping one opens it in the
/// Identification Result screen.
///
/// Guests get an explanation and ways to scan, log in or create an account
/// instead; no history is requested for them (Story #48).
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.authService,
    required this.repository,
  });

  final AuthService authService;
  final ScanHistoryRepository repository;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

enum _Status { checkingSession, guest, loading, error, loaded }

class _HistoryScreenState extends State<HistoryScreen> {
  _Status _status = _Status.checkingSession;
  List<ScanHistoryEntry> _entries = const [];
  String _errorMessage = '';

  /// Where the next page starts; null when every scan is loaded.
  String? _next;
  bool _loadingMore = false;
  bool _moreFailed = false;

  /// Counts reloads, so a page of the previous list isn't added to a new one.
  int _loads = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// History belongs to the signed-in user, so check the session first.
  Future<void> _start() async {
    final signedIn = await widget.authService.isLoggedIn();
    if (!mounted) return;
    if (!signedIn) {
      setState(() {
        _entries = const [];
        _status = _Status.guest;
      });
      return;
    }
    await _load();
  }

  Future<void> _load({bool showSpinner = true}) async {
    if (showSpinner) setState(() => _status = _Status.loading);
    final load = ++_loads;
    try {
      final page = await widget.repository.fetchHistory();
      if (!mounted || load != _loads) return;
      setState(() {
        _entries = page.entries;
        _next = page.next;
        _loadingMore = false;
        _moreFailed = false;
        _status = _Status.loaded;
      });
    } on ScanHistoryException catch (e) {
      _showError(load, e.message);
    } catch (_) {
      // Never show raw errors (paths, URLs, stack traces) to the user.
      _showError(load, 'Your scan history could not be loaded.');
    }
  }

  /// Adds the next page. A failure keeps the list and offers Retry.
  Future<void> _loadMore() async {
    if (_next == null || _loadingMore) return;
    final load = _loads;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    ScanHistoryPage? page;
    try {
      page = await widget.repository.fetchHistory(before: _next);
    } catch (_) {
      // The footer says so.
    }
    if (!mounted || load != _loads) return;
    setState(() {
      _loadingMore = false;
      _moreFailed = page == null;
      if (page != null) {
        _entries = [..._entries, ...page.entries];
        _next = page.next;
      }
    });
  }

  /// Scans, then shows the new scan (Story #56).
  Future<void> _scan() async {
    await startScanFlow(context);
    if (mounted && _status != _Status.guest) await _load(showSpinner: false);
  }

  void _showError(int load, String message) {
    if (!mounted || load != _loads) return;
    setState(() {
      _errorMessage = message;
      _status = _Status.error;
    });
  }

  Future<void> _open(ScanHistoryEntry entry, Uint8List? photo) async {
    final scanAgain = await Navigator.pushNamed(
      context,
      AppRoutes.result,
      arguments: ResultScreenArgs(
        imageBytes: photo,
        result: entry.result,
        scanId: entry.id,
        feedback: entry.feedback,
      ),
    );
    if (scanAgain == true && mounted) await _scan();
  }

  /// A new account still has to log in, so Login opens after Register.
  Future<void> _createAccount() async {
    final created = await Navigator.pushNamed(context, AppRoutes.register);
    if (created == true && mounted) {
      await Navigator.pushNamed(context, AppRoutes.login);
    }
  }

  Future<void> _confirmDelete(ScanHistoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Delete this scan?',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          '${entry.result.known ? entry.result.displayName : 'This scan'} '
          'will be removed from your history.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
            ),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: AppColors.textPrimary,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.repository.deleteEntry(entry);
      if (!mounted) return;
      setState(() {
        _entries = _entries.where((e) => e.id != entry.id).toList();
      });
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Scan deleted')));
    } on ScanHistoryException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('The scan could not be deleted.')),
      );
    }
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
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          scrolledUnderElevation: 0,
          title: const Text(
            'Scan History',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        body: switch (_status) {
          _Status.checkingSession || _Status.loading => const Center(
            child: CircularProgressIndicator(color: AppColors.yellow),
          ),
          // Scrollable so large text never overflows; centered otherwise.
          _Status.guest => LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: _guestView(),
              ),
            ),
          ),
          _Status.error => _MessageView(
            icon: Icons.cloud_off_outlined,
            title: "Couldn't load your scans",
            message: _errorMessage,
            buttonIcon: Icons.refresh,
            buttonLabel: 'Retry',
            onPressed: _load,
          ),
          _Status.loaded => _buildList(),
        },
      ),
    );
  }

  Widget _guestView() {
    final linkStyle = TextButton.styleFrom(foregroundColor: AppColors.yellow);
    return _MessageView(
      icon: Icons.bookmark_add_outlined,
      title: 'Save your scans',
      message:
          'You can scan cards as a guest. Log in or create a free account '
          'to save your scans here.',
      buttonIcon: Icons.camera_alt,
      buttonLabel: 'Start Scanning',
      onPressed: _scan,
      extraActions: [
        TextButton(
          style: linkStyle,
          onPressed: () => Navigator.pushNamed(context, AppRoutes.login),
          child: const Text('Log in'),
        ),
        TextButton(
          style: linkStyle,
          onPressed: _createAccount,
          child: const Text('Create account'),
        ),
      ],
    );
  }

  Widget _buildList() {
    return RefreshIndicator(
      color: AppColors.surface,
      backgroundColor: AppColors.yellow,
      onRefresh: () => _load(showSpinner: false),
      child: _entries.isEmpty && _next == null
          // Scrollable so pull-to-refresh also works on the empty state.
          ? LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: _MessageView(
                    icon: Icons.history,
                    title: 'No scans yet',
                    message: 'Scan a card and it will show up here.',
                    buttonIcon: Icons.camera_alt,
                    buttonLabel: 'Start Scanning',
                    onPressed: _scan,
                  ),
                ),
              ),
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              itemCount: _entries.length + (_next == null ? 0 : 1),
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (index == _entries.length) {
                  // Built once the end of the list is near.
                  if (!_moreFailed) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _loadMore();
                    });
                  }
                  return _MoreFooter(failed: _moreFailed, onRetry: _loadMore);
                }
                final entry = _entries[index];
                return _HistoryTile(
                  key: ValueKey(entry.id),
                  entry: entry,
                  loadPhoto: widget.repository.fetchThumbnail,
                  onTap: (photo) => _open(entry, photo),
                  onDelete: () => _confirmDelete(entry),
                );
              },
            ),
    );
  }
}

/// Under the list while there are more scans to load.
class _MoreFooter extends StatelessWidget {
  const _MoreFooter({required this.failed, required this.onRetry});

  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: failed
          ? TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.yellow),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            )
          : const SpinningPokeBall(size: 40, period: Duration(seconds: 2)),
    );
  }
}

class _HistoryTile extends StatefulWidget {
  const _HistoryTile({
    super.key,
    required this.entry,
    required this.loadPhoto,
    required this.onTap,
    required this.onDelete,
  });

  final ScanHistoryEntry entry;
  final Future<Uint8List?> Function(ScanHistoryEntry entry) loadPhoto;

  /// Gets the photo, when it has loaded.
  final ValueChanged<Uint8List?> onTap;
  final VoidCallback onDelete;

  @override
  State<_HistoryTile> createState() => _HistoryTileState();
}

class _HistoryTileState extends State<_HistoryTile> {
  late Uint8List? _photo = widget.entry.thumbnail;

  @override
  void initState() {
    super.initState();
    if (_photo == null) _loadPhoto();
  }

  Future<void> _loadPhoto() async {
    final photo = await widget.loadPhoto(widget.entry);
    if (mounted && photo != null) setState(() => _photo = photo);
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.entry.result;
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onTap(_photo),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(
            children: [
              _Thumbnail(bytes: _photo),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.displayName,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (result.known) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${result.category.trim().isEmpty ? 'Uncategorized' : result.category}'
                        ' · ${result.confidencePercent}% confidence',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                    ],
                    if (widget.entry.feedback case final feedback?) ...[
                      const SizedBox(height: 2),
                      Text(
                        feedback.summary,
                        style: AppTextStyles.body.copyWith(
                          color: AppColors.yellow,
                        ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      formatScanDate(widget.entry.scannedAt),
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete scan',
                icon: const Icon(Icons.delete_outline),
                color: AppColors.textSecondary,
                onPressed: widget.onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small rounded thumbnail. Falls back to the Poké Ball when there is no
/// photo (mock data) or the bytes cannot be decoded.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.bytes});

  final Uint8List? bytes;

  @override
  Widget build(BuildContext context) {
    const fallback = Image(
      image: AssetImage('assets/images/poke_ball.png'),
      fit: BoxFit.contain,
    );
    final image = bytes;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 56,
        height: 56,
        color: AppColors.background,
        padding: image == null || image.isEmpty
            ? const EdgeInsets.all(8)
            : EdgeInsets.zero,
        child: image == null || image.isEmpty
            ? fallback
            : Image.memory(
                image,
                fit: BoxFit.cover,
                // Decoded small: photos can be several megabytes.
                cacheWidth: (112 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                errorBuilder: (_, _, _) =>
                    const Padding(padding: EdgeInsets.all(8), child: fallback),
              ),
      ),
    );
  }
}

/// Centered icon, title, message and one action (empty and error states).
class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    required this.buttonIcon,
    required this.buttonLabel,
    required this.onPressed,
    this.extraActions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final IconData buttonIcon;
  final String buttonLabel;
  final VoidCallback onPressed;

  /// Smaller buttons shown under the main one.
  final List<Widget> extraActions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 36,
              backgroundColor: AppColors.surface,
              child: Icon(icon, size: 36, color: AppColors.yellow),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.yellow,
                foregroundColor: AppColors.surface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 14,
                ),
              ),
              onPressed: onPressed,
              icon: Icon(buttonIcon),
              label: Text(buttonLabel),
            ),
            if (extraActions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: extraActions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
