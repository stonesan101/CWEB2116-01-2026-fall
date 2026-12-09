// Story #94: after a scan, ask which version of the card the user has and
// show that version's price.
import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_application_1/theme/app_theme.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'card_result_screen_test.dart' as result;
import 'fakes/fake_health.dart';

const _title = 'Which version is your card?';

CardPrice _usd(double amount) =>
    CardPrice(variant: '', amount: amount, currency: 'USD');

/// Fake card data; no image so no network request is made.
CardDetails _card(List<CardVariant> variants) => CardDetails(
      id: 'sv08.5-001',
      name: 'Exeggcute',
      setName: 'Prismatic Evolutions',
      number: '001/131',
      rarity: 'Common',
      prices: [
        CardPrice(variant: 'Normal', amount: 0.12, currency: 'USD'),
        CardPrice(variant: 'Reverse holo', amount: 0.18, currency: 'USD'),
      ],
      priceSource: 'TCGplayer market price',
      variants: variants,
    );

final _prismatic = _card([
  CardVariant(label: 'Normal', price: _usd(0.12)),
  CardVariant(label: 'Reverse Holo', price: _usd(0.18)),
  CardVariant(label: 'Poké Ball pattern', price: _usd(0.3)),
  const CardVariant(label: 'Master Ball pattern'),
]);

const _match = ScanResult(
  objectName: 'Exeggcute',
  confidence: 0.97,
  category: 'Pokémon Card',
  description: '',
  cardId: 'sv08.5-001',
);

