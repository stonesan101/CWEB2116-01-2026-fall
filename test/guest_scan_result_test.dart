// Story #100 - Show the scanned card without logging in; ask only to save.
//
// A saved login the server rejects (expired after an hour, or wiped when
// auth_server restarted) must never stand between the user and their card.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/screens/auth/auth_service.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/screens/scan/scan_flow.dart';
import 'package:flutter_application_1/screens/scan/scan_screen.dart';
import 'package:flutter_application_1/services/api_scan_history_repository.dart';
import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_application_1/services/identify_api.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'guest_access_test.dart' show RecordingHistoryRepository;

/// A valid 1x1 PNG standing in for the card photo (fake data).
final Uint8List photo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _staleToken = 'expired-token';
const _validToken = 'valid-token';

/// What the fake server answers when a scan is accepted.
http.Response _identified({int? scanId}) => http.Response(
      jsonEncode({
        'success': true,
        'data': {
          'id': 'upload-1',
          'scanId': scanId,
          'contentType': 'image/png',
          'sizeBytes': photo.length,
          'result': {
            'label': 'Pikachu',
            'confidence': 0.93,
            'cardId': 'sv03.5-025',
            'known': true,
          },
        },
      }),
      200,
    );

http.Response _rejected() => http.Response(
      jsonEncode({
        'success': false,
        'error': {
          'code': 'AUTH_INVALID',
          'message': 'The bearer token is invalid or expired.',
        },
      }),
      401,
    );

/// Holds a saved token the test chooses; signing out forgets it.
class TokenAuth implements AuthService {
  TokenAuth(this.token);

  String? token;
  int signOuts = 0;

  @override
  Future<String?> getToken() async => token;
  @override
  Future<bool> isLoggedIn() async => token != null;
  @override
  Future<void> signOut() async {
    signOuts++;
    token = null;
  }

  @override
  Future<String?> getDisplayName() async => token == null ? null : 'Ash';
  @override
  Future<String?> logIn(String email, String password) async => null;
  @override
  Future<String?> register(String name, String email, String password) async =>
      null;
}

/// A fake auth_server: accepts [_validToken] and guests, rejects any other
/// token with 401, like `POST /api/identify` (#48). [guestAnswer] replaces
/// the guest answer, e.g. to fail the retry.
class FakeServer {
  FakeServer({this.guestAnswer});

  final Future<http.Response> Function()? guestAnswer;

  /// The Authorization header of every request, null for none.
  final authHeaders = <String?>[];

  late final client = MockClient((request) async {
    final auth = request.headers['Authorization'];
    authHeaders.add(auth);
    if (auth == null) {
      return guestAnswer == null ? _identified() : guestAnswer!();
    }
    if (auth == 'Bearer $_validToken') return _identified(scanId: 7);
    return _rejected();
  });
}

const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

/// Camera permission denied, so the scanner offers "Choose a photo".
void _denyCamera() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_permissions, (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        return 0;
      case 'requestPermissions':
        return {1: 0};
    }
    return null;
  });
}

/// Pumps frames and lets real file and plugin I/O finish in between.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<CardDetails?> _pikachu(String id) async => const CardDetails(
      id: 'sv03.5-025',
      name: 'Pikachu',
      setName: '151',
      number: '025/165',
    );

/// Opens Home with Start Scanning wired to the real ScanScreen and
/// ResultScreen, then picks [photo] and taps Find Card.
Future<RecordingHistoryRepository> scanCard(
  WidgetTester tester, {
  required TokenAuth auth,
  required FakeServer server,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _denyCamera();
  addTearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_permissions, null));

  final identifyApi = IdentifyApi(
    baseUrl: Uri.parse('http://localhost:8080'),
    tokenProvider: auth.getToken,
    client: server.client,
  );
  final history = RecordingHistoryRepository();
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => startScanFlow(context),
          child: const Text('Start Scanning'),
        ),
      ),
    ),
    routes: {
      AppRoutes.scan: (_) => ScanScreen(
            identifyApi: identifyApi,
            onSessionExpired: auth.signOut,
            pickPhoto: () async => XFile.fromData(photo, mimeType: 'image/png'),
          ),
      AppRoutes.result: (context) {
        final args =
            ModalRoute.of(context)!.settings.arguments as ResultScreenArgs;
        return ResultScreen(
          authService: auth,
          imageBytes: args.imageBytes,
          result: args.result,
          loadCardDetails: _pikachu,
          historyRepository: args.canSave ? history : null,
          saved: args.saved,
        );
      },
      AppRoutes.login: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Leave Login'),
            ),
          ),
    },
  ));

  await tester.tap(find.text('Start Scanning'));
  await settle(tester);
  await tester.tap(find.widgetWithText(TextButton, 'Choose a photo'));
  await settle(tester);
  await tester.tap(find.text('Find Card'));
  await settle(tester);
  return history;
}

