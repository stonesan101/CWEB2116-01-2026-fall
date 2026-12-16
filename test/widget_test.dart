import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/models/user_session.dart';
import 'package:flutter_application_1/screens/auth/http_auth_service.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/home/home_screen.dart';
import 'package:flutter_application_1/screens/settings/settings_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/health_api.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';

// The dashboard's scan icon pulses forever, so these tests use pump()
// instead of pumpAndSettle().

/// Renders at a phone-sized screen (Galaxy A27: 1080x2340 at 3x).
/// Fake health checks, so widget tests never depend on a real server.
Future<HealthStatus> serverDown() async => HealthStatus.unreachable;
Future<HealthStatus> serverUp() async => HealthStatus.healthy;

Future<void> pumpApp(
  WidgetTester tester, {
  UserSession session = UserSession.mock,
  HealthChecker healthChecker = serverDown,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      session: session,
      healthChecker: healthChecker,
      // No saved scans, so Recent Scans shows its empty card.
      historyRepository: MockScanHistoryRepository(
        authService: HttpAuthService(baseUrl: 'http://localhost:8080'),
        entries: const [],
        delay: Duration.zero,
      ),
    ),
  );
  // Let the dashboard's entrance animation finish, and let the real
  // isLoggedIn() check resolve.
  await tester.pump(const Duration(seconds: 1));
}

/// The greeting line changes with the time of day, so match on the name.
final greeting = find.text('Trainer');

