// Story #53 (AC7, AC8, AC9): the Result screen shows the real card match.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_application_1/widgets/spinning_poke_ball.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fakes/fake_health.dart';

/// A valid 1x1 PNG standing in for the captured photo (fake data).
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const pikachu = CardDetails(
  id: 'sv03.5-025',
  name: 'Pikachu',
  setName: '151',
  number: '025/165',
  rarity: 'Common',
  imageUrl: 'https://assets.tcgdex.net/en/sv/sv03.5/025/high.png',
);

const knownMatch = ScanResult(
  objectName: 'Pikachu',
  confidence: 0.97,
  category: 'Pokémon Card',
  description: '',
  cardId: 'sv03.5-025',
  known: true,
);

const megaVenusaur = CardDetails(
  id: 'me01-003',
  name: 'Mega Venusaur ex',
  setName: 'Mega Evolution',
  number: '003/132',
  rarity: 'Double rare',
  imageUrl: 'https://assets.tcgdex.net/en/me/me01/003/high.png',
);

const megaMatch = ScanResult(
  objectName: 'Mega Venusaur ex',
  confidence: 0.95,
  category: 'Pokémon Card',
  description: '',
  cardId: 'me01-003',
  known: true,
);

const unknownMatch = ScanResult(
  objectName: 'unknown',
  confidence: 0.61,
  category: 'Pokémon Card',
  description: '',
  known: false,
);

class RouteOutcome {
  bool closed = false;
  Object? value;
}

