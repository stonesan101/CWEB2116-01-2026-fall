// Story #48 - Guests can use the whole app; saving needs an account.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/auth/auth_service.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/auth/register_screen.dart';
import 'package:flutter_application_1/screens/home/home_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// A valid 1x1 PNG standing in for the captured photo (fake data).
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Records saved scans; history itself is always empty.
class RecordingHistoryRepository implements ScanHistoryRepository {
  final saved = <ScanResult>[];
  Object? saveError;

  @override
  Future<List<ScanHistoryEntry>> fetchHistory() async => const [];

  @override
  Future<ScanHistoryEntry> saveScan(
    ScanResult result, {
    Uint8List? thumbnail,
  }) async {
    if (saveError != null) throw saveError!;
    saved.add(result);
    return ScanHistoryEntry(
      id: 'saved-${saved.length}',
      result: result,
      scannedAt: DateTime(2026, 11, 28),
      thumbnail: thumbnail,
    );
  }

  @override
  Future<void> deleteEntry(ScanHistoryEntry entry) async {}

  @override
  void clear() {}
}

/// Signed in or not, as the test says.
class StubAuth implements AuthService {
  StubAuth({this.signedIn = false});

  bool signedIn;

  @override
  Future<bool> isLoggedIn() async => signedIn;
  @override
  Future<String?> getToken() async => signedIn ? 'test-token' : null;
  @override
  Future<String?> getDisplayName() async => null;
  @override
  Future<String?> logIn(String email, String password) async => null;
  @override
  Future<String?> register(String name, String email, String password) async =>
      null;
  @override
  Future<void> signOut() async => signedIn = false;
}

Future<void> settle(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Starts the app at phone size and opens a result the way the scanner does.
Future<RecordingHistoryRepository> openScanResult(
  WidgetTester tester, {
  bool canSave = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final repo = RecordingHistoryRepository();
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      historyRepository: repo,
    ),
  );
  await tester.pump(const Duration(seconds: 1));

  tester
      .state<NavigatorState>(find.byType(Navigator))
      .pushNamed(
        AppRoutes.result,
        arguments: ResultScreenArgs(imageBytes: fakePhoto, canSave: canSave),
      );
  await settle(tester);
  return repo;
}

Future<void> tapSave(WidgetTester tester) async {
  final save = find.text('Save to History');
  await tester.scrollUntilVisible(
    save,
    200,
    scrollable: find.descendant(
      of: find.byType(ResultScreen),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(save);
  await tester.pump();
  await tester.tap(save);
  await settle(tester, 3);
}

void main() {
  setUp(() {
    // Guest by default.
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('G1 a signed-in user saves a new scan to History', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    final repo = await openScanResult(tester);

    await tapSave(tester);

    expect(repo.saved.single.objectName, 'Pikachu');
    expect(find.text('Saved to History'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Log in to save'), findsNothing);

    // The button is done: tapping again saves nothing more.
    await tester.tap(find.text('Saved'));
    await settle(tester, 3);
    expect(repo.saved, hasLength(1));
  });

  testWidgets('G2 a result opened from History has no Save button', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    await openScanResult(tester, canSave: false);

    await tester.scrollUntilVisible(
      find.text('Done'),
      200,
      scrollable: find.descendant(
        of: find.byType(ResultScreen),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Save to History'), findsNothing);
  });

  testWidgets('G3 a guest is asked to log in and can cancel', (tester) async {
    final repo = await openScanResult(tester);

    await tapSave(tester);

    expect(find.text('Log in to save'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester, 3);

    expect(find.text('Log in to save'), findsNothing);
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(find.text('Save to History'), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('G4 after logging in, the save carries on and Home updates', (
    tester,
  ) async {
    final repo = await openScanResult(tester);
    await tapSave(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await settle(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(repo.saved, isEmpty, reason: 'nothing is saved before logging in');

    // A successful login stores the token and returns to the result, as
    // onLoginSuccess does for LoginRouteArgs(returnOnSuccess: true).
    await const FlutterSecureStorage().write(
      key: 'auth_token',
      value: 'test-token',
    );
    tester.state<NavigatorState>(find.byType(Navigator)).pop(true);
    await settle(tester, 8);

    expect(find.byType(ResultScreen), findsOneWidget);
    expect(repo.saved.single.objectName, 'Pikachu');
    expect(find.text('Saved to History'), findsOneWidget);

    // Closing the result returns to a Home that knows the user is now
    // signed in.
    await tester.tap(find.byTooltip('Back to Home'));
    await settle(tester, 8);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Guest'), findsNothing);
    expect(find.text('Trainer'), findsOneWidget);
  });

  testWidgets('G5 leaving Login without logging in saves nothing', (
    tester,
  ) async {
    final repo = await openScanResult(tester);
    await tapSave(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await settle(tester);

    await tester.tap(find.text('Continue as guest'));
    await settle(tester, 8);

    expect(find.byType(ResultScreen), findsOneWidget);
    expect(find.text('Save to History'), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('G6 Create account opens Register from the save prompt', (
    tester,
  ) async {
    await openScanResult(tester);
    await tapSave(tester);

    await tester.tap(find.text('Create account'));
    await settle(tester);

    expect(find.byType(RegisterScreen), findsOneWidget);
  });

  testWidgets('G7 after signing out, the user can continue as a guest', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ObjectScannerApp(baseUrl: 'http://localhost:8080'));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('Settings'));
    await settle(tester, 3);
    final signOut = find.text('Sign out');
    await tester.scrollUntilVisible(
      signOut,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(signOut);
    await tester.pump();
    await tester.tap(signOut);
    await settle(tester, 3);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await settle(tester, 10);
    expect(find.byType(LoginScreen), findsOneWidget);

    await tester.tap(find.text('Continue as guest'));
    await settle(tester, 10);

    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Guest'), findsOneWidget);
  });

  testWidgets('G8 save errors are shown without internal details', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    final repo = await openScanResult(tester);
    repo.saveError = Exception('SocketException: http://10.0.0.5/api');

    await tapSave(tester);

    expect(find.text('The scan could not be saved.'), findsOneWidget);
    expect(find.textContaining('http'), findsNothing);
    expect(find.text('Save to History'), findsOneWidget, reason: 'can retry');
  });

  group('MockScanHistoryRepository.saveScan', () {
    const card = ScanResult(
      objectName: 'Eevee',
      confidence: 0.9,
      category: 'Pokémon Card',
      description: '',
    );

    test('refuses to save for a guest', () async {
      final repo = MockScanHistoryRepository(
        authService: StubAuth(),
        delay: Duration.zero,
      );
      await expectLater(
        repo.saveScan(card),
        throwsA(isA<ScanHistoryException>()),
      );
    });

    test('saved scans show in history until sign-out clears them', () async {
      final repo = MockScanHistoryRepository(
        authService: StubAuth(signedIn: true),
        delay: Duration.zero,
        entries: const [],
      );

      await repo.saveScan(card, thumbnail: fakePhoto);
      final history = await repo.fetchHistory();
      expect(history.single.result.objectName, 'Eevee');
      expect(history.single.thumbnail, fakePhoto);

      repo.clear();
      expect(await repo.fetchHistory(), isEmpty);
    });
  });
}
