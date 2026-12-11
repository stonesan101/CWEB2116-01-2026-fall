// Story #48 - Guests can use the whole app; saving needs an account.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/app_preferences.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/auth/auth_service.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/auth/register_screen.dart';
import 'package:flutter_application_1/screens/home/home_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/health_api.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A valid 1x1 PNG standing in for the captured photo (fake data).
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Records saved scans; history itself is always empty.
class RecordingHistoryRepository implements ScanHistoryRepository {
  final saved = <ScanResult>[];
  Object? saveError;

  @override
  Future<ScanHistoryPage> fetchHistory({String? before}) async =>
      const ScanHistoryPage([]);

  @override
  Future<Uint8List?> fetchThumbnail(ScanHistoryEntry entry) async => null;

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

/// Answers isLoggedIn only when the test completes [answer].
class SlowAuth extends StubAuth {
  final answer = Completer<bool>();

  @override
  Future<bool> isLoggedIn() => answer.future;
}

/// A fake backend health check (#10), so these tests never send GET /api/health
/// and only the auth requests they expect show up in [withFakeServer]'s calls.
Future<HealthStatus> serverDown() async => HealthStatus.unreachable;

/// Runs [body] with a fake auth server that accepts every account. The paths
/// it was sent are added to [calls].
Future<void> withFakeServer(
  List<String> calls,
  Future<void> Function() body,
) => http.runWithClient(
  body,
  () => MockClient((request) async {
    calls.add(request.url.path);
    return http.Response(
      jsonEncode({'token': 'test-token', 'name': 'Ash'}),
      200,
    );
  }),
);

/// Opens just the Result screen, so the test controls when [auth] answers.
Future<RecordingHistoryRepository> openResultWith(
  WidgetTester tester,
  AuthService auth,
) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = RecordingHistoryRepository();
  await tester.pumpWidget(
    MaterialApp(
      home: ResultScreen(
        authService: auth,
        result: ScanResult.placeholder,
        historyRepository: repo,
      ),
    ),
  );
  await settle(tester);
  return repo;
}

/// Fills in the Log in form and submits it.
Future<void> submitLogin(WidgetTester tester) async {
  final login = find.byType(LoginScreen);
  final fields = find.descendant(
    of: login,
    matching: find.byType(TextFormField),
  );
  await tester.enterText(fields.at(0), 'ash@test.local');
  await tester.enterText(fields.at(1), 'Test1234!');
  final button = find.descendant(
    of: login,
    matching: find.widgetWithText(FilledButton, 'Log in'),
  );
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await settle(tester, 10);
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
      healthChecker: serverDown,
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
    final calls = <String>[];
    await withFakeServer(calls, () async {
      final repo = await openScanResult(tester);
      await tapSave(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await settle(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(repo.saved, isEmpty, reason: 'nothing is saved before logging in');

      // The real onLoginSuccess returns to the result instead of Home.
      await submitLogin(tester);

      expect(calls, ['/login']);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(ResultScreen), findsOneWidget);
      expect(repo.saved.single.objectName, 'Pikachu');
      expect(find.text('Saved to History'), findsOneWidget);

      // Closing the result returns to a Home that knows the user is now
      // signed in.
      await tester.tap(find.byTooltip('Back to Home'));
      await settle(tester, 8);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Guest'), findsNothing);
      expect(find.text('Ash'), findsOneWidget);
    });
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
    await tester.pumpWidget(
      ObjectScannerApp(
        baseUrl: 'http://localhost:8080',
        healthChecker: serverDown,
      ),
    );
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

  testWidgets('G9 register, then log in, then the save carries on', (
    tester,
  ) async {
    final calls = <String>[];
    await withFakeServer(calls, () async {
      final repo = await openScanResult(tester);
      await tapSave(tester);
      await tester.tap(find.text('Create account'));
      await settle(tester);

      final register = find.byType(RegisterScreen);
      final fields = find.descendant(
        of: register,
        matching: find.byType(TextFormField),
      );
      await tester.enterText(fields.at(0), 'Ash');
      await tester.enterText(fields.at(1), 'ash@test.local');
      await tester.enterText(fields.at(2), 'Test1234!');
      await tester.enterText(fields.at(3), 'Test1234!');
      final create = find.descendant(
        of: register,
        matching: find.widgetWithText(FilledButton, 'Create account'),
      );
      await tester.ensureVisible(create);
      await tester.pump();
      await tester.tap(create);
      await settle(tester, 10);

      // A new account still logs in before anything is saved.
      expect(find.byType(RegisterScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(repo.saved, isEmpty);

      await submitLogin(tester);

      expect(calls, ['/register', '/login']);
      expect(find.byType(ResultScreen), findsOneWidget);
      expect(repo.saved.single.objectName, 'Pikachu');
      expect(find.text('Saved'), findsOneWidget);
    });
  });

  testWidgets('G10 a double tap on Save saves once', (tester) async {
    final auth = SlowAuth();
    final repo = await openResultWith(tester, auth);

    await tapSave(tester);
    await tester.tap(find.text('Save to History'));
    await tester.pump();
    auth.answer.complete(true);
    await settle(tester);

    expect(repo.saved, hasLength(1));
  });

  testWidgets('G11 a double tap by a guest asks once, and cancel resets it', (
    tester,
  ) async {
    final auth = SlowAuth();
    final repo = await openResultWith(tester, auth);

    await tapSave(tester);
    await tester.tap(find.text('Save to History'));
    await tester.pump();
    auth.answer.complete(false);
    await settle(tester);

    expect(find.text('Log in to save'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(find.text('Log in to save'), findsNothing);
    expect(repo.saved, isEmpty);

    // The button works again after cancelling.
    await tapSave(tester);
    expect(find.text('Log in to save'), findsOneWidget);
  });

  testWidgets('G12 guest preferences are kept after reopening the app', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<Finder> openSettings() async {
      await tester.pumpWidget(
        ObjectScannerApp(
          key: UniqueKey(), // a fresh app, as after a restart
          baseUrl: 'http://localhost:8080',
          preferences: await AppPreferences.load(),
          healthChecker: serverDown,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Settings'));
      await settle(tester, 3);
      expect(find.text('Guest'), findsOneWidget);
      final vibration = find.widgetWithText(SwitchListTile, 'Vibration');
      await tester.ensureVisible(vibration);
      await tester.pump();
      return vibration;
    }

    var vibration = await openSettings();
    expect(tester.widget<SwitchListTile>(vibration).value, isTrue);
    await tester.tap(vibration);
    await tester.pump();

    vibration = await openSettings();
    expect(tester.widget<SwitchListTile>(vibration).value, isFalse);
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
      final history = (await repo.fetchHistory()).entries;
      expect(history.single.result.objectName, 'Eevee');
      expect(history.single.thumbnail, fakePhoto);

      repo.clear();
      expect((await repo.fetchHistory()).entries, isEmpty);
    });
  });
}
