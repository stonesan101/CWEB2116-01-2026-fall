// Story #86: show the card's price in the Result screen's card details.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'card_result_screen_test.dart' as result;

/// A trimmed TCGdex card response (fake data shape) with the given pricing.
Map<String, dynamic> _card(Object? pricing) => {
      'id': 'me01-001',
      'localId': '001',
      'name': 'Bulbasaur',
      'rarity': 'Common',
      'set': {
        'cardCount': {'official': 132},
        'id': 'me01',
        'name': 'Mega Evolution',
      },
      'pricing': ?pricing,
    };

/// TCGdex lists variants in no fixed order; reverse holo comes first here.
const _tcgplayer = {
  'unit': 'USD',
  'updated': '2026-12-07T15:42:22.571Z',
  'reverse-holofoil': {'lowPrice': 0.03, 'midPrice': 0.32, 'marketPrice': 0.32},
  'normal': {'lowPrice': 0.02, 'midPrice': 0.25, 'marketPrice': 0.28},
};

const _cardmarket = {
  'unit': 'EUR',
  'avg': 0.17,
  'low': 0.02,
  'trend': 0.18,
};

CardDetails _parse(Object? pricing) => CardDetails.fromJson(_card(pricing))!;

List<String> _shown(CardDetails card) =>
    [for (final p in card.prices) '${p.formatted} · ${p.variant}'];

void main() {
  group('AC1 TCGplayer market price per variant', () {
    test('P1 fetch reads each variant, normal first, with the source', () async {
      final api = CardDetailsApi(
        client: MockClient((_) async => http.Response(
            jsonEncode(_card({'tcgplayer': _tcgplayer, 'cardmarket': _cardmarket})),
            200)),
      );
      final card = await api.fetch('me01-001');

      expect(card, isNotNull);
      expect(_shown(card!), [r'$0.28 · Normal', r'$0.32 · Reverse holo']);
      expect(card.prices.first.amount, 0.28);
      expect(card.prices.first.currency, 'USD');
      expect(card.priceSource, 'TCGplayer market price');
    });

    test('P1b variants get readable labels in a fixed order', () {
      final card = _parse({
        'tcgplayer': {
          'unit': 'USD',
          'special-foil': {'marketPrice': 9},
          '1st-edition-holofoil': {'marketPrice': 961.06},
          'holofoil': {'marketPrice': 7.75},
          '1st-edition-normal': {'marketPrice': 40},
          'reverse-holofoil': {'marketPrice': 1},
          'normal': {'marketPrice': 0.5},
        },
      });
      expect(card.prices.map((p) => p.variant), [
        'Normal',
        'Holofoil',
        'Reverse holo',
        '1st Edition',
        '1st Edition holofoil',
        'Special foil',
      ]);
    });
  });

  group('AC2 fallbacks', () {
    test('P2 midPrice is used when a variant has no marketPrice', () {
      final card = _parse({
        'tcgplayer': {
          'unit': 'USD',
          'holofoil': {'lowPrice': 5.27, 'midPrice': 8.63, 'marketPrice': null},
        },
      });
      expect(_shown(card), [r'$8.63 · Holofoil']);
      expect(card.priceSource, 'TCGplayer market price');
    });

    test('P2b no TCGplayer price falls back to the Cardmarket trend in EUR', () {
      for (final pricing in [
        {'cardmarket': _cardmarket},
        {
          'tcgplayer': {'unit': 'USD', 'normal': {'lowPrice': 0.1}},
          'cardmarket': _cardmarket,
        },
        {'tcgplayer': null, 'cardmarket': _cardmarket},
      ]) {
        final card = _parse(pricing);
        expect(_shown(card), ['€0.18 · Trend'], reason: '$pricing');
        expect(card.prices.single.currency, 'EUR');
        expect(card.priceSource, 'Cardmarket trend price');
      }
    });
  });

  group('AC3 bad pricing never fails the lookup', () {
    for (final entry in <String, Object?>{
      'missing': null,
      'empty': <String, dynamic>{},
      'not a map': 'soon',
      'tcgplayer not a map': {'tcgplayer': 'x', 'cardmarket': []},
      'prices as text': {
        'tcgplayer': {'normal': {'marketPrice': '0.28', 'midPrice': 'n/a'}},
        'cardmarket': {'trend': '0.18'},
      },
      'variant not a map': {'tcgplayer': {'unit': 'USD', 'normal': 3}},
      'negative or zero': {
        'tcgplayer': {'normal': {'marketPrice': -1, 'midPrice': 0}},
        'cardmarket': {'trend': -2},
      },
    }.entries) {
      test('P3 ${entry.key}', () {
        final card = CardDetails.fromJson(_card(entry.value));
        expect(card, isNotNull);
        expect(card!.name, 'Bulbasaur');
        expect(card.number, '001/132');
        expect(card.prices, isEmpty);
        expect(card.priceSource, isNull);
      });
    }

    test('P3b a good variant still shows when another is broken', () {
      final card = _parse({
        'tcgplayer': {
          'unit': 'USD',
          'normal': {'marketPrice': 'oops'},
          'holofoil': {'marketPrice': 2.05},
        },
      });
      expect(_shown(card), [r'$2.05 · Holofoil']);
    });
  });

  group('AC4 prices read as currency', () {
    test('P4 formats with a symbol, two decimals and thousands separators', () {
      String fmt(double amount, String currency) =>
          CardPrice(variant: 'Normal', amount: amount, currency: currency).formatted;
      expect(fmt(7.75, 'USD'), r'$7.75');
      expect(fmt(0.3, 'USD'), r'$0.30');
      expect(fmt(1234.5, 'USD'), r'$1,234.50');
      expect(fmt(10000, 'USD'), r'$10,000.00');
      expect(fmt(1234567.891, 'USD'), r'$1,234,567.89');
      expect(fmt(0.18, 'EUR'), '€0.18');
      expect(fmt(2, 'GBP'), 'GBP 2.00');
    });
  });

  group('Result screen', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    });

    final priced = _parse({'tcgplayer': _tcgplayer});
    final unpriced = _parse(null);

    testWidgets('W1 (AC4) card details show each price and the source',
        (tester) async {
      await result.openResult(tester,
          result: result.knownMatch, loader: (_) async => priced);
      final text = await result.shownText(tester);

      expect(text, contains('Price'));
      expect(text, contains(r'$0.28 · Normal'));
      expect(text, contains(r'$0.32 · Reverse holo'));
      expect(text, contains('TCGplayer market price'));
      expect(text, isNot(contains('No price available')));
    });

    testWidgets('W2 (AC5) a card with no price says so', (tester) async {
      await result.openResult(tester,
          result: result.knownMatch, loader: (_) async => unpriced);
      final text = await result.shownText(tester);

      expect(text, contains('Price'));
      expect(text, contains('No price available'));
      expect(text, isNot(contains('TCGplayer')));
      expect(text, isNot(contains(r'$')));
    });

    testWidgets('W3 (AC6) many prices fit small and large screens',
        (tester) async {
      final many = _parse({
        'tcgplayer': {
          'unit': 'USD',
          'normal': {'marketPrice': 1234567.89},
          'holofoil': {'marketPrice': 10000},
          'reverse-holofoil': {'marketPrice': 0.32},
          '1st-edition-holofoil': {'marketPrice': 961.06},
          'special-illustration-rare-foil': {'marketPrice': 295.6},
        },
      });
      for (final size in const [Size(320, 568), Size(1280, 800), Size(800, 1280)]) {
        await result.openResult(tester,
            result: result.knownMatch, loader: (_) async => many, size: size);
        await result.shownText(tester);
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });
  });
}
