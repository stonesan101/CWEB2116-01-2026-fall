import 'package:flutter/material.dart';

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

class _MainShellState extends State<MainShell> {
  static const _homeIndex = 0;
  static const _settingsIndex = 2;

  int selectedIndex = _homeIndex;

  void _selectTab(int index) => setState(() => selectedIndex = index);

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        authService: widget.authService,
        session: widget.session,
        preferences: widget.preferences,
        healthChecker: widget.healthChecker,
        onOpenSettings: () => _selectTab(_settingsIndex),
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
        body: pages[selectedIndex],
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
