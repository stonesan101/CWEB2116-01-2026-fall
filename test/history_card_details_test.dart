// Story #118: opening a scan from History shows the same card details as
// right after a scan. Test names start with the acceptance criterion.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_scan_history_test.dart' show FakeServer, scanJson;
import 'fakes/fake_health.dart';

CardPrice _usd(double amount) =>
    CardPrice(variant: '', amount: amount, currency: 'USD');

/// Fake TCGdex data; no image so no network request is made.
final _pikachu = CardDetails(
  id: 'sv03.5-025',
  name: 'Pikachu',
  setName: '151',
  number: '025/165',
  rarity: 'Common',
  prices: [CardPrice(variant: 'Normal', amount: 0.25, currency: 'USD')],
  priceSource: 'TCGplayer market price',
  variants: [
    CardVariant(label: 'Normal', price: _usd(0.25)),
    CardVariant(label: 'Reverse Holo', price: _usd(0.75)),
  ],
);

/// A saved scan as the server sends it, with the card id (criterion 1).
Map<String, Object?> _scan(int id, {Object? cardId = 'sv03.5-025'}) =>
    {...scanJson(id), 'cardId': cardId};

const _versionTitle = 'Which version is your card?';

Future<void> _settle(WidgetTester tester, [int steps = 8]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens History with the real repository and taps its only scan.
Future<List<String>> _openScan(
  WidgetTester tester,
  FakeServer server, {
  required CardDetailsLoader loader,
  String tap = 'Pikachu',
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final lookedUp = <String>[];
  await tester.pumpWidget(
    ObjectScannerApp(
      baseUrl: 'http://localhost:8080',
      historyRepository: server.repository(),
      cardDetailsLoader: (id) {
        lookedUp.add(id);
        return loader(id);
      },
      healthChecker: serverDown,
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('History'));
  await _settle(tester);
  await tester.tap(find.text(tap));
  await _settle(tester);
  return lookedUp;
}

Finder _inResult(String text) => find.descendant(
  of: find.byType(ResultScreen),
  matching: find.text(text),
);

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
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
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  group('AC2 the repository reads the card id', () {
    test('a recognised scan keeps its card id', () async {
      server.scans = [_scan(7)];
      final entry = (await server.repository().fetchHistory()).entries.single;
      expect(entry.result.cardId, 'sv03.5-025');
      expect(entry.result.known, isTrue);
    });

    test('an unrecognised scan has none', () async {
      server.scans = [
        {...scanJson(7, cardName: null), 'cardId': null},
      ];
      final entry = (await server.repository().fetchHistory()).entries.single;
      expect(entry.result.cardId, isNull);
      expect(entry.result.known, isFalse);
    });

    test('an older server without cardId still loads, with no id', () async {
      server.scans = [scanJson(7)];
      final entry = (await server.repository().fetchHistory()).entries.single;
      expect(entry.result.cardId, isNull);
      expect(entry.result.displayName, 'Pikachu');
    });

    for (final (label, value) in [
      ('empty', ''),
      ('blank', '   '),
      ('a number', 25),
      ('a list', ['sv03.5-025']),
    ]) {
      test('a cardId that is $label is ignored, never fails the page',
          () async {
        server.scans = [_scan(7, cardId: value), _scan(6)];
        final entries = (await server.repository().fetchHistory()).entries;
        expect(entries, hasLength(2));
        expect(entries.first.result.cardId, isNull);
        expect(entries.last.result.cardId, 'sv03.5-025');
      });
    }
  });

  testWidgets('AC3 tapping a scan shows its card details, version and price',
      (tester) async {
    server.scans = [_scan(7)];
    final lookedUp =
        await _openScan(tester, server, loader: (_) async => _pikachu);

    expect(lookedUp, ['sv03.5-025']);
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(_inResult('151 · 025/165'), findsOneWidget);
    await _scrollTo(tester, _inResult('Card details'));
    for (final text in ['Rarity', 'Common', 'Version', 'Normal', r'$0.25']) {
      await _scrollTo(tester, _inResult(text));
      expect(_inResult(text), findsOneWidget, reason: text);
    }
    expect(_inResult('Change'), findsOneWidget);
  });

  testWidgets('AC4 the version pop-up does not open by itself, Change opens it',
      (tester) async {
    server.scans = [_scan(7)];
    await _openScan(tester, server, loader: (_) async => _pikachu);

    expect(find.text(_versionTitle), findsNothing);
    await _scrollTo(tester, _inResult('Change'));
    await tester.tap(_inResult('Change'));
    await _settle(tester);
    expect(find.text(_versionTitle), findsOneWidget);

    await tester.tap(find.text('Reverse Holo').last);
    await _settle(tester);
    expect(find.text(_versionTitle), findsNothing);
    await _scrollTo(tester, _inResult(r'$0.75'));
    expect(_inResult('Reverse Holo'), findsOneWidget);
  });

  group('AC5 no details still shows the scan', () {
    testWidgets('a failed lookup offers Try again', (tester) async {
      server.scans = [_scan(7)];
      await _openScan(tester, server,
          loader: (_) async => throw TimeoutException('offline'));

      expect(_inResult('Pikachu'), findsOneWidget);
      await _scrollTo(
          tester, _inResult("Card details couldn't be loaded right now."));
      expect(_inResult('Try again'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a scan with no card id is shown as before, no lookup',
        (tester) async {
      server.scans = [scanJson(7)];
      final lookedUp =
          await _openScan(tester, server, loader: (_) async => _pikachu);

      expect(lookedUp, isEmpty);
      expect(_inResult('Pikachu'), findsOneWidget);
      expect(_inResult('Card details'), findsNothing);
    });
  });

  testWidgets('AC6 an unrecognised scan still offers Retake', (tester) async {
    server.scans = [
      {...scanJson(7, cardName: null), 'cardId': null},
    ];
    final lookedUp = await _openScan(tester, server,
        loader: (_) async => _pikachu, tap: 'Not recognised');

    expect(lookedUp, isEmpty);
    expect(find.text("We couldn't recognise this card"), findsOneWidget);
    expect(_inResult('Retake'), findsOneWidget);
  });
}
