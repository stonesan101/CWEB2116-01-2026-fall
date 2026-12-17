// Story: Show the last 5 scans in Recent Scans on the Home screen.
// Test names start with the acceptance criterion they cover (AC#).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/models/scan_history_entry.dart';
import 'package:flutter_application_1/screens/history/history_screen.dart';
import 'package:flutter_application_1/screens/home/home_screen.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/screens/scan/scan_screen.dart';
import 'package:flutter_application_1/services/scan_history_repository.dart';
import 'package:flutter_application_1/widgets/spinning_poke_ball.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_health.dart';
import 'history_screen_test.dart' show FakeHistoryRepository, entry, settle;

/// Seven scans, out of date order: Scan 1 (oldest) .. Scan 7 (newest).
final seven = [
  for (final day in [3, 7, 1, 5, 2, 6, 4])
    entry('id-$day', 'Scan $day', 0.9, DateTime(2026, 10, day, 12)),
];

final recent = find.byKey(const Key('recentScans'));

Finder inRecent(Finder f) => find.descendant(of: recent, matching: f);

/// Starts the app on Home (signed in unless the test clears storage).
Future<void> openHome(
  WidgetTester tester, {
  required ScanHistoryRepository repository,
  Size size = const Size(1080, 2340),
  bool waitForLoad = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      historyRepository: repository,
      healthChecker: serverDown,
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  if (waitForLoad) await settle(tester);
}

/// Scrolls Home so Recent Scans is on screen.
Future<void> showRecent(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Recent Scans'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await settle(tester, 2);
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  testWidgets('AC1 shows the 5 newest scans, newest first, with dates', (
    tester,
  ) async {
    await openHome(tester, repository: FakeHistoryRepository([seven]));
    await showRecent(tester);

    for (final day in [7, 6, 5, 4, 3]) {
      expect(inRecent(find.text('Scan $day')), findsOneWidget);
    }
    expect(find.text('Scan 2'), findsNothing);
    expect(find.text('Scan 1'), findsNothing);
    expect(
      inRecent(find.text(formatScanDate(DateTime(2026, 10, 7, 12)))),
      findsOneWidget,
    );

    final y = [
      7,
      6,
      5,
      4,
      3,
    ].map((d) => tester.getTopLeft(find.text('Scan $d')).dy).toList();
    expect(y, orderedEquals([...y]..sort()));
    expect(find.text('No scans yet'), findsNothing);
  });

  testWidgets('AC1 shows every scan when there are fewer than 5', (
    tester,
  ) async {
    await openHome(
      tester,
      repository: FakeHistoryRepository([seven.take(2).toList()]),
    );
    await showRecent(tester);

    expect(inRecent(find.text('Scan 3')), findsOneWidget);
    expect(inRecent(find.text('Scan 7')), findsOneWidget);
  });

  testWidgets('AC2 no scans shows the "No scans yet" card', (tester) async {
    await openHome(
      tester,
      repository: FakeHistoryRepository([<ScanHistoryEntry>[]]),
    );
    await showRecent(tester);

    expect(find.text('No scans yet'), findsOneWidget);
    expect(find.text('See all'), findsNothing);
  });

  testWidgets('AC2 guests see "No scans yet" and no history is requested', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final repo = FakeHistoryRepository([seven]);
    await openHome(tester, repository: repo);
    await showRecent(tester);

    expect(find.text('No scans yet'), findsOneWidget);
    expect(find.text('Scan 7'), findsNothing);
    expect(repo.fetchCount, 0);
  });

  testWidgets('AC3 tapping a recent scan opens it in the Result screen', (
    tester,
  ) async {
    await openHome(tester, repository: FakeHistoryRepository([seven]));
    await showRecent(tester);

    await tester.tap(inRecent(find.text('Scan 7')));
    await settle(tester);

    expect(find.byType(ResultScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ResultScreen),
        matching: find.text('Scan 7'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('AC4 See all opens the History tab', (tester) async {
    await openHome(tester, repository: FakeHistoryRepository([seven]));
    await showRecent(tester);

    await tester.tap(find.text('See all'));
    await settle(tester);

    expect(find.byType(HistoryScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
  });

  testWidgets('AC5 a Poké Ball spinner shows while scans load', (tester) async {
    final repo = FakeHistoryRepository([seven])..gate = Completer<void>();
    await openHome(tester, repository: repo, waitForLoad: false);
    await showRecent(tester);

    expect(inRecent(find.byType(SpinningPokeBall)), findsOneWidget);
    expect(find.text('Scan 7'), findsNothing);
    expect(find.text('No scans yet'), findsNothing);

    repo.gate!.complete();
    await settle(tester);
    expect(inRecent(find.text('Scan 7')), findsOneWidget);
  });

  testWidgets('AC5 a failed load shows a safe message and Retry reloads', (
    tester,
  ) async {
    final repo = FakeHistoryRepository([
      Exception('SocketException: http://10.0.0.5:8080/api/scans'),
      seven,
    ]);
    await openHome(tester, repository: repo);
    await showRecent(tester);

    expect(
      inRecent(find.text("Couldn't load your recent scans.")),
      findsOneWidget,
    );
    expect(find.textContaining('SocketException'), findsNothing);
    expect(find.textContaining('10.0.0.5'), findsNothing);

    await tester.tap(inRecent(find.text('Retry')));
    await settle(tester);
    expect(repo.fetchCount, 2);
    expect(inRecent(find.text('Scan 7')), findsOneWidget);
  });

  testWidgets('AC6 coming back from a scan refreshes Recent Scans', (
    tester,
  ) async {
    final newest = entry('id-new', 'Eevee', 0.81, DateTime(2026, 10, 9, 8));
    final repo = FakeHistoryRepository([
      seven,
      [newest, ...seven],
    ]);
    await openHome(tester, repository: repo);
    expect(find.text('Eevee'), findsNothing);

    await tester.tap(find.text('Start Scanning'));
    await settle(tester);
    expect(find.byType(ScanScreen), findsOneWidget);
    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
    await settle(tester);

    await showRecent(tester);
    expect(repo.fetchCount, 2);
    expect(inRecent(find.text('Eevee')), findsOneWidget);
  });

  for (final (name, size) in [
    ('small', const Size(720, 1280)),
    ('large', const Size(1440, 2560)),
    ('landscape', const Size(2340, 1080)),
  ]) {
    testWidgets('AC8 Recent Scans fits a $name screen without overflow', (
      tester,
    ) async {
      await openHome(
        tester,
        repository: FakeHistoryRepository([seven]),
        size: size,
      );
      await showRecent(tester);

      expect(tester.takeException(), isNull);
      expect(inRecent(find.text('Scan 7')), findsOneWidget);
    });
  }
}
