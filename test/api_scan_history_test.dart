// Story #56: History shows the user's real scans from the server.
// Test names start with the acceptance criterion they cover.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/screens/scan/scan_screen.dart';
import 'package:flutter_application_1/services/api_scan_history_repository.dart';
import 'package:flutter_application_1/services/identify_api.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes/fake_health.dart';

/// A valid 1x1 PNG standing in for a photo (fake data).
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Map<String, Object?> scanJson(int id, {String? cardName = 'Pikachu'}) => {
  'id': id,
  'cardName': cardName,
  'set': cardName == null ? null : '151',
  'number': cardName == null ? null : '025',
  'confidence': cardName == null ? null : 0.97,
  'feedback': null,
  'createdAt': '2026-12-01T10:30:00.000Z',
};

/// The history routes of the server, in memory.
class FakeServer {
  /// Newest first.
  List<Map<String, Object?>> scans = [];
  final requests = <http.BaseRequest>[];

  /// When set, every request is answered by this instead.
  Future<http.Response> Function()? answer;

  late final client = MockClient((request) async {
    requests.add(request);
    if (answer != null) return answer!();
    if (request.headers['Authorization'] != 'Bearer test-token') {
      return http.Response('{"error":"Invalid or missing token"}', 401);
    }
    final path = request.url.pathSegments;
    if (path.last == 'image') return http.Response.bytes(fakePhoto, 200);
    if (path.last == 'identify') {
      scans = [scanJson(99, cardName: 'Saved Eevee'), ...scans];
      return http.Response(jsonEncode(identified(scanId: 99)), 200);
    }
    if (request.method == 'DELETE') {
      final before = scans.length;
      scans = scans.where((s) => '${s['id']}' != path.last).toList();
      return http.Response('', scans.length == before ? 404 : 204);
    }
    final limit = int.parse(request.url.queryParameters['limit']!);
    final start = int.parse(request.url.queryParameters['before'] ?? '0');
    final end = start + limit;
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'scans': scans.skip(start).take(limit).toList(),
          'next': end < scans.length ? '$end' : null,
        }),
      ),
      200,
    );
  });

  int count(String lastSegment) =>
      requests.where((r) => r.url.pathSegments.last == lastSegment).length;

  ApiScanHistoryRepository repository({String? token = 'test-token'}) {
    final url = Uri.parse('http://localhost:8080');
    return ApiScanHistoryRepository(
      baseUrl: url,
      tokenProvider: () async => token,
      identifyApi: IdentifyApi(
        baseUrl: url,
        tokenProvider: () async => token,
        client: client,
      ),
      client: client,
    );
  }
}

Map<String, Object?> identified({int? scanId}) => {
  'success': true,
  'data': {
    'id': 'identification-1',
    'scanId': scanId,
    'result': {
      'label': 'Eevee',
      'confidence': 0.9,
      'cardId': 'sv03.5-133',
      'known': true,
    },
  },
};

Matcher throwsHistory([String? message]) => throwsA(
  isA<ScanHistoryException>().having(
    (e) => e.message,
    'message',
    message ?? isNotEmpty,
  ),
);

Future<void> settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openHistory(
  WidgetTester tester,
  FakeServer server, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      historyRepository: server.repository(),
      cardDetailsLoader: (_) async => null,
      healthChecker: serverDown,
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('History'));
  await settle(tester);
}

