import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/app_preferences.dart';
import '../../models/user_session.dart';
import '../../services/health_api.dart';
import '../../services/scan_history_repository.dart';
import '../../theme/app_theme.dart';
import '../auth/auth_service.dart';
import '../history/history_screen.dart';
import '../settings/settings_screen.dart';
import 'home_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    required this.authService,
    required this.session,
    required this.preferences,
    required this.historyRepository,
    required this.healthChecker,
  });

  final AuthService authService;
  final UserSession session;
  final AppPreferences preferences;
  final ScanHistoryRepository historyRepository;

  /// Passed on to Home, which uses it for the online/offline status (#10).
  final HealthChecker healthChecker;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with RouteAware {
  static const _homeIndex = 0;
  static const _historyIndex = 1;
  static const _settingsIndex = 2;

  int selectedIndex = _homeIndex;

  /// Login state the tabs were built with, and a key that rebuilds them.
  bool? _signedIn;
  int _authGeneration = 0;

  void _selectTab(int index) => setState(() => selectedIndex = index);

  @override
  void initState() {
    super.initState();
    widget.authService.isLoggedIn().then((v) => _signedIn = v);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  /// A screen on top closed. A guest may have logged in there (e.g. to save
  /// a scan, Story #48), so rebuild the tabs if the login state changed.
  @override
  void didPopNext() async {
    final signedIn = await widget.authService.isLoggedIn();
    if (!mounted || signedIn == _signedIn) return;
    setState(() {
      _signedIn = signedIn;
      _authGeneration++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        authService: widget.authService,
        session: widget.session,
        preferences: widget.preferences,
        healthChecker: widget.healthChecker,
        historyRepository: widget.historyRepository,
        onOpenSettings: () => _selectTab(_settingsIndex),
        onOpenHistory: () => _selectTab(_historyIndex),
      ),
      HistoryScreen(
        authService: widget.authService,
        repository: widget.historyRepository,
      ),
      SettingsScreen(
        authService: widget.authService,
        preferences: widget.preferences,
        onSignedOut: widget.historyRepository.clear,
      ),
    ];

    // Back from History or Settings returns to Home instead of closing the app.
    return PopScope(
      canPop: selectedIndex == _homeIndex,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(_homeIndex);
      },
      child: Scaffold(
        body: KeyedSubtree(
          key: ValueKey(_authGeneration),
          child: pages[selectedIndex],
        ),
        // Same color as the page with a faint top edge (like the cards), so
        // the bar blends in instead of sitting on top as a separate block.
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              backgroundColor: AppColors.background,
              elevation: 0,
              surfaceTintColor: Colors.transparent,
              indicatorColor: AppColors.yellow,
              labelTextStyle: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? const TextStyle(
                        color: AppColors.yellow,
                        fontWeight: FontWeight.bold,
                      )
                    : const TextStyle(color: AppColors.textSecondary),
              ),
              // Dark icon on the yellow pill; dimmed icons for the other tabs.
              iconTheme: WidgetStateProperty.resolveWith(
                (states) => IconThemeData(
                  color: states.contains(WidgetState.selected)
                      ? AppColors.background
                      : AppColors.textSecondary,
                ),
              ),
            ),
            child: NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: _selectTab,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.history),
                  label: 'History',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
