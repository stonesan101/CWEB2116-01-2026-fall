// Story #9 - Identification Result UI.
// Test IDs (T#, N#, S#) match the HW01 Testing Document.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// A valid 1x1 PNG, standing in for a captured photo (fake data).
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// What the result route returned when it closed (true = Scan Again).
class RouteOutcome {
  bool closed = false;
  Object? value;
}

/// Starts the app at phone size and opens the result route the same way the
/// scanner does.
Future<RouteOutcome> openResult(
  WidgetTester tester, {
  ResultScreenArgs? args,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  if (textScale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  await tester.pumpWidget(ObjectScannerApp(baseUrl: 'http://localhost:8080'));
  await tester.pump(const Duration(seconds: 1));

  final navigator = tester.state<NavigatorState>(find.byType(Navigator));
  final outcome = RouteOutcome();
  navigator.pushNamed(AppRoutes.result, arguments: args).then((value) {
    outcome
      ..closed = true
      ..value = value;
  });
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return outcome;
}

/// Scrolls the result list until [finder] is fully on screen.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.descendant(
      of: find.byType(ResultScreen),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(finder);
  await tester.pump();
}

void main() {
  setUp(() {
    // Signed in by default; S1 clears this.
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  group('ScanResult model', () {
    test('formats confidence as a whole percentage with a level', () {
      expect(ScanResult.placeholder.confidencePercent, 93);
      expect(ScanResult.placeholder.confidenceLevel, ConfidenceLevel.high);
    });
  });

  testWidgets('T1 (AC1) captured image is displayed', (tester) async {
    await openResult(tester, args: ResultScreenArgs(imageBytes: fakePhoto));

    final image = tester.widget<Image>(
      find.descendant(
        of: find.byType(ResultScreen),
        matching: find.byType(Image),
      ),
    );
    expect(image.image, isA<MemoryImage>());
    expect(image.semanticLabel, 'Captured photo');
  });

  testWidgets('T2 (AC2, AC3, AC4) name, confidence and category are shown', (
    tester,
  ) async {
    await openResult(
      tester,
      args: ResultScreenArgs(
        imageBytes: fakePhoto,
        result: const ScanResult(
          objectName: 'Charmander',
          confidence: 0.61,
          category: 'Pokémon Card',
          description: 'A Fire-type Pokémon card.',
        ),
      ),
    );

    expect(find.text('Charmander'), findsOneWidget);
    expect(find.text('61%'), findsOneWidget);
    expect(find.text('Medium confidence'), findsOneWidget);
    expect(find.text('Pokémon Card'), findsOneWidget);
  });

  testWidgets('T3 (AC5) description area is shown', (tester) async {
    await openResult(tester, args: ResultScreenArgs(imageBytes: fakePhoto));

    await scrollTo(tester, find.text('Description'));
    expect(find.text('Description'), findsOneWidget);
    expect(find.textContaining('Electric-type Pokémon card'), findsOneWidget);
  });

  testWidgets('T4 (AC6) Scan Again closes the result and asks to scan again', (
    tester,
  ) async {
    final route = await openResult(
      tester,
      args: ResultScreenArgs(imageBytes: fakePhoto),
    );

    await scrollTo(tester, find.text('Scan Again'));
    await tester.tap(find.text('Scan Again'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(route.closed, isTrue);
    expect(route.value, isTrue);
    expect(find.byType(ResultScreen), findsNothing);
  });

  testWidgets('T5 (AC7) feedback buttons record the answer', (tester) async {
    await openResult(tester, args: ResultScreenArgs(imageBytes: fakePhoto));

    await scrollTo(tester, find.text('Was this result correct?'));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Yes'));
    await tester.pump();

    expect(find.text('Thanks for your feedback!'), findsOneWidget);
    final yes = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Yes'),
    );
    expect(
      yes.style?.backgroundColor?.resolve({}),
      isNotNull,
      reason: 'the chosen answer is highlighted',
    );
  });

  testWidgets('T6 (AC8) placeholder data works with no API data', (
    tester,
  ) async {
    // No arguments at all: the screen falls back to the mock result.
    await openResult(tester);

    expect(find.text('Pikachu'), findsOneWidget);
    expect(find.text('93%'), findsOneWidget);
    expect(find.text('Pokémon Card'), findsOneWidget);
    expect(find.text('No photo available'), findsOneWidget);
  });

  testWidgets('T7 Done returns to Home without scanning again', (tester) async {
    final route = await openResult(
      tester,
      args: ResultScreenArgs(imageBytes: fakePhoto),
    );

    await tester.tap(find.byTooltip('Back to Home'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(route.closed, isTrue);
    expect(route.value, isFalse);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('T8 large text (200%) does not overflow', (tester) async {
    await openResult(
      tester,
      args: ResultScreenArgs(imageBytes: fakePhoto),
      textScale: 2.0,
    );

    expect(find.text('Pikachu'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('N1 missing or corrupt photo shows a placeholder, not a crash', (
    tester,
  ) async {
    await openResult(
      tester,
      args: ResultScreenArgs(imageBytes: Uint8List.fromList([1, 2, 3, 4])),
    );
    // Let the image decoder reject the corrupt bytes.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    expect(find.text('No photo available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('N2 invalid result values are shown safely', (tester) async {
    await openResult(
      tester,
      args: const ResultScreenArgs(
        result: ScanResult(
          objectName: '   ',
          confidence: 1.7,
          category: '',
          description: '',
        ),
      ),
    );

    expect(find.text('Unknown object'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget, reason: 'clamped to 100');
    expect(find.text('Uncategorized'), findsOneWidget);
    await scrollTo(tester, find.text('No description available yet.'));
    expect(find.text('No description available yet.'), findsOneWidget);

    // Below zero is clamped to 0% and flagged as low confidence.
    expect(
      const ScanResult(
        objectName: 'X',
        confidence: -0.3,
        category: 'X',
        description: 'X',
      ).confidencePercent,
      0,
    );
  });

  testWidgets('S1 signed-out users cannot see scan results', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await openResult(tester, args: ResultScreenArgs(imageBytes: fakePhoto));

    expect(find.text('Sign in required'), findsOneWidget);
    expect(find.text('Pikachu'), findsNothing);
    expect(find.text('93%'), findsNothing);
    expect(find.byType(Image), findsNothing);

    await tester.tap(find.text('Log in'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('S2 no internal API information is displayed', (tester) async {
    await openResult(tester, args: ResultScreenArgs(imageBytes: fakePhoto));

    // Collect the text at every scroll position: the list drops cards that
    // scroll off screen, so reading only at the end would miss some.
    final seen = <String>{};
    void collect() => seen.addAll(
      tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(ResultScreen),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? ''),
    );
    collect();
    for (final stop in ['Description', 'Was this result correct?', 'Done']) {
      await scrollTo(tester, find.text(stop));
      collect();
    }
    expect(seen, contains('Description'), reason: 'description was checked');
    final shown = seen.join(' ').toLowerCase();

    for (final secret in [
      'http',
      'localhost',
      '/api',
      'token',
      'test-token',
      'bearer',
      'exception',
    ]) {
      expect(shown, isNot(contains(secret)), reason: 'leaked "$secret"');
    }
    // Implementation words such as "API" or "server" (Copilot review on #31).
    final internalWords = RegExp(r'\b(api|server|endpoint)\b');
    expect(
      internalWords.firstMatch(shown)?.group(0),
      isNull,
      reason: 'mentions internal implementation details',
    );
  });

  testWidgets('N3 non-finite confidence (NaN, infinity) does not crash', (
    tester,
  ) async {
    ScanResult withConfidence(double value) => ScanResult(
      objectName: 'Pikachu',
      confidence: value,
      category: 'Pokémon Card',
      description: 'A test card.',
    );

    expect(withConfidence(double.nan).confidencePercent, 0);
    expect(withConfidence(double.nan).confidenceLevel, ConfidenceLevel.low);
    expect(withConfidence(double.infinity).confidencePercent, 100);
    expect(withConfidence(double.negativeInfinity).confidencePercent, 0);

    await openResult(
      tester,
      args: ResultScreenArgs(result: withConfidence(double.nan)),
    );
    expect(find.text('0%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