NavigatorState navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator));

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  group('AC8 ApiScanHistoryRepository', () {
    test('reads the first page with the token', () async {
      server.scans = [scanJson(7)];
      final page = await server.repository().fetchHistory();

      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/history');
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(request.url.queryParameters, {'limit': '20'});
      final entry = page.entries.single;
      expect(entry.id, '7');
      expect(entry.result.displayName, 'Pikachu');
      expect(entry.result.category, '151 · 025');
      expect(entry.result.confidencePercent, 97);
      expect(entry.result.known, isTrue);
      expect(entry.scannedAt, DateTime.utc(2026, 12, 1, 10, 30).toLocal());
      expect(page.next, isNull);
    });

    test('an unrecognised scan is "Not recognised"', () async {
      server.scans = [scanJson(7, cardName: null)];
      final entry = (await server.repository().fetchHistory()).entries.single;
      expect(entry.result.displayName, 'Not recognised');
      expect(entry.result.known, isFalse);
    });

    test('card names keep their accents', () async {
      server.scans = [scanJson(7, cardName: 'Flabébé')];
      final entry = (await server.repository().fetchHistory()).entries.single;
      expect(entry.result.displayName, 'Flabébé');
    });

    test('deletes with the token; already deleted is fine', () async {
      server.scans = [scanJson(7)];
      final repo = server.repository();
      final entry = (await repo.fetchHistory()).entries.single;

      await repo.deleteEntry(entry);
      expect(server.requests.last.method, 'DELETE');
      expect(server.requests.last.url.path, '/api/history/7');
      expect(server.scans, isEmpty);
      await repo.deleteEntry(entry); // 404
    });

    test('saves by uploading the photo with the token', () async {
      const result = ScanResult(
        objectName: 'Eevee',
        confidence: 0.9,
        category: 'Pokémon Card',
        description: '',
      );
      final repo = server.repository();
      final entry = await repo.saveScan(result, thumbnail: fakePhoto);

      expect(server.requests.single.url.path, '/api/identify');
      expect(entry.id, '99');
      await expectLater(repo.saveScan(result), throwsHistory());

      server.answer = () async =>
          http.Response(jsonEncode(identified(scanId: null)), 200);
      await expectLater(
        repo.saveScan(result, thumbnail: fakePhoto),
        throwsHistory('The scan could not be saved.'),
      );
    });

    test('asks nothing of the server when signed out', () async {
      for (final token in [null, '']) {
        final repo = server.repository(token: token);
        await expectLater(repo.fetchHistory(), throwsHistory());
        expect(
          await repo.fetchThumbnail(
            ScanHistoryEntry(
              id: '7',
              result: ScanResult.placeholder,
              scannedAt: DateTime(2026),
            ),
          ),
          isNull,
        );
      }
      expect(server.requests, isEmpty);
    });

    testWidgets('is what the app uses, and is not mock data', (tester) async {
      server.scans = [scanJson(7, cardName: 'Real Card')];
      await http.runWithClient(() async {
        await tester.pumpWidget(
          ObjectScannerApp(
            baseUrl: 'http://localhost:8080',
            healthChecker: serverDown,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.text('History'));
        await settle(tester);
      }, () => server.client);

      expect(find.text('Real Card'), findsOneWidget);
      expect(find.text('Charmander'), findsNothing);
    });
  });

  group('AC9 the existing states with the real repository', () {
    testWidgets('loading, then the list', (tester) async {
      final gate = Completer<http.Response>();
      server.answer = () => gate.future;
      await openHistory(tester, server);
      expect(
        find.descendant(
          of: find.byType(HistoryScreen),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      server.answer = null;
      gate.complete(
        http.Response(
          jsonEncode({
            'scans': [scanJson(7)],
            'next': null,
          }),
          200,
        ),
      );
      await settle(tester);
      expect(find.text('Pikachu'), findsOneWidget);
      expect(find.text('151 · 025 · 97% confidence'), findsOneWidget);
    });

    testWidgets('empty', (tester) async {
      await openHistory(tester, server);
      expect(find.text('No scans yet'), findsOneWidget);
    });

    testWidgets('error with Retry', (tester) async {
      server
        ..scans = [scanJson(7)]
        ..answer = () async => http.Response('{"error":"x"}', 503);
      await openHistory(tester, server);
      expect(find.text("Couldn't load your scans"), findsOneWidget);

      server.answer = null;
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.text('Pikachu'), findsOneWidget);
    });

    testWidgets('pull to refresh', (tester) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);
      server.scans = [scanJson(8, cardName: 'Eevee'), ...server.scans];
      await tester.fling(find.text('Pikachu'), const Offset(0, 400), 1000);
      await settle(tester, 12);
      expect(find.text('Eevee'), findsOneWidget);
    });

    testWidgets('delete asks first, then deletes on the server', (
      tester,
    ) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);

      await tester.tap(find.byTooltip('Delete scan'));
      await settle(tester, 3);
      await tester.tap(find.text('Cancel'));
      await settle(tester, 3);
      expect(server.scans, hasLength(1));

      await tester.tap(find.byTooltip('Delete scan'));
      await settle(tester, 3);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);
      expect(server.scans, isEmpty);
      expect(find.text('Pikachu'), findsNothing);
      expect(find.text('No scans yet'), findsOneWidget);
    });

    testWidgets('an unrecognised scan shows no confidence', (tester) async {
      server.scans = [scanJson(7, cardName: null)];
      await openHistory(tester, server);
      expect(find.text('Not recognised'), findsOneWidget);
      expect(find.textContaining('confidence'), findsNothing);

      await tester.tap(find.byTooltip('Delete scan'));
      await settle(tester, 3);
      expect(
        find.text('This scan will be removed from your history.'),
        findsOneWidget,
      );
    });

    for (final (name, size) in [
      ('small', const Size(320, 568)),
      ('large', const Size(430, 932)),
      ('small landscape', const Size(568, 320)),
    ]) {
      testWidgets('AC16 fits a $name phone', (tester) async {
        server.scans = [
          for (var id = 30; id > 0; id--)
            scanJson(id, cardName: 'A card with quite a long name $id'),
        ];
        await openHistory(tester, server, size: size);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('A card with'), findsWidgets);
      });
    }
  });

  group('AC10 thumbnails', () {
    test('come from the image route with the token, once', () async {
      server.scans = [scanJson(7)];
      final repo = server.repository();
      final entry = (await repo.fetchHistory()).entries.single;
      expect(await repo.fetchThumbnail(entry), fakePhoto);
      expect(await repo.fetchThumbnail(entry), fakePhoto);

      expect(server.count('image'), 1);
      final request = server.requests.last;
      expect(request.url.path, '/api/history/7/image');
      expect(request.url.hasQuery, isFalse);
      expect(request.headers['Authorization'], 'Bearer test-token');
    });

    test('a failed one is null and can be tried again', () async {
      server.scans = [scanJson(7)];
      final repo = server.repository();
      final entry = (await repo.fetchHistory()).entries.single;
      server.answer = () async => http.Response('', 404);
      expect(await repo.fetchThumbnail(entry), isNull);
      server.answer = () async => throw http.ClientException('offline');
      expect(await repo.fetchThumbnail(entry), isNull);
      server.answer = null;
      expect(await repo.fetchThumbnail(entry), fakePhoto);
    });

    testWidgets('are shown in the list and on the opened scan', (tester) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);
      final photo = find.byWidgetPredicate(
        (w) => w is Image && w.image is! AssetImage,
      );
      expect(
        find.descendant(of: find.byType(HistoryScreen), matching: photo),
        findsOneWidget,
      );
      await tester.tap(find.text('Pikachu'));
      await settle(tester);
      final result = tester.widget<ResultScreen>(find.byType(ResultScreen));
      expect(result.imageBytes, fakePhoto);
    });
  });

  group('AC11 the next page', () {
    setUp(() {
      server.scans = [
        for (var id = 45; id > 0; id--) scanJson(id, cardName: 'Card $id'),
      ];
    });

    Finder list() => find.descendant(
      of: find.byType(HistoryScreen),
      matching: find.byType(Scrollable),
    );
    Future<void> scrollToEnd(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.fling(list().first, const Offset(0, -2000), 5000);
        await settle(tester, 12);
      }
    }

    testWidgets('loads at the end of the list, until there are no more', (
      tester,
    ) async {
      await openHistory(tester, server);
      // Home's Recent Scans also asks for the first page.
      expect(server.count('history'), 2, reason: 'only the first page');

      await scrollToEnd(tester);
      await scrollToEnd(tester);

      expect(find.text('Card 1'), findsOneWidget);
      final pages = server.requests
          .where((r) => r.url.pathSegments.last == 'history')
          .map((r) => r.url.queryParameters['before']);
      expect(pages, [null, null, '20', '40']);
    });

    testWidgets('loads without scrolling when the first page fits', (
      tester,
    ) async {
      await openHistory(tester, server, size: const Size(390, 8000));
      expect(find.text('Card 1'), findsOneWidget);
      expect(server.count('history'), 4, reason: "Home's first page too");
    });

    testWidgets('a failure keeps the list and offers Retry', (tester) async {
      await openHistory(tester, server);
      server.answer = () async => throw http.ClientException('offline');
      await scrollToEnd(tester);
      expect(find.text('Card 26'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text("Couldn't load your scans"), findsNothing);

      server.answer = null;
      await tester.tap(find.text('Retry'));
      await settle(tester);
      await scrollToEnd(tester);
      expect(find.text('Card 1'), findsOneWidget);
    });
  });

  group('AC12 a new scan is at the top', () {
    void scanned() =>
        server.scans = [scanJson(8, cardName: 'New Card'), ...server.scans];

    void expectNewOnTop(WidgetTester tester) => expect(
      tester.getTopLeft(find.text('New Card')).dy,
      lessThan(tester.getTopLeft(find.text('Pikachu')).dy),
    );

    testWidgets('after scanning from Home', (tester) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);
      await tester.tap(find.text('Home'));
      await settle(tester);
      scanned();
      await tester.tap(find.text('History'));
      await settle(tester);
      expectNewOnTop(tester);
    });

    testWidgets('after scanning from the History tab', (tester) async {
      await openHistory(tester, server);
      await tester.tap(find.text('Start Scanning'));
      await settle(tester);
      server.scans = [scanJson(7)];
      scanned();
      navigator(tester).pop(
        IdentifiedCard(
          bytes: fakePhoto,
          result: ScanResult.placeholder,
          saved: true,
        ),
      );
      await settle(tester);
      navigator(tester).pop(false); // closes the result
      await settle(tester);
      expectNewOnTop(tester);
    });

    test('the app knows which scans the server saved', () {
      expect(IdentifyResult.fromJson(identified(scanId: 5)).scanId, 5);
      expect(IdentifyResult.fromJson(identified()).scanId, isNull);
      final bad = identified();
      (bad['data']! as Map)['scanId'] = 'x';
      expect(() => IdentifyResult.fromJson(bad), throwsFormatException);
    });

    testWidgets('a saved scan is not offered for saving again', (tester) async {
      await openHistory(tester, server);
      navigator(tester).pushNamed(
        AppRoutes.result,
        arguments: ResultScreenArgs(
          imageBytes: fakePhoto,
          canSave: true,
          saved: true,
        ),
      );
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Saved'),
        200,
        scrollable: find.descendant(
          of: find.byType(ResultScreen),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Save to History'), findsNothing);
      expect(server.count('identify'), 0);
    });
  });

  group('AC13 signing out', () {
    test('forgets the images, even one still loading', () async {
      server.scans = [scanJson(7)];
      final repo = server.repository();
      final entry = (await repo.fetchHistory()).entries.single;
      await repo.fetchThumbnail(entry);
      repo.clear();
      await repo.fetchThumbnail(entry);
      expect(server.count('image'), 2);

      repo.clear();
      final gate = Completer<http.Response>();
      server.answer = () => gate.future;
      final late = repo.fetchThumbnail(entry);
      await pumpEventQueue();
      repo.clear();
      gate.complete(http.Response.bytes(fakePhoto, 200));
      await late;
      server.answer = null;
      await repo.fetchThumbnail(entry);
      expect(server.count('image'), 4, reason: 'the late one was not kept');
    });

    testWidgets('clears the list from the screen', (tester) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);
      expect(find.text('Pikachu'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await settle(tester, 3);
      await tester.scrollUntilVisible(
        find.text('Sign out'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Sign out'));
      await tester.pump();
      await tester.tap(find.text('Sign out'));
      await settle(tester, 3);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await settle(tester, 10);
      final asked = server.requests.length;
      await tester.tap(find.text('Continue as guest'));
      await settle(tester, 10);
      await tester.tap(find.text('History'));
      await settle(tester);

      expect(find.text('Save your scans'), findsOneWidget);
      expect(find.text('Pikachu'), findsNothing);
      expect(server.requests, hasLength(asked));
    });
  });

  group('AC14 problems show the error state', () {
    for (final (name, answer, message) in <(
      String,
      Future<http.Response> Function(),
      String,
    )>[
      (
        'offline',
        () async => throw http.ClientException('http://10.0.2.2 refused'),
        'Could not reach the server. Check your connection.',
      ),
      (
        'an expired session',
        () async => http.Response('{"error":"Invalid or missing token"}', 401),
        'Your session has expired. Please log in again.',
      ),
      (
        'a server error',
        () async => http.Response('<html>/var/app crash</html>', 500),
        'Your scan history could not be loaded.',
      ),
      (
        'an answer that is not JSON',
        () async => http.Response('<html>', 200),
        'Your scan history could not be loaded.',
      ),
      (
        'an answer with the wrong shape',
        () async => http.Response('{"scans":[{"id":"x"}],"next":null}', 200),
        'Your scan history could not be loaded.',
      ),
    ]) {
      testWidgets(name, (tester) async {
        server.answer = answer;
        await openHistory(tester, server);
        expect(find.text("Couldn't load your scans"), findsOneWidget);
        expect(find.text(message), findsOneWidget);
        expect(find.text('No scans yet'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a timeout', (tester) async {
      server.answer = () => Completer<http.Response>().future;
      await openHistory(tester, server);
      await tester.pump(const Duration(seconds: 16));
      await settle(tester);
      expect(find.text("Couldn't load your scans"), findsOneWidget);
      expect(
        find.text('The server took too long to respond.'),
        findsOneWidget,
      );
    });

    testWidgets('a failed delete keeps the scan', (tester) async {
      server.scans = [scanJson(7)];
      await openHistory(tester, server);
      server.answer = () async => throw http.ClientException('offline');
      await tester.tap(find.byTooltip('Delete scan'));
      await settle(tester, 3);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await settle(tester);
      expect(find.text('Pikachu'), findsOneWidget);
      expect(
        find.text('Could not reach the server. Check your connection.'),
        findsOneWidget,
      );
    });
  });
}