Future<RouteOutcome> openResult(
  WidgetTester tester, {
  required ScanResult result,
  CardDetailsLoader? loader,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(ObjectScannerApp(
    baseUrl: 'http://localhost:8080',
    cardDetailsLoader: loader ?? (_) async => pikachu,
    healthChecker: serverDown,
  ));
  await tester.pump(const Duration(seconds: 1));

  final navigator = tester.state<NavigatorState>(find.byType(Navigator));
  final outcome = RouteOutcome();
  navigator
      .pushNamed(AppRoutes.result,
          arguments: ResultScreenArgs(imageBytes: fakePhoto, result: result))
      .then((value) {
    outcome
      ..closed = true
      ..value = value;
  });
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return outcome;
}

/// Every Text shown on the Result screen, at every scroll position.
Future<String> shownText(WidgetTester tester) async {
  final seen = <String>{};
  void collect() => seen.addAll(tester
      .widgetList<Text>(find.descendant(
          of: find.byType(ResultScreen), matching: find.byType(Text)))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? ''));
  collect();
  final scrollables = find.descendant(
      of: find.byType(ResultScreen), matching: find.byType(Scrollable));
  if (scrollables.evaluate().isNotEmpty) {
    for (var i = 0; i < 8; i++) {
      await tester.drag(scrollables.first, const Offset(0, -300));
      await tester.pump();
      collect();
    }
  }
  return seen.join(' | ');
}

Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  testWidgets('R1 (AC7) a known card shows name, set, number, image and confidence',
      (tester) async {
    String? asked;
    await openResult(tester, result: knownMatch, loader: (id) async {
      asked = id;
      return pikachu;
    });

    expect(asked, 'sv03.5-025');
    expect(find.text('Pikachu'), findsOneWidget);
    expect(find.text('151 · 025/165'), findsOneWidget);
    expect(find.text('97%'), findsOneWidget);
    expect(find.text('High confidence'), findsOneWidget);

    final art = find.byWidgetPredicate((w) =>
        w is Image &&
        w.image is NetworkImage &&
        (w.image as NetworkImage).url == pikachu.imageUrl &&
        w.semanticLabel == 'Pikachu card');
    expect(art, findsOneWidget);

    final text = await shownText(tester);
    expect(text, contains('Common'));
    for (final secret in ['http', 'card-matcher', 'sv03.5-025', 'tcgdex', 'unclassified']) {
      expect(text.toLowerCase(), isNot(contains(secret)), reason: 'leaked "$secret"');
    }
  });

  testWidgets('R2 (AC8) known false says not recognised and offers Retake',
      (tester) async {
    var looked = false;
    final route = await openResult(tester, result: unknownMatch, loader: (_) async {
      looked = true;
      return pikachu;
    });

    expect(looked, isFalse, reason: 'no lookup for an unknown card');
    expect(find.text("We couldn't recognise this card"), findsOneWidget);
    expect(find.text('Pikachu'), findsNothing);

    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'Retake'));
    expect(route.closed, isTrue);
    expect(route.value, isTrue, reason: 'Retake goes back to the scanner');
  });

  testWidgets('R3 (AC8) a failed card lookup still shows the match, with Try again',
      (tester) async {
    for (final loader in <CardDetailsLoader>[
      (_) async => null,
      (_) async => throw const SocketException('offline'),
    ]) {
      await openResult(tester, result: knownMatch, loader: loader);
      expect(find.text("We couldn't recognise this card"), findsNothing,
          reason: 'a good match is never shown as not recognised');
      expect(find.text('Pikachu'), findsOneWidget);
      expect(find.text('97%'), findsOneWidget);
      expect(find.text("Card details couldn't be loaded right now."), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Try again'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('R3b Try again reloads the card details', (tester) async {
    var calls = 0;
    await openResult(tester, result: knownMatch, loader: (_) async {
      calls++;
      return calls == 1 ? null : pikachu;
    });
    expect(find.text("Card details couldn't be loaded right now."), findsOneWidget);

    await tapAndSettle(tester, find.widgetWithText(OutlinedButton, 'Try again'));
    expect(calls, 2);
    expect(find.text('151 · 025/165'), findsOneWidget);
    expect(find.text("Card details couldn't be loaded right now."), findsNothing);
  });

  testWidgets('R4 (AC8) "unclassified" is never shown', (tester) async {
    await openResult(
      tester,
      result: const ScanResult(
        objectName: 'unclassified',
        confidence: 0,
        category: 'Pokémon Card',
        description: '',
        known: false,
      ),
    );
    final text = await shownText(tester);
    expect(text.toLowerCase(), isNot(contains('unclassified')));
    expect(text, contains("We couldn't recognise this card"));
  });

  testWidgets('R5 (AC9) loading the card shows the spinning Poké Ball',
      (tester) async {
    final pending = Completer<CardDetails?>();
    await openResult(tester, result: knownMatch, loader: (_) => pending.future);

    expect(find.byType(SpinningPokeBall), findsOneWidget);
    expect(find.text('Looking up your card…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    pending.complete(pikachu);
    await tester.pump();
    await tester.pump();
    expect(find.text('Pikachu'), findsOneWidget);
    expect(find.text('Looking up your card…'), findsNothing);
  });

  testWidgets('R6 (AC9) small and large screens do not overflow', (tester) async {
    for (final size in const [Size(320, 568), Size(1280, 800), Size(800, 1280)]) {
      for (final result in [knownMatch, unknownMatch]) {
        await openResult(tester, result: result, size: size);
        expect(tester.takeException(), isNull, reason: '$size ${result.known}');
      }
    }
  });

  test('R7 (AC9) result_screen.dart uses the shared theme only', () {
    final source = File('lib/screens/scan/result_screen.dart').readAsStringSync();
    expect(RegExp(r'Color\(0x').hasMatch(source), isFalse, reason: 'hex color');
    expect(RegExp(r'fontSize:').hasMatch(source), isFalse, reason: 'font size');
    expect(RegExp(r'\bColors\.(?!transparent)').hasMatch(source), isFalse,
        reason: 'Material color constant');
  });

  testWidgets('R8 (AC7) card art that fails or never arrives falls back to the photo',
      (tester) async {
    await openResult(tester, result: knownMatch);
    // Widget tests answer every network image with an error, and the
    // 15 s timeout covers a request that never answers.
    await tester.pump(const Duration(seconds: 16));
    final photo = find.byWidgetPredicate(
        (w) => w is Image && w.image is MemoryImage && w.semanticLabel == 'Captured photo');
    expect(photo, findsOneWidget);
    expect(find.text('Pikachu'), findsOneWidget, reason: 'the match is still shown');
    expect(tester.takeException(), isNull);
  });

  testWidgets('R9 scrolling past the end does not stretch the Result screen',
      (tester) async {
    for (final result in [knownMatch, unknownMatch]) {
      await openResult(tester, result: result);
      expect(
          find.descendant(
              of: find.byType(ResultScreen),
              matching: find.byType(StretchingOverscrollIndicator)),
          findsNothing,
          reason: 'known ${result.known}');
      await tester.drag(
          find.descendant(of: find.byType(ResultScreen), matching: find.byType(Scrollable)).first,
          const Offset(0, 400));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('R10 (#73) a Mega Evolution card shows its details on small and large screens',
      (tester) async {
    for (final size in const [Size(320, 568), Size(568, 320), Size(1280, 800), Size(800, 1280)]) {
      String? asked;
      await openResult(tester, result: megaMatch, size: size, loader: (id) async {
        asked = id;
        return megaVenusaur;
      });
      expect(asked, 'me01-003');
      final text = await shownText(tester);
      expect(text, contains('Mega Venusaur ex'), reason: '$size');
      expect(text, contains('Mega Evolution · 003/132'), reason: '$size');
      expect(text, contains('Double rare'), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('R11 (#73) a Mega Evolution match stays on screen when TCGdex is down',
      (tester) async {
    await openResult(tester, result: megaMatch, loader: (_) async => null);
    expect(find.text('Mega Venusaur ex'), findsOneWidget);
    expect(find.text("We couldn't recognise this card"), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Try again'), findsOneWidget);
  });
}
