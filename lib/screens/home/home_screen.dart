import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../scan/camera_capture_page.dart';
import '../scan/result_screen.dart';

import '../../app_routes.dart';
import '../../models/app_preferences.dart';
import '../../models/scan_result.dart';
import '../../models/user_session.dart';
import '../../theme/app_theme.dart';

/// Dashboard: user status, the main scan action and recent scans.
/// History and Settings live in the bottom navigation bar. Runs entirely on
/// local data, no backend needed.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.authService,
    required this.session,
    required this.preferences,
    required this.onOpenSettings,
  });

  final AuthService authService;
  final UserSession session;

  /// The Animations switch in Settings turns the dashboard motion off.
  final AppPreferences preferences;
  final VoidCallback onOpenSettings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _pulseAnimation;

  /// Drives the one-time staggered fade/slide-in of the dashboard sections.
  late final AnimationController _introController;

  /// Slowly rotates the Poké Ball watermark in the hero card.
  late final AnimationController _spinController;

  /// Whether the user is really authenticated, checked once per time this
  /// screen is built fresh (e.g. after login or sign-out navigates here).
  /// Also fetches the stored display name when signed in.
  late final Future<({bool loggedIn, String? name})> _authState;

  /// The system "remove animations" accessibility setting.
  bool _systemReduceMotion = false;

  /// True when either the system setting or the app's Animations switch
  /// asks for no motion.
  bool get _reduceMotion =>
      _systemReduceMotion || !widget.preferences.animations;

  /// Prevents the "Signed out" SnackBar from firing more than once per
  /// screen instance (didChangeDependencies can run on every rebuild).
  bool _signOutMessageShown = false;

  @override
  void initState() {
    super.initState();

    _authState = _loadAuthState();
    widget.preferences.addListener(_onPreferencesChanged);

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _pulseAnimation = Tween<double>(begin: 0.99, end: 1.02).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );

    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 30),
    );
  }

  Future<({bool loggedIn, String? name})> _loadAuthState() async {
    final loggedIn = await widget.authService.isLoggedIn();
    final name = loggedIn ? await widget.authService.getDisplayName() : null;
    return (loggedIn: loggedIn, name: name);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _systemReduceMotion = MediaQuery.of(context).disableAnimations;
    _applyMotion();

    if (!_signOutMessageShown) {
      final args = ModalRoute.of(context)?.settings.arguments;
      if (args is Map && args['justSignedOut'] == true) {
        _signOutMessageShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Signed out')),
          );
        });
      }
    }
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      oldWidget.preferences.removeListener(_onPreferencesChanged);
      widget.preferences.addListener(_onPreferencesChanged);
      _applyMotion();
    }
  }

  void _onPreferencesChanged() => setState(_applyMotion);

  /// Starts or stops every dashboard animation to match [_reduceMotion].
  void _applyMotion() {
    if (_reduceMotion) {
      _introController.value = 1;
      _spinController.stop();
      _animationController.stop();
    } else {
      if (_introController.value == 0) _introController.forward();
      if (!_animationController.isAnimating) {
        _animationController.repeat(reverse: true);
      }
      if (!_spinController.isAnimating) _spinController.repeat();
    }
  }

  @override
  void dispose() {
    widget.preferences.removeListener(_onPreferencesChanged);
    _animationController.dispose();
    _introController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  /// Opens the scanner, then the result for the captured card. Scan Again on
  /// the result screen goes straight back to the scanner.
  Future<void> _startScanning() async {
    while (true) {
      if (!mounted) return;
      final card = await Navigator.pushNamed(context, AppRoutes.scan);
      if (!mounted || card is! CapturedCard) return;

      // Placeholder result until the identify API is connected.
      final scanAgain = await Navigator.pushNamed(
        context,
        AppRoutes.result,
        arguments: ResultScreenArgs(
          imageBytes: card.bytes,
          result: ScanResult.placeholder,
        ),
      );
      if (scanAgain != true) return;
    }
  }

  /// Fades and slides a dashboard section in, [index] steps after the first.
  Widget _entrance(int index, Widget child) {
    final start = index * 0.15;
    final animation = CurvedAnimation(
      parent: _introController,
      curve: Interval(start, start + 0.55, curve: Curves.easeOutCubic),
    );

    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Soft glow at the top so the background isn't one flat color. It sits
    // behind the whole screen, header included, so there's no seam.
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
        // Transparent so the header blends into the page instead of looking
        // like a separate bar.
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          scrolledUnderElevation: 0,
          title: const Text(
            'Poki App',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _entrance(
              0,
              FutureBuilder<({bool loggedIn, String? name})>(
                future: _authState,
                builder: (context, snapshot) {
                  final reallySignedIn = snapshot.data?.loggedIn ?? false;
                  final resolvedName = snapshot.data?.name;
                  final displaySession = UserSession(
                    displayName: reallySignedIn
                        ? (resolvedName ?? widget.session.displayName)
                        : 'Guest',
                    isSignedIn: reallySignedIn,
                    isOffline: widget.session.isOffline,
                  );

                  return _UserStatusCard(
                    session: displaySession,
                    greeting: greetingFor(DateTime.now()),
                    onTap: () {
                      if (reallySignedIn) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('You are already logged in.'),
                          ),
                        );
                        widget.onOpenSettings();
                      } else {
                        Navigator.pushNamed(context, AppRoutes.login);
                      }
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 20),

            // Main hero section
            _entrance(
              1,
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  // Pokémon blue: keeps white text readable and lets the red Poké Ball stand out.
                  gradient: const LinearGradient(
                    colors: [AppColors.blue, AppColors.blueDark],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  // Blue glow underneath lifts the hero off the page.
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.blue.withValues(alpha: 0.45),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Positioned(
                      right: -60,
                      bottom: -60,
                      child: RotationTransition(
                        turns: _spinController,
                        child: Image.asset(
                          'assets/images/poke_ball.png',
                          width: 180,
                          height: 180,
                          opacity: const AlwaysStoppedAnimation(0.7),
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ScaleTransition(
                                scale: _reduceMotion
                                    ? const AlwaysStoppedAnimation<double>(1.0)
                                    : _pulseAnimation,
                                child: const Icon(
                                  Icons.document_scanner_outlined,
                                  color: AppColors.textPrimary,
                                  size: 36,
                                  semanticLabel: 'Document scanner',
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'Ready to scan?',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // Right padding keeps the text clear of the Poké Ball.
                          const Padding(
                            padding: EdgeInsets.only(right: 110),
                            child: Text(
                              'Scan your cards and review them in one place.',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _Pressable(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.yellow,
                                foregroundColor: AppColors.surface,
                              ),
                              onPressed: _startScanning,
                              icon: const Icon(Icons.camera_alt),
                              label: const Text('Start Scanning'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),

            _entrance(
              2,
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _SectionTitle('Recent Scans'),
                  const SizedBox(height: 12),
                  const _RecentScansEmpty(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Good morning" / "Good afternoon" / "Good evening" for the given time.
String greetingFor(DateTime time) {
  if (time.hour < 12) return 'Good morning';
  if (time.hour < 18) return 'Good afternoon';
  return 'Good evening';
}

/// Shrinks its child slightly while pressed, then springs back.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.child});

  final Widget child;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Shows who is signed in and whether the app is connected. Tapping it opens
/// Profile & Settings.
///
/// Displays the display name only. Email and account IDs are deliberately
/// left off the dashboard.
class _UserStatusCard extends StatelessWidget {
  const _UserStatusCard({
    required this.session,
    required this.greeting,
    required this.onTap,
  });

  final UserSession session;
  final String greeting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dotColor = session.isOffline ? AppColors.yellow : AppColors.online;

    return _Pressable(
      child: Card(
        color: AppColors.surface,
        margin: EdgeInsets.zero,
        elevation: 6,
        shadowColor: Colors.black,
        shape: AppShapes.card,
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: 'Open profile and settings',
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: AppColors.yellow,
                    foregroundColor: AppColors.surface,
                    child: Text(
                      session.initial,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          greeting,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          session.displayName,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Semantics(
                          label: 'Account status: ${session.statusLabel}',
                          excludeSemantics: true,
                          child: Row(
                            // Keeps the dot beside the first line when large
                            // text wraps the label.
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: dotColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  session.statusLabel,
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Empty state for Recent Scans. Doubles as onboarding with a compact
/// Scan -> Review -> Save row; the hero's Start Scanning button is the action.
class _RecentScansEmpty extends StatelessWidget {
  const _RecentScansEmpty();

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      child: const Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'No scans yet',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Your scans will appear here.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StepIcon(icon: Icons.camera_alt_outlined, label: 'Scan'),
                _StepArrow(),
                _StepIcon(icon: Icons.fact_check_outlined, label: 'Review'),
                _StepArrow(),
                _StepIcon(icon: Icons.bookmark_add_outlined, label: 'Save'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
    );
  }
}

class _StepIcon extends StatelessWidget {
  const _StepIcon({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.yellow,
            foregroundColor: AppColors.surface,
            child: Icon(icon, size: 22),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StepArrow extends StatelessWidget {
  const _StepArrow();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      // Lines the arrow up with the middle of the step icons.
      padding: EdgeInsets.only(top: 12),
      child: Icon(
        Icons.arrow_forward,
        size: 18,
        color: AppColors.textSecondary,
      ),
    );
  }
}
