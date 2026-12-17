// Story #28 - Scan History UI.
// Test IDs (T#, N#, S#) match the Story #28 Testing Document.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/auth/http_auth_service.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/screens/scan/scan_screen.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fakes/fake_health.dart';

/// A valid 1x1 PNG standing in for a thumbnail (fake data).
final Uint8List fakeThumb = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

ScanHistoryEntry entry(
  String id,
  String name,
  double confidence,
  DateTime when, {
  Uint8List? thumb,
}) => ScanHistoryEntry(
  id: id,
  result: ScanResult(
    objectName: name,
    confidence: confidence,
    category: 'Pokémon Card',
    description: 'A test card.',
  ),
  scannedAt: when,
  thumbnail: thumb,
);

/// Deliberately out of date order.
final sample = [
  entry('id-char', 'Charmander', 0.88, DateTime(2026, 10, 10, 9, 15)),
  entry(
    'id-pika',
    'Pikachu',
    0.93,
    DateTime(2026, 10, 12, 15, 42),
    thumb: fakeThumb,
  ),
  entry('id-squi', 'Squirtle', 0.47, DateTime(2026, 10, 2, 18, 5)),
  entry('id-bulb', 'Bulbasaur', 0.72, DateTime(2026, 10, 7, 12, 30)),
];

/// Controllable repository: each fetch returns the next response (a list or
/// an error to throw); the last one repeats.
class FakeHistoryRepository implements ScanHistoryRepository {
  FakeHistoryRepository(this.responses);

  final List<Object> responses;
  Completer<void>? gate;
  Object? deleteError;
  int fetchCount = 0;
  final deleted = <String>[];
  bool cleared = false;

  @override
  Future<ScanHistoryPage> fetchHistory({String? before}) async {
    final response = responses[fetchCount.clamp(0, responses.length - 1)];
    fetchCount++;
    if (gate != null) await gate!.future;
    if (response is List<ScanHistoryEntry>) {
      return ScanHistoryPage(
        List.of(response)..sort((a, b) => b.scannedAt.compareTo(a.scannedAt)),
      );
    }
    throw response;
  }

  @override
  Future<Uint8List?> fetchThumbnail(ScanHistoryEntry e) async => e.thumbnail;

  final saved = <ScanResult>[];

  @override
  Future<ScanHistoryEntry> saveScan(
    ScanResult result, {
    Uint8List? thumbnail,
  }) async {
    saved.add(result);
    return ScanHistoryEntry(
      id: 'saved-${saved.length}',
      result: result,
      scannedAt: DateTime(2026, 11, 28),
      thumbnail: thumbnail,
    );
  }

  @override
  Future<void> deleteEntry(ScanHistoryEntry e) async {
    if (deleteError != null) throw deleteError!;
    deleted.add(e.id);
  }

  @override
  void clear() => cleared = true;
}

