// Story #58: "Was this correct?" on the Result screen.
// Test names start with the acceptance criterion they cover.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/models/scan_feedback.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/api_scan_history_repository.dart';
import 'package:flutter_application_1/services/feedback_api.dart';
import 'package:flutter_application_1/services/identify_api.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_application_1/theme/app_theme.dart';
import 'package:flutter_application_1/widgets/spinning_poke_ball.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'guest_access_test.dart' show RecordingHistoryRepository, StubAuth;

final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const pikachu = ScanResult(
  objectName: 'Pikachu',
  confidence: 0.93,
  category: 'Pokémon Card',
  description: 'An Electric-type Pokémon card.',
);
const eevee = CardChoice(id: 'test-133', name: 'Eevee', setName: 'Test Set', number: '133');

/// Records every answer; fails while [error] is set, waits while [gate] is.
class FakeFeedback {
  final sent = <(String, ScanFeedback)>[];
  Object? error;
  Completer<void>? gate;

  Future<void> call(String scanId, ScanFeedback feedback) async {
    sent.add((scanId, feedback));
    await gate?.future;
    if (error != null) throw error!;
  }
}

/// Answers searches with [cards], or fails while [error] is set.
class FakeSearch {
  final queries = <String>[];
  List<CardChoice> cards = [eevee];
  Object? error;

  Future<List<CardChoice>> call(String query) async {
    queries.add(query);
    if (error != null) throw error!;
    return cards;
  }
}

late FakeFeedback feedback;
late FakeSearch search;

Future<void> openResult(
  WidgetTester tester, {
  ScanResult result = pikachu,
  String? scanId = '42',
  ScanFeedback? saved,
  bool signedIn = true,
  ScanHistoryRepository? repository,
  Size size = const Size(1080, 2340),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: ResultScreen(
      authService: StubAuth(signedIn: signedIn),
      result: result,
      imageBytes: fakePhoto,
      scanId: scanId,
      feedback: saved,
      historyRepository: repository,
      saveFeedback: feedback.call,
      searchCards: search.call,
    ),
  ));
  await tester.pump();
}

Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200,
      scrollable: find
          .descendant(
              of: find.byType(ResultScreen), matching: find.byType(Scrollable))
          .first);
  await tester.pump();
}

Future<void> answer(WidgetTester tester, String label) async {
  final button = find.widgetWithText(OutlinedButton, label);
  await scrollTo(tester, button);
  await tester.tap(button);
  await tester.pump();
}

/// Filled in yellow when it is the saved answer.
bool isSelected(WidgetTester tester, String label) =>
    tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
        .style
        ?.backgroundColor
        ?.resolve({}) ==
    AppColors.yellow;