/// Scrolls the Result screen until the Save button with [label] shows.
Future<void> scrollToSave(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.scrollUntilVisible(
    button,
    200,
    scrollable: find
        .descendant(
          of: find.byType(ResultScreen),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pump();
}

void main() {
  group('AC1 an expired login still opens the card', () {
    testWidgets('S1 the result opens with the card details, no login prompt',
        (tester) async {
      final auth = TokenAuth(_staleToken);
      await scanCard(tester, auth: auth, server: FakeServer());

      expect(find.text('Scan Result'), findsOneWidget);
      expect(find.text('Pikachu'), findsWidgets);
      expect(find.textContaining('session has expired'), findsNothing);
      expect(find.widgetWithText(SnackBarAction, 'Log in'), findsNothing);
    });
  });

  group('AC2 and security 1: the rejected login is forgotten', () {
    testWidgets('S2 the stale token is cleared and the retry sends none',
        (tester) async {
      final auth = TokenAuth(_staleToken);
      final server = FakeServer();
      await scanCard(tester, auth: auth, server: server);

      expect(auth.signOuts, 1);
      expect(await auth.isLoggedIn(), isFalse);
      expect(server.authHeaders, ['Bearer $_staleToken', null]);
    });
  });

  group('AC3 saving is the only step that asks to log in', () {
    testWidgets('S3 Save asks to log in; Cancel keeps the card on screen',
        (tester) async {
      final auth = TokenAuth(_staleToken);
      final history = await scanCard(tester, auth: auth, server: FakeServer());

      await scrollToSave(tester, 'Save to History');
      await tester.tap(find.text('Save to History'));
      await settle(tester);
      expect(find.text('Log in to save'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.text('Scan Result'), findsOneWidget);
      expect(find.text('Save to History'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('151 · 025/165'),
        -200,
        scrollable: find
            .descendant(
              of: find.byType(ResultScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Pikachu'), findsWidgets);
      expect(history.saved, isEmpty);
      expect(find.text('Log in to save'), findsNothing);
    });

    testWidgets('S4 logging in from the prompt saves the scan', (tester) async {
      final auth = TokenAuth(_staleToken);
      final history = await scanCard(tester, auth: auth, server: FakeServer());

      await scrollToSave(tester, 'Save to History');
      await tester.tap(find.text('Save to History'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await settle(tester);
      auth.token = _validToken; // the user logs in on the Login screen
      await tester.tap(find.text('Leave Login'));
      await settle(tester);

      expect(history.saved, hasLength(1));
      expect(find.text('Saved to History'), findsOneWidget); // snack bar
    });
  });

  group('AC4 guests and signed-in users are unchanged', () {
    testWidgets('S5 a guest goes straight to the result with one request',
        (tester) async {
      final auth = TokenAuth(null);
      final server = FakeServer();
      await scanCard(tester, auth: auth, server: server);

      expect(find.text('Scan Result'), findsOneWidget);
      expect(server.authHeaders, [null]);
      expect(auth.signOuts, 0);
    });

    testWidgets('S6 a valid login is kept and the scan is saved by the server',
        (tester) async {
      final auth = TokenAuth(_validToken);
      final server = FakeServer();
      await scanCard(tester, auth: auth, server: server);

      expect(find.text('Scan Result'), findsOneWidget);
      expect(server.authHeaders, ['Bearer $_validToken']);
      expect(auth.signOuts, 0);
      expect(await auth.isLoggedIn(), isTrue);
      await scrollToSave(tester, 'Saved');
      expect(find.text('Saved'), findsOneWidget);
    });
  });

  group('AC5 a failed guest retry shows the error with no Log in button', () {
    Future<void> expectErrorKeepsPhoto(
      WidgetTester tester,
      Future<http.Response> Function() guestAnswer,
      String message,
    ) async {
      final auth = TokenAuth(_staleToken);
      await scanCard(tester,
          auth: auth, server: FakeServer(guestAnswer: guestAnswer));

      expect(find.textContaining(message), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, 'Log in'), findsNothing);
      expect(find.text('Scan Result'), findsNothing);
      // The photo stays so the user can try again or retake it.
      expect(find.text('Find Card'), findsOneWidget);
    }

    testWidgets('S7 offline on the retry', (tester) async {
      await expectErrorKeepsPhoto(
        tester,
        () async => throw http.ClientException('offline'),
        'Could not reach the server',
      );
    });

    testWidgets('S8 rate limited on the retry', (tester) async {
      await expectErrorKeepsPhoto(
        tester,
        () async => http.Response(
            jsonEncode({
              'success': false,
              'error': {
                'code': 'RATE_LIMITED',
                'message': 'Too many scans. Please wait a minute.',
              },
            }),
            429),
        'Too many scans',
      );
    });

    testWidgets('S9 the server rejects the guest too', (tester) async {
      await expectErrorKeepsPhoto(
        tester,
        () async => _rejected(),
        'could not be identified',
      );
    });
  });

  group('AC6 saving never falls back to a guest scan', () {
    test('S10 a save with an expired login asks to log in, one request',
        () async {
      final server = FakeServer();
      final identifyApi = IdentifyApi(
        baseUrl: Uri.parse('http://localhost:8080'),
        tokenProvider: () async => _staleToken,
        client: server.client,
      );
      final repository = ApiScanHistoryRepository(
        baseUrl: Uri.parse('http://localhost:8080'),
        tokenProvider: () async => _staleToken,
        identifyApi: identifyApi,
        client: server.client,
      );

      await expectLater(
        repository.saveScan(
          (await identifyApi.identify(photo, asGuest: true)).toScanResult(),
          thumbnail: photo,
        ),
        throwsA(isA<ScanHistoryException>().having(
            (e) => e.message, 'message', contains('log in'))),
      );
      // The guest scan above, then one save attempt with the token.
      expect(server.authHeaders, [null, 'Bearer $_staleToken']);
    });

    test('S11 asGuest sends no token even when one is saved', () async {
      final server = FakeServer();
      final api = IdentifyApi(
        baseUrl: Uri.parse('http://localhost:8080'),
        tokenProvider: () async => _validToken,
        client: server.client,
      );

      final result = await api.identify(photo, asGuest: true);

      expect(server.authHeaders, [null]);
      expect(result.scanId, isNull);
    });
  });
}