/// Opens the Result screen the way the scanner does (a new scan) or the way
/// History does (`newScan: false`).
Future<void> _open(
  WidgetTester tester, {
  required CardDetailsLoader loader,
  bool newScan = true,
  Size size = const Size(390, 844),
  double bottomPadding = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(bottom: bottomPadding);
  tester.view.viewPadding = FakeViewPadding(bottom: bottomPadding);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(ObjectScannerApp(
    baseUrl: 'http://localhost:8080',
    cardDetailsLoader: loader,
    healthChecker: serverDown,
  ));
  await tester.pump(const Duration(seconds: 1));

  tester.state<NavigatorState>(find.byType(Navigator)).pushNamed(
        AppRoutes.result,
        arguments: ResultScreenArgs(
          imageBytes: result.fakePhoto,
          result: _match,
          canSave: newScan,
        ),
      );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder get _sheet => find.byType(BottomSheet);

Finder _inSheet(String text) =>
    find.descendant(of: _sheet, matching: find.text(text));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
  });

  group('AC3 the pop-up opens only when there is a choice', () {
    testWidgets('S1 a new scan of a card with 2+ versions opens the pop-up '
        'listing each version and its price', (tester) async {
      await _open(tester, loader: (_) async => _prismatic);

      expect(_sheet, findsOneWidget);
      expect(find.text(_title), findsOneWidget);
      for (final label in [
        'Normal',
        'Reverse Holo',
        'Poké Ball pattern',
        'Master Ball pattern',
      ]) {
        expect(_inSheet(label), findsOneWidget, reason: label);
      }
      expect(_inSheet(r'$0.12'), findsOneWidget);
      expect(_inSheet(r'$0.30'), findsOneWidget);
      expect(_inSheet('No price'), findsOneWidget);
    });

    testWidgets('S2 one version: no pop-up', (tester) async {
      await _open(tester,
          loader: (_) async =>
              _card([CardVariant(label: 'Holo / Foil', price: _usd(2))]));
      expect(_sheet, findsNothing);
      expect(find.text('Exeggcute'), findsWidgets);
    });

    testWidgets('S3 no versions: no pop-up, and the #86 price row is unchanged',
        (tester) async {
      await _open(tester, loader: (_) async => _card(const []));
      expect(_sheet, findsNothing);
      final text = await result.shownText(tester);
      expect(text, contains(r'$0.12 · Normal'));
      expect(text, isNot(contains('Version')));
    });

    testWidgets('S4 a scan opened from History never opens the pop-up',
        (tester) async {
      await _open(tester, loader: (_) async => _prismatic, newScan: false);
      expect(_sheet, findsNothing);
    });

    testWidgets('S5 the pop-up opens only once, not again after a rebuild',
        (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, _inSheet('Normal'));
      expect(_sheet, findsNothing);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
      await _settle(tester);
      expect(_sheet, findsNothing);
    });
  });

  group('AC4 choosing a version updates the Result screen', () {
    testWidgets('C1 the chosen version and only its price are shown',
        (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, _inSheet('Poké Ball pattern'));

      expect(_sheet, findsNothing);
      final text = await result.shownText(tester);
      expect(text, contains('Version'));
      expect(text, contains('Poké Ball pattern'));
      expect(text, contains(r'$0.30'));
      expect(text, isNot(contains(r'$0.12')));
      expect(text, isNot(contains(r'$0.18')));
    });

    testWidgets('C2 a version without a price says so', (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, _inSheet('Master Ball pattern'));

      final text = await result.shownText(tester);
      expect(text, contains('Master Ball pattern'));
      expect(text, contains('No price for this version'));
      expect(text, isNot(contains(r'$')));
    });
  });

  group('AC5 skip, and change the choice later', () {
    testWidgets('K1 Skip uses the first version (Normal)', (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, find.widgetWithText(TextButton, 'Skip'));

      expect(_sheet, findsNothing);
      final text = await result.shownText(tester);
      expect(text, contains('Version'));
      expect(text, contains(r'$0.12'));
      expect(text, isNot(contains(r'$0.18')));
    });

    testWidgets('K2 the close button, a tap outside and Back also skip',
        (tester) async {
      Future<void> expectSkipped() async {
        expect(_sheet, findsNothing);
        expect(find.byType(ResultScreen), findsOneWidget);
      }

      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, find.byTooltip('Skip'));
      await expectSkipped();

      await _open(tester, loader: (_) async => _prismatic);
      await tester.tapAt(const Offset(195, 20));
      await _settle(tester);
      await expectSkipped();

      await _open(tester, loader: (_) async => _prismatic);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      await expectSkipped();
    });

    testWidgets('K3 Change opens the pop-up again with the choice marked, and '
        'a new choice replaces it', (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, _inSheet('Reverse Holo'));

      await _tap(tester, find.widgetWithText(TextButton, 'Change'));
      expect(_sheet, findsOneWidget);
      final marked = find.descendant(
          of: _sheet, matching: find.byIcon(Icons.check_circle));
      expect(marked, findsOneWidget);
      expect(
        find.ancestor(of: marked, matching: find.byType(ListTile)),
        findsOneWidget,
      );
      final tile = tester.widget<ListTile>(
          find.ancestor(of: marked, matching: find.byType(ListTile)));
      expect(tile.selected, isTrue);
      expect((tile.title! as Text).data, 'Reverse Holo');

      await _tap(tester, _inSheet('Poké Ball pattern'));
      final text = await result.shownText(tester);
      expect(text, contains('Poké Ball pattern'));
      expect(text, contains(r'$0.30'));
      expect(text, isNot(contains(r'$0.18')));
    });

    testWidgets('K4 skipping Change keeps the earlier choice', (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      await _tap(tester, _inSheet('Reverse Holo'));
      await _tap(tester, find.widgetWithText(TextButton, 'Change'));
      await _tap(tester, find.widgetWithText(TextButton, 'Skip'));

      final text = await result.shownText(tester);
      expect(text, contains('Reverse Holo'));
      expect(text, contains(r'$0.18'));
    });

    testWidgets('K5 Change is there for scans opened from History too',
        (tester) async {
      await _open(tester, loader: (_) async => _prismatic, newScan: false);
      await _tap(tester, find.widgetWithText(TextButton, 'Change'));
      expect(find.text(_title), findsOneWidget);
    });
  });

  group('AC10 a "Normal" that is really the holo', () {
    testWidgets('H8 Xerneas: the pop-up offers Holo first, no Normal, and '
        'Skip keeps the holo', (tester) async {
      const holoOnly = {
        'tcgplayer': {
          'unit': 'USD',
          'holofoil': {'marketPrice': 0.15},
          'reverse-holofoil': {'marketPrice': 0.22},
        },
      };
      final xerneas = CardDetails.fromJson({
        'id': 'me01-064',
        'localId': '064',
        'name': 'Xerneas',
        'set': {'name': 'Mega Evolution'},
        'variants_detailed': [
          {'type': 'holo', 'pricing': holoOnly},
          {'type': 'reverse', 'pricing': holoOnly},
          {
            'type': 'normal',
            'pricing': {
              'cardmarket': {'trend': 1.64},
            },
          },
        ],
        'pricing': holoOnly,
      })!;
      await _open(tester, loader: (_) async => xerneas);

      expect(_inSheet('Normal'), findsNothing);
      expect(_inSheet('Holo / Foil'), findsOneWidget);
      expect(_inSheet('Reverse Holo'), findsOneWidget);
      await _tap(tester, find.widgetWithText(TextButton, 'Skip'));
      final text = await result.shownText(tester);
      expect(text, contains('Holo / Foil'));
      expect(text, contains(r'$0.15'));
    });
  });

  group('AC6 TCGdex unreachable', () {
    testWidgets('N1 a failed lookup opens no pop-up and still shows the scan',
        (tester) async {
      await _open(tester, loader: (_) async => null);
      expect(_sheet, findsNothing);
      expect(find.text('Exeggcute'), findsWidgets);
      expect(await result.shownText(tester),
          contains("Card details couldn't be loaded right now."));
    });

    testWidgets('N2 a loader that throws opens no pop-up', (tester) async {
      await _open(tester, loader: (_) async => throw Exception('offline'));
      expect(_sheet, findsNothing);
      expect(find.text('Exeggcute'), findsWidgets);
    });
  });

  group('AC7 the pop-up fits the screen', () {
    testWidgets('L1 Skip stays above the Android navigation bar',
        (tester) async {
      await _open(tester,
          loader: (_) async => _prismatic, bottomPadding: 48);
      final skip = tester.getRect(find.widgetWithText(TextButton, 'Skip'));
      expect(skip.bottom, lessThanOrEqualTo(844 - 48));
    });

    testWidgets('L2 many versions scroll on a small screen and a large one, '
        'without overflow', (tester) async {
      final many = _card([
        for (var i = 0; i < 12; i++)
          CardVariant(
            label: 'Reverse Holo · Very long special foil name number $i',
            price: _usd(1234567.89),
          ),
      ]);
      for (final size in const [Size(320, 568), Size(800, 1280)]) {
        await _open(tester,
            loader: (_) async => many, size: size, bottomPadding: 24);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(_sheet, findsOneWidget);
        expect(tester.getRect(_sheet).top, greaterThan(0), reason: '$size');
        final skip = tester.getRect(find.widgetWithText(TextButton, 'Skip'));
        expect(skip.bottom, lessThanOrEqualTo(size.height - 24),
            reason: '$size');

        final last = _inSheet(
            'Reverse Holo · Very long special foil name number 11');
        await tester.scrollUntilVisible(last, 200,
            scrollable: find.descendant(
                of: _sheet, matching: find.byType(Scrollable)));
        expect(last, findsOneWidget);
        await _tap(tester, last);
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });
  });

  group('AC8 shared theme', () {
    testWidgets('T1 the pop-up uses the theme surface and sheet shape',
        (tester) async {
      await _open(tester, loader: (_) async => _prismatic);
      final sheet = tester.widget<BottomSheet>(_sheet);
      expect(sheet.backgroundColor, AppColors.surface);
      expect(sheet.shape, AppShapes.sheet);
      final title = tester.widget<Text>(find.text(_title));
      expect(title.style, AppTextStyles.panelTitle);
    });
  });
}
