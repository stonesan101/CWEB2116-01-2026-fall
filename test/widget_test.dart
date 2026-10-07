import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/models/user_session.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/home/home_screen.dart';
import 'package:flutter_application_1/screens/settings/settings_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

// The dashboard's scan icon pulses forever, so these tests use pump()
// instead of pumpAndSettle().

/// Renders at a phone-sized screen (Galaxy A27: 1080x2340 at 3x).
Future<void> pumpApp(
  WidgetTester tester, {
  UserSession session = UserSession.mock,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ObjectScannerApp(baseUrl: 'http://localhost:8080', session: session),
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