void main() {
  setUp(() {
    feedback = FakeFeedback();
    search = FakeSearch();
  });

  group('AC7 the question', () {
    testWidgets('is shown with Yes and No for a saved scan', (tester) async {
      await openResult(tester);
      await scrollTo(tester, find.text('Was this correct?'));
      expect(find.widgetWithText(OutlinedButton, 'Yes'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'No'), findsOneWidget);
    });

    testWidgets('is hidden for a scan that is not saved and cannot be',
        (tester) async {
      await openResult(tester, scanId: null);
      expect(find.text('Was this correct?'), findsNothing);
    });

    testWidgets('is not asked about a card that was not recognised',
        (tester) async {
      await openResult(tester,
          result: const ScanResult(
              objectName: 'Unknown card',
              confidence: 0.2,
              category: '',
              description: '',
              known: false));
      expect(find.text('Was this correct?'), findsNothing);
    });
  });

  group('AC8 Yes', () {
    testWidgets('saves, thanks the user and shows the saved answer',
        (tester) async {
      await openResult(tester);
      await answer(tester, 'Yes');
      await tester.pump();

      expect(feedback.sent.single.$1, '42');
      expect(feedback.sent.single.$2.isCorrect, isTrue);
      expect(find.text('Thanks for your feedback!'), findsOneWidget);
      expect(isSelected(tester, 'Yes'), isTrue);
      expect(isSelected(tester, 'No'), isFalse);
    });

    testWidgets('an answer saved earlier is shown as selected', (tester) async {
      await openResult(tester, saved: const ScanFeedback.wrong(eevee));
      await scrollTo(tester, find.text('Was this correct?'));
      expect(isSelected(tester, 'No'), isTrue);
      expect(find.textContaining('Eevee'), findsOneWidget);
    });

    testWidgets('a signed-in scan that was not saved is saved first',
        (tester) async {
      final repository = RecordingHistoryRepository();
      await openResult(tester, scanId: null, repository: repository);
      await answer(tester, 'Yes');
      await tester.pump();
      expect(repository.saved, hasLength(1));
      expect(feedback.sent.single.$1, 'saved-1');
    });
  });

  group('AC9 No', () {
    testWidgets('opens the picker, and picking a card saves the correction',
        (tester) async {
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'eev');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(search.queries.last, 'eev');
      await tester.tap(find.text('Eevee'));
      await tester.pumpAndSettle();

      final (id, sent) = feedback.sent.single;
      expect(id, '42');
      expect(sent.isCorrect, isFalse);
      expect(sent.correctedCard?.id, 'test-133');
      expect(isSelected(tester, 'No'), isTrue);
    });

    testWidgets('Not sure saves a wrong answer without a card', (tester) async {
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not sure'));
      await tester.pumpAndSettle();

      expect(feedback.sent.single.$2.isCorrect, isFalse);
      expect(feedback.sent.single.$2.correctedCard, isNull);
    });

    testWidgets('Cancel saves nothing', (tester) async {
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();

      expect(feedback.sent, isEmpty);
      expect(isSelected(tester, 'No'), isFalse);
    });

    testWidgets('one letter does not search', (tester) async {
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'e');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(search.queries, isEmpty);
    });

    testWidgets('no matches says so', (tester) async {
      search.cards = [];
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.text('No cards found.'), findsOneWidget);
    });

    testWidgets('a failed search offers Retry', (tester) async {
      search.error = const FeedbackException('Could not reach the server.');
      await openResult(tester);
      await answer(tester, 'No');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'eev');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.text('Could not reach the server.'), findsOneWidget);

      search.error = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Eevee'), findsOneWidget);
    });
  });

  group('AC10 low confidence', () {
    const unsure = ScanResult(
      objectName: 'Pikachu',
      confidence: 0.62,
      category: 'Pokémon Card',
      description: 'An Electric-type Pokémon card.',
      lowConfidence: true,
    );

    testWidgets('shows the badge and puts the question above the details',
        (tester) async {
      await openResult(tester, result: unsure);
      expect(find.text('Not sure about this one'), findsOneWidget);
      await scrollTo(tester, find.text('Description'));
      expect(
        tester.getTopLeft(find.text('Was this correct?')).dy,
        lessThan(tester.getTopLeft(find.text('Description')).dy),
      );
    });

    testWidgets('a confident result has no badge and the question below',
        (tester) async {
      await openResult(tester);
      expect(find.text('Not sure about this one'), findsNothing);
      await scrollTo(tester, find.text('Was this correct?'));
      expect(
        tester.getTopLeft(find.text('Was this correct?')).dy,
        greaterThan(tester.getTopLeft(find.text('Description')).dy),
      );
    });
  });

  group('AC11 a failed save', () {
    for (final (name, error, message) in [
      ('network', const FeedbackException('Could not reach the server. Check your connection.'),
          'Could not reach the server. Check your connection.'),
      ('timeout', const FeedbackException('The server took too long to respond.'),
          'The server took too long to respond.'),
      ('unexpected error', StateError('http://10.0.0.5/secret'),
          'Your answer could not be saved.'),
    ]) {
      testWidgets('($name) shows the error with Retry and keeps the choice',
          (tester) async {
        feedback.error = error;
        await openResult(tester);
        await answer(tester, 'No');
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'eev');
        await tester.pumpAndSettle(const Duration(milliseconds: 500));
        await tester.tap(find.text('Eevee'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('10.0.0.5'), findsNothing);

        feedback.error = null;
        await scrollTo(tester, find.widgetWithText(TextButton, 'Retry'));
        await tester.tap(find.widgetWithText(TextButton, 'Retry'));
        await tester.pumpAndSettle();

        expect(feedback.sent, hasLength(2));
        expect(feedback.sent.last.$2.isCorrect, isFalse);
        expect(feedback.sent.last.$2.correctedCard?.id, 'test-133');
        expect(find.text('Thanks for your feedback!'), findsOneWidget);
      });
    }
  });

  group('AC12 guests', () {
    testWidgets('see the question, and an answer asks them to log in',
        (tester) async {
      await openResult(tester,
          scanId: null,
          signedIn: false,
          repository: RecordingHistoryRepository());
      await answer(tester, 'Yes');
      await tester.pumpAndSettle();

      expect(find.text('Log in to give feedback'), findsOneWidget);
      expect(find.text('Log in'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(feedback.sent, isEmpty);
      expect(isSelected(tester, 'Yes'), isFalse);
    });
  });

  group('AC13 look', () {
    testWidgets('the spinning Poké Ball shows while saving', (tester) async {
      feedback.gate = Completer();
      await openResult(tester);
      await answer(tester, 'Yes');
      expect(find.byType(SpinningPokeBall), findsOneWidget);
      feedback.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SpinningPokeBall), findsNothing);
    });

    for (final (name, size) in [
      ('small', const Size(960, 1704)), // 320 x 568
      ('large', const Size(1290, 2796)), // 430 x 932
    ]) {
      testWidgets('fits a $name phone with the picker open', (tester) async {
        await openResult(
            tester,
            size: size,
            result: const ScanResult(
                objectName: 'Pikachu',
                confidence: 0.4,
                category: 'Pokémon Card',
                description: '',
                lowConfidence: true));
        await answer(tester, 'No');
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'eev');
        await tester.pumpAndSettle(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
      });
    }

    // PR #85 review: on a phone with a gesture or button nav bar, Not sure
    // and Cancel were drawn under it.
    testWidgets('the picker stays above the Android nav bar', (tester) async {
      const navBar = 48.0; // logical pixels
      tester.view.padding = const FakeViewPadding(bottom: navBar * 3);
      tester.view.viewPadding = const FakeViewPadding(bottom: navBar * 3);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await openResult(tester, size: const Size(1080, 2400));
      await answer(tester, 'No');
      await tester.pumpAndSettle();

      final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      for (final finder in [
        find.widgetWithText(OutlinedButton, 'Not sure'),
        find.byTooltip('Cancel'),
      ]) {
        expect(tester.getRect(finder).bottom, lessThanOrEqualTo(screen - navBar),
            reason: '$finder');
        expect(finder.hitTestable(), findsOneWidget, reason: '$finder');
      }
    });

    test('no hard-coded colors or font sizes in the new widgets', () {
      for (final path in [
        'lib/screens/scan/card_picker.dart',
        'lib/screens/scan/feedback_panel.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(source, isNot(contains('Color(0x')), reason: path);
        expect(source, isNot(contains(RegExp(r'(?<!App)Colors\.'))), reason: path);
        expect(source, isNot(contains('fontSize')), reason: path);
      }
    });
  });

  group('FeedbackApi', () {
    late List<http.Request> requests;
    late Future<http.Response> Function(http.Request) reply;

    FeedbackApi api({String? token = 'test-token'}) => FeedbackApi(
          baseUrl: Uri.parse('http://localhost:8080'),
          tokenProvider: () async => token,
          timeout: const Duration(milliseconds: 200),
          client: MockClient((request) {
            requests.add(request);
            return reply(request);
          }),
        );

    setUp(() {
      requests = [];
      reply = (_) async => http.Response('{}', 201);
    });

    test('AC8 posts the answer with the token', () async {
      await api().send('42', const ScanFeedback.correct());
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/feedback');
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(jsonDecode(request.body), {'scanId': 42, 'isCorrect': true});
    });

    test('AC9 sends the corrected card, or none for Not sure', () async {
      await api().send('42', const ScanFeedback.wrong(eevee));
      await api().send('42', const ScanFeedback.wrong());
      expect(jsonDecode(requests[0].body),
          {'scanId': 42, 'isCorrect': false, 'correctedCardId': 'test-133'});
      expect(jsonDecode(requests[1].body), {'scanId': 42, 'isCorrect': false});
    });

    test('AC3 200 (an update) is a success too', () async {
      reply = (_) async => http.Response('{}', 200);
      await api().send('42', const ScanFeedback.correct());
    });

    for (final (name, answer, message) in [
      ('server error', () async => http.Response('{"error":"x"}', 500),
          'Your answer could not be saved.'),
      ('expired session', () async => http.Response('{}', 401),
          'Your session has expired. Please log in again.'),
      ('network failure', () async => throw http.ClientException('down'),
          'Could not reach the server. Check your connection.'),
      ('timeout', () => Completer<http.Response>().future,
          'The server took too long to respond.'),
    ]) {
      test('AC11 $name is a FeedbackException', () async {
        reply = (_) => answer();
        await expectLater(
          api().send('42', const ScanFeedback.correct()),
          throwsA(isA<FeedbackException>()
              .having((e) => e.message, 'message', message)),
        );
      });
    }

    test('AC12 nobody signed in is asked to log in, with no request',
        () async {
      await expectLater(api(token: null).send('42', const ScanFeedback.correct()),
          throwsA(isA<FeedbackException>()));
      expect(requests, isEmpty);
    });
  });

  group('AC10 identify response', () {
    Map<String, dynamic> body({Object? lowConfidence}) => {
          'success': true,
          'data': {
            'id': 'identification-1',
            'scanId': 5,
            'result': {
              'label': 'Pikachu',
              'confidence': 0.6,
              'cardId': 'test-025',
              'known': true,
              'lowConfidence': ?lowConfidence,
            },
          },
        };

    test('lowConfidence reaches the Result screen', () {
      expect(IdentifyResult.fromJson(body(lowConfidence: true))
          .toScanResult()
          .lowConfidence, isTrue);
      expect(IdentifyResult.fromJson(body(lowConfidence: false))
          .toScanResult()
          .lowConfidence, isFalse);
    });

    test('a missing lowConfidence is false, a wrong type is invalid', () {
      expect(IdentifyResult.fromJson(body()).lowConfidence, isFalse);
      expect(() => IdentifyResult.fromJson(body(lowConfidence: 'yes')),
          throwsFormatException);
    });
  });

  group('AC6 feedback in History', () {
    Future<ScanHistoryPage> page(List<Map<String, Object?>> scans) =>
        ApiScanHistoryRepository(
          baseUrl: Uri.parse('http://localhost:8080'),
          tokenProvider: () async => 'test-token',
          identifyApi: IdentifyApi(
              baseUrl: Uri.parse('http://localhost:8080'),
              tokenProvider: () async => 'test-token'),
          client: MockClient((_) async =>
              http.Response(jsonEncode({'scans': scans, 'next': null}), 200)),
        ).fetchHistory();

    Map<String, Object?> scan(String feedback, [Map<String, String>? card]) => {
          'id': 1,
          'cardName': 'Pikachu',
          'set': 'Test Set',
          'number': '025',
          'confidence': 0.97,
          'feedback': feedback,
          'correctedCard': card,
          'createdAt': '2026-12-01T10:30:00.000Z',
        };

    test('is read from the server', () async {
      final entries = (await page([
        scan('none'),
        scan('correct'),
        scan('wrong', {'id': 'test-133', 'name': 'Eevee'}),
      ]))
          .entries;
      expect(entries[0].feedback, isNull);
      expect(entries[1].feedback?.isCorrect, isTrue);
      expect(entries[2].feedback?.isCorrect, isFalse);
      expect(entries[2].feedback?.correctedCard?.name, 'Eevee');
    });

    testWidgets('shows on the scan in the list', (tester) async {
      final repository = MockScanHistoryRepository(
        authService: StubAuth(signedIn: true),
        delay: Duration.zero,
        entries: [
          ScanHistoryEntry(
            id: '1',
            result: pikachu,
            scannedAt: DateTime(2026, 12, 1),
            feedback: const ScanFeedback.wrong(eevee),
          ),
          ScanHistoryEntry(
            id: '2',
            result: pikachu,
            scannedAt: DateTime(2026, 11, 30),
            feedback: const ScanFeedback.correct(),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp(
        home: HistoryScreen(
            authService: StubAuth(signedIn: true), repository: repository),
      ));
      await tester.pumpAndSettle();
      expect(find.text('You said: it was Eevee'), findsOneWidget);
      expect(find.text('You said: correct'), findsOneWidget);
    });
  });
}