Future<void> settle(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Starts the app (phone size by default) and opens the History tab.
Future<void> openHistory(
  WidgetTester tester, {
  required ScanHistoryRepository repository,
  Size size = const Size(1080, 2340),
  double ratio = 3,
  bool waitForLoad = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      historyRepository: repository,
      healthChecker: serverDown,
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('History'));
  await tester.pump();
  if (waitForLoad) await settle(tester);
}

void main() {
  setUp(() {
    // Signed in by default; S1 clears this.
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  test('formats dates like "Oct 12, 2026 · 3:42 PM"', () {
    expect(
      formatScanDate(DateTime(2026, 10, 12, 15, 42)),
      'Oct 12, 2026 · 3:42 PM',
    );
    expect(
      formatScanDate(DateTime(2026, 1, 5, 0, 7)),
      'Jan 5, 2026 · 12:07 AM',
    );
  });

  testWidgets('T1 (AC1) History is reachable from the bottom navigation bar', (
    tester,
  ) async {
    await openHistory(tester, repository: FakeHistoryRepository([sample]));

    expect(find.byType(HistoryScreen), findsOneWidget);
    expect(find.text('Scan History'), findsOneWidget);
  });

  testWidgets('T2 (AC2) past scans are listed newest first', (tester) async {
    await openHistory(tester, repository: FakeHistoryRepository([sample]));

    final y = [
      'Pikachu',
      'Charmander',
      'Bulbasaur',
      'Squirtle',
    ].map((n) => tester.getTopLeft(find.text(n)).dy).toList();
    expect(y, orderedEquals([...y]..sort()));
  });

  testWidgets(
    'T3 (AC3) entries show thumbnail, name, category, confidence, date',
    (tester) async {
      await openHistory(tester, repository: FakeHistoryRepository([sample]));

      expect(find.text('Pikachu'), findsOneWidget);
      expect(find.text('Pokémon Card · 93% confidence'), findsOneWidget);
      expect(find.text('Oct 12, 2026 · 3:42 PM'), findsOneWidget);
      // Every tile has a thumbnail (photo or the Poké Ball fallback).
      final tiles = find.byTooltip('Delete scan');
      final thumbs = find.descendant(
        of: find.byType(HistoryScreen),
        matching: find.byType(Image),
      );
      expect(thumbs.evaluate().length, tiles.evaluate().length);
    },
  );

  testWidgets(
    'T4 (AC4) tapping an entry opens the Result screen with its data',
    (tester) async {
      await openHistory(tester, repository: FakeHistoryRepository([sample]));

      await tester.tap(find.text('Charmander'));
      await settle(tester);

      expect(find.byType(ResultScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ResultScreen),
          matching: find.text('Charmander'),
        ),
        findsOneWidget,
      );
      expect(find.text('88%'), findsOneWidget);
    },
  );

  testWidgets('T5 (AC5) empty state offers Start Scanning', (tester) async {
    await openHistory(
      tester,
      repository: FakeHistoryRepository([<ScanHistoryEntry>[]]),
    );

    expect(find.text('No scans yet'), findsOneWidget);
    await tester.tap(find.text('Start Scanning'));
    await settle(tester);
    expect(find.byType(ScanScreen), findsOneWidget);
  });

  testWidgets('T6 (AC6) loading state is shown while history loads', (
    tester,
  ) async {
    final repo = FakeHistoryRepository([sample])..gate = Completer<void>();
    await openHistory(tester, repository: repo, waitForLoad: false);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(HistoryScreen),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(find.text('Pikachu'), findsNothing);

    repo.gate!.complete();
    await settle(tester);
    expect(find.text('Pikachu'), findsOneWidget);
  });

  testWidgets('T7 (AC7) error state with Retry that reloads', (tester) async {
    // The first fetch is Home's Recent Scans.
    final repo = FakeHistoryRepository([
      sample,
      const ScanHistoryException('Your scan history could not be loaded.'),
      sample,
    ]);
    await openHistory(tester, repository: repo);

    expect(find.text("Couldn't load your scans"), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await settle(tester);

    expect(repo.fetchCount, 3);
    expect(find.text('Pikachu'), findsOneWidget);
  });

  testWidgets('T8 (AC8) pull-to-refresh reloads the list', (tester) async {
    final newer = entry(
      'id-eevee',
      'Eevee',
      0.81,
      DateTime(2026, 10, 14, 8, 0),
    );
    // The first fetch is Home's Recent Scans.
    final repo = FakeHistoryRepository([
      sample,
      sample,
      [newer, ...sample],
    ]);
    await openHistory(tester, repository: repo);
    expect(find.text('Eevee'), findsNothing);

    await tester.fling(find.text('Pikachu'), const Offset(0, 400), 1000);
    await settle(tester, 10);

    expect(repo.fetchCount, 3);
    expect(find.text('Eevee'), findsOneWidget);
  });

  testWidgets('T9 (AC9) delete asks for confirmation first', (tester) async {
    final repo = FakeHistoryRepository([sample]);
    await openHistory(tester, repository: repo);
    final pikachuDelete = find.descendant(
      of: find.ancestor(of: find.text('Pikachu'), matching: find.byType(Card)),
      matching: find.byTooltip('Delete scan'),
    );

    // Cancel keeps the entry.
    await tester.tap(pikachuDelete);
    await settle(tester, 3);
    expect(find.text('Delete this scan?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester, 3);
    expect(find.text('Pikachu'), findsOneWidget);
    expect(repo.deleted, isEmpty);

    // Delete removes it.
    await tester.tap(pikachuDelete);
    await settle(tester, 3);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester, 3);
    expect(repo.deleted, ['id-pika']);
    expect(find.text('Pikachu'), findsNothing);
    expect(find.text('Scan deleted'), findsOneWidget);
  });

  testWidgets('T10 (AC10) mock data works before API integration', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = MockScanHistoryRepository(
      authService: HttpAuthService(baseUrl: 'http://localhost:8080'),
    );
    await openHistory(tester, repository: repo);
    await settle(tester, 8);

    expect(find.text('Pikachu'), findsOneWidget);
    expect(find.text('Oct 12, 2026 · 3:42 PM'), findsOneWidget);
  });

  for (final (label, size, ratio) in [
    ('small phone 320x568', const Size(640, 1136), 2.0),
    ('large phone 430x932', const Size(1290, 2796), 3.0),
  ]) {
    testWidgets('T11 (AC11) layout works on a $label', (tester) async {
      await openHistory(
        tester,
        repository: FakeHistoryRepository([sample]),
        size: size,
        ratio: ratio,
      );

      expect(find.text('Pikachu'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('T12 large text (200%) does not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openHistory(tester, repository: FakeHistoryRepository([sample]));

    expect(find.text('Pikachu'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('N1 an unexpected error shows a safe message, not internals', (
    tester,
  ) async {
    await openHistory(
      tester,
      repository: FakeHistoryRepository([
        Exception(
          'GET http://10.0.2.2:8080/api/history failed: /data/user/0/cache',
        ),
      ]),
    );

    expect(find.text('Your scan history could not be loaded.'), findsOneWidget);
    expect(find.textContaining('http'), findsNothing);
    expect(find.textContaining('/data/'), findsNothing);
  });

  testWidgets('N2 a failed delete keeps the entry and explains why', (
    tester,
  ) async {
    final repo = FakeHistoryRepository([sample])
      ..deleteError = const ScanHistoryException(
        'The scan could not be deleted.',
      );
    await openHistory(tester, repository: repo);

    await tester.tap(find.byTooltip('Delete scan').first);
    await settle(tester, 3);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester, 3);

    expect(find.text('The scan could not be deleted.'), findsOneWidget);
    expect(find.text('Pikachu'), findsOneWidget);
  });

  // Story #48: guests can open History, but never see anyone's scans.
  testWidgets('S1 guests see a guest view, not history', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final repo = FakeHistoryRepository([sample]);
    await openHistory(tester, repository: repo);

    expect(find.text('Save your scans'), findsOneWidget);
    expect(find.text('Start Scanning'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Sign in required'), findsNothing);
    expect(find.text('Pikachu'), findsNothing);
    expect(repo.fetchCount, 0, reason: 'history is not even requested');

    await tester.tap(find.text('Log in'));
    await settle(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('S2 history is cleared on log-out', (tester) async {
    final repo = FakeHistoryRepository([sample]);
    await openHistory(tester, repository: repo);
    expect(find.text('Pikachu'), findsOneWidget);

    // Sign out from Settings.
    await tester.tap(find.text('Settings'));
    await settle(tester, 3);
    final list = find.descendant(
      of: find.byType(Scaffold).last,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Sign out'),
      200,
      scrollable: list.first,
    );
    await tester.ensureVisible(find.text('Sign out'));
    await tester.pump();
    await tester.tap(find.text('Sign out'));
    await settle(tester, 3);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await settle(tester, 10);

    expect(repo.cleared, isTrue, reason: 'cached history is cleared');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HistoryScreen), findsNothing);
    expect(find.text('Pikachu'), findsNothing);
  });

  testWidgets('S3 no internal IDs, file paths or API details are shown', (
    tester,
  ) async {
    await openHistory(tester, repository: FakeHistoryRepository([sample]));

    final shown = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(HistoryScreen),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data ?? '')
        .join(' ')
        .toLowerCase();
    for (final secret in ['id-', 'http', '/api', 'file:', '/data/', 'token']) {
      expect(shown, isNot(contains(secret)), reason: 'leaked "$secret"');
    }
    expect(
      RegExp(r'\b(api|server|endpoint)\b').firstMatch(shown)?.group(0),
      isNull,
    );
  });

  testWidgets('S4 thumbnails never come from a network URL', (tester) async {
    await openHistory(tester, repository: FakeHistoryRepository([sample]));

    final images = tester.widgetList<Image>(
      find.descendant(
        of: find.byType(HistoryScreen),
        matching: find.byType(Image),
      ),
    );
    expect(images, isNotEmpty);
    for (final image in images) {
      expect(image.image, isNot(isA<NetworkImage>()));
    }
    // The photo thumbnail is the bytes the repository fetched.
    expect(
      images.any(
        (i) => switch (i.image) {
          ResizeImage(:final imageProvider) => imageProvider is MemoryImage,
          _ => false,
        },
      ),
      isTrue,
    );
  });
}