int selectedTab(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

void main() {
  setUp(() {
    // Most tests assume a signed-in user (matching UserSession.mock's
    // isSignedIn: true), so pre-seed a fake token here. The one test that
    // checks the logged-out path clears this itself.
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  test('Greeting follows the time of day', () {
    expect(greetingFor(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(greetingFor(DateTime(2026, 1, 1, 13)), 'Good afternoon');
    expect(greetingFor(DateTime(2026, 1, 1, 20)), 'Good evening');
  });

  testWidgets('Status shows Offline mode when the server is unreachable', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, healthChecker: serverDown);

    expect(find.text('Signed in · Offline mode'), findsOneWidget);
  });

  testWidgets('Status drops Offline mode when the server is healthy', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, healthChecker: serverUp);

    expect(find.text('Signed in'), findsOneWidget);
    expect(find.text('Signed in · Offline mode'), findsNothing);
  });

  testWidgets('Dashboard shows user status and primary actions', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    expect(greeting, findsOneWidget);
    expect(find.text('Signed in · Offline mode'), findsOneWidget);
    expect(find.text('Start Scanning'), findsOneWidget);
    expect(find.text('No scans yet'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    // History and Settings are reachable from the bottom navigation bar.
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('Dashboard does not expose email addresses', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    expect(find.textContaining('@'), findsNothing);
  });

  testWidgets('History tab opens History', (WidgetTester tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('History'));
    await tester.pump();
    // Let the (mock) history finish loading.
    await tester.pump(const Duration(seconds: 1));

    expect(selectedTab(tester), 1);
    expect(find.byType(HistoryScreen), findsOneWidget);
  });

  testWidgets('Settings tab opens Settings', (WidgetTester tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(selectedTab(tester), 2);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  // With no stored token, the real auth check reports logged out, so the
  // card shows "Guest" instead of "Trainer" and tapping it goes to Login.
  testWidgets('User status card opens Login when not really authenticated', (
    WidgetTester tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await pumpApp(tester);

    await tester.tap(find.text('Guest'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('Back from another tab returns to Home', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    await tester.tap(find.text('History'));
    await tester.pump();
    // Let the (mock) history finish loading.
    await tester.pump(const Duration(seconds: 1));
    expect(selectedTab(tester), 1);

    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(selectedTab(tester), 0);
    expect(greeting, findsOneWidget);
  });

  testWidgets('Dashboard handles large text without overflowing', (
    WidgetTester tester,
  ) async {
    // Largest Android font size (200%). An overflow would fail the test.
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpApp(tester);

    expect(greeting, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Settings', () {
    /// Opens the Settings tab and lets the stored-session lookup resolve.
    Future<void> openSettings(WidgetTester tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    /// Scrolls the Settings list until [finder] has been built on screen.
    Future<void> scrollTo(WidgetTester tester, Finder finder) =>
        tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find.descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          ),
        );

    testWidgets('shows profile, preferences and app info', (
      WidgetTester tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'auth_token': 'test-token',
        'auth_name': 'Ash',
      });
      await openSettings(tester);

      expect(find.text('Ash'), findsOneWidget);
      expect(find.text('Signed in'), findsOneWidget);
      expect(find.text('Animations'), findsOneWidget);
      expect(find.text('Scan sound'), findsNothing);
      expect(find.text('Vibration'), findsOneWidget);
      expect(find.text('Poki App'), findsWidgets);
      expect(find.text('1.0.0'), findsOneWidget);
      await scrollTo(tester, find.text('Sign out'));
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('does not show emails or tokens', (WidgetTester tester) async {
      await openSettings(tester);

      expect(find.textContaining('@'), findsNothing);
      expect(find.textContaining('test-token'), findsNothing);
    });

    testWidgets('preference switches toggle', (WidgetTester tester) async {
      await openSettings(tester);

      final animations = find.widgetWithText(SwitchListTile, 'Animations');
      expect(tester.widget<SwitchListTile>(animations).value, isTrue);

      await tester.tap(animations);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(animations).value, isFalse);
    });

    testWidgets('preferences keep their value after leaving Settings', (
      WidgetTester tester,
    ) async {
      await openSettings(tester);

      final animations = find.widgetWithText(SwitchListTile, 'Animations');
      final vibration = find.widgetWithText(SwitchListTile, 'Vibration');
      await tester.tap(animations);
      await tester.tap(vibration);
      await tester.pump();

      // Leave Settings and come back.
      await tester.tap(find.text('Home'));
      await tester.pump();
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.widget<SwitchListTile>(animations).value, isFalse);
      expect(tester.widget<SwitchListTile>(vibration).value, isFalse);
    });

    testWidgets('Animations switch stops and restarts dashboard motion', (
      WidgetTester tester,
    ) async {
      await openSettings(tester);
      final animations = find.widgetWithText(SwitchListTile, 'Animations');

      // Off: the dashboard settles because nothing is animating.
      await tester.tap(animations);
      await tester.pump();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(greeting, findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);

      // Back on: the Poké Ball and scan icon move again.
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(animations);
      await tester.pump();
      await tester.tap(find.text('Home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('sign out asks for confirmation, then goes to Login', (
      WidgetTester tester,
    ) async {
      await openSettings(tester);

      await scrollTo(tester, find.text('Sign out'));
      await tester.tap(find.text('Sign out'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Sign out?'), findsOneWidget);

      // Cancel keeps the user signed in on Settings.
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Sign out?'), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);

      // Confirm signs out and replaces everything with Login.
      await tester.tap(find.text('Sign out'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);

      // The stored session is gone.
      expect(
        await const FlutterSecureStorage().read(key: 'auth_token'),
        isNull,
      );

      // Back cannot return to Settings or Home: Login is the only screen.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      expect(navigator.canPop(), isFalse);
      await navigator.maybePop();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
    });

    // Story #48: guests get preferences and app info, but no profile or
    // sign out.
    testWidgets('guests see preferences, app info and Log in', (
      WidgetTester tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      await openSettings(tester);

      expect(find.text('Sign in required'), findsNothing);
      expect(find.text('Guest'), findsOneWidget);
      expect(find.text('Signed in'), findsNothing);
      expect(find.text('Preferences'), findsOneWidget);
      expect(find.text('Animations'), findsOneWidget);
      expect(find.text('Vibration'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);
      await scrollTo(tester, find.text('1.0.0'));
      expect(find.text('Poki App'), findsWidgets);
      expect(find.text('Sign out'), findsNothing);

      // Guests can change preferences too.
      final animations = find.widgetWithText(SwitchListTile, 'Animations');
      await tester.ensureVisible(animations);
      await tester.tap(animations);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(animations).value, isFalse);

      await tester.ensureVisible(find.text('Log in'));
      await tester.tap(find.text('Log in'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('handles large text without overflowing', (
      WidgetTester tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await openSettings(tester);

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Remove animations setting stops all dashboard motion', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await pumpApp(tester);

    // pumpAndSettle only returns once nothing is animating.
    await tester.pumpAndSettle();
    expect(greeting, findsOneWidget);
  });
}
