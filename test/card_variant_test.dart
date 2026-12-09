// Story #94: read every printed version of a card (Normal, Holo, Reverse Holo,
// Poké Ball pattern, Master Ball pattern, ...) and its own price from TCGdex.
import 'dart:convert';

import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A trimmed TCGdex card response (fake data shape) with the given fields.
Map<String, dynamic> _card({
  Object? variants,
  Object? detailed,
  Object? pricing,
}) =>
    {
      'id': 'sv08.5-001',
      'localId': '001',
      'name': 'Exeggcute',
      'rarity': 'Common',
      'set': {
        'cardCount': {'official': 131},
        'id': 'sv08.5',
        'name': 'Prismatic Evolutions',
      },
      'variants': ?variants,
      'variants_detailed': ?detailed,
      'pricing': ?pricing,
    };

CardDetails _parse({Object? variants, Object? detailed, Object? pricing}) =>
    CardDetails.fromJson(
        _card(variants: variants, detailed: detailed, pricing: pricing))!;

List<String> _labels(CardDetails card) =>
    [for (final v in card.variants) v.label];

List<String> _prices(CardDetails card) => [
      for (final v in card.variants)
        '${v.label}: ${v.price?.formatted ?? 'none'}',
    ];

/// The shared normal / reverse holo product, as TCGdex sends it.
const _sharedPricing = {
  'cardmarket': {
    'unit': 'EUR',
    'avg': 0.02,
    'trend': 0.03,
    'avg-holo': 0.08,
    'trend-holo': 0.05,
  },
  'tcgplayer': {
    'unit': 'USD',
    'normal': {'lowPrice': 0.01, 'midPrice': 0.15, 'marketPrice': 0.12},
    'reverse-holofoil': {'lowPrice': 0.05, 'midPrice': 0.25, 'marketPrice': 0.18},
  },
};

/// Prismatic Evolutions style: normal, reverse holo, and the two ball
/// patterns, each pattern with its own TCGplayer product.
final _prismatic = [
  {'type': 'normal', 'size': 'standard', 'pricing': _sharedPricing},
  {'type': 'reverse', 'size': 'standard', 'pricing': _sharedPricing},
  {
    'type': 'reverse',
    'size': 'standard',
    'foil': 'pokeball',
    'pricing': {
      'tcgplayer': {
        'unit': 'USD',
        'holofoil': {'midPrice': 0.4, 'marketPrice': 0.3},
      },
    },
  },
  {
    'type': 'reverse',
    'size': 'standard',
    'foil': 'masterball',
    'pricing': {
      'tcgplayer': {
        'unit': 'USD',
        'holofoil': {'midPrice': 1.5, 'marketPrice': 1.04},
      },
    },
  },
];

void main() {
  group('AC1 versions with friendly names', () {
    test('V1 Poké Ball and Master Ball patterns are listed after the plain '
        'versions', () {
      final card = _parse(detailed: _prismatic);
      expect(_labels(card), [
        'Normal',
        'Reverse Holo',
        'Poké Ball pattern',
        'Master Ball pattern',
      ]);
    });

    test('V2 Normal comes first even when TCGdex lists it last; stamps and '
        'other foils get readable names', () {
      final card = _parse(detailed: [
        {'type': 'holo', 'size': 'standard'},
        {'type': 'reverse', 'size': 'standard'},
        {'type': 'reverse', 'size': 'standard', 'foil': 'cosmos'},
        {'type': 'normal', 'size': 'standard', 'stamp': ['set-logo']},
        {'type': 'normal', 'size': 'standard'},
      ]);
      expect(_labels(card), [
        'Normal',
        'Holo / Foil',
        'Reverse Holo',
        'Reverse Holo · Cosmos foil',
        'Normal · Set logo stamp',
      ]);
    });

    test('V3 1st Edition, subtypes and sizes are named', () {
      final card = _parse(detailed: [
        {'type': 'holo', 'subtype': 'unlimited', 'size': 'standard'},
        {
          'type': 'holo',
          'subtype': 'shadowless',
          'size': 'standard',
          'stamp': ['1st-edition'],
        },
        {'type': 'normal', 'size': 'jumbo'},
      ]);
      expect(_labels(card), [
        'Holo / Foil · Unlimited',
        'Holo / Foil · Shadowless · 1st Edition',
        'Normal · Jumbo',
      ]);
    });

    test('V4 falls back to the variants flags when variants_detailed is '
        'missing, listing only the ones TCGdex reports', () {
      final card = _parse(variants: {
        'firstEdition': true,
        'holo': false,
        'normal': true,
        'reverse': true,
        'wPromo': false,
      });
      expect(_labels(card), ['Normal', 'Reverse Holo', '1st Edition']);
    });

    test('V5 an empty variants_detailed also falls back to the flags', () {
      final card = _parse(
        variants: {'normal': false, 'holo': true, 'reverse': true},
        detailed: <Object>[],
      );
      expect(_labels(card), ['Holo / Foil', 'Reverse Holo']);
    });

    test('V6 no variant fields at all: no versions, the card still loads', () {
      final card = _parse();
      expect(card.variants, isEmpty);
      expect(card.name, 'Exeggcute');
    });

    test('V7 unknown keys get readable names; malformed entries are skipped',
        () {
      final card = _parse(detailed: [
        'not a map',
        42,
        {'size': 'standard'}, // no type
        {'type': 7},
        {'type': ''},
        {'type': 'normal', 'size': 'standard'},
        {'type': 'sparkle-rare', 'size': 'standard'},
        {'type': 'reverse', 'foil': 'galaxy_holo', 'stamp': 'not-a-list'},
        {'type': 'normal', 'stamp': ['pokemon-center', 3]},
      ]);
      expect(_labels(card), [
        'Normal',
        'Sparkle rare',
        'Reverse Holo · Galaxy holo foil',
        'Normal · Pokemon center stamp',
      ]);
    });

    test('V8 unknown flags that are true get readable names; non-bool flags '
        'are ignored', () {
      final card = _parse(variants: {
        'normal': true,
        'shinyFoil': true,
        'holo': 'yes',
        'reverse': null,
      });
      expect(_labels(card), ['Normal', 'Shiny foil']);
    });

    test('V9 variant fields of the wrong type never fail the lookup', () {
      for (final bad in <Object>['normal', 3, true, <Object>['normal']]) {
        final card = CardDetails.fromJson(_card(variants: bad, detailed: bad));
        expect(card, isNotNull, reason: '$bad');
        expect(card!.variants, isEmpty, reason: '$bad');
      }
    });

    test('V10 the same version listed twice is shown once', () {
      final card = _parse(detailed: [
        {'type': 'normal', 'size': 'standard'},
        {'type': 'normal', 'size': 'standard'},
        {'type': 'reverse', 'size': 'standard'},
      ]);
      expect(_labels(card), ['Normal', 'Reverse Holo']);
    });
  });

  group('AC2 each version has its own price', () {
    test('P1 each version reads its own TCGplayer product', () {
      final card = _parse(detailed: _prismatic);
      expect(_prices(card), [
        r'Normal: $0.12',
        r'Reverse Holo: $0.18',
        r'Poké Ball pattern: $0.30',
        r'Master Ball pattern: $1.04',
      ]);
      expect(card.variants.first.price!.currency, 'USD');
    });

    test('P2 a version without its own pricing uses the card pricing; holo '
        'and 1st Edition read their own keys; midPrice when no market', () {
      final card = _parse(
        detailed: [
          {'type': 'holo', 'size': 'standard'},
          {'type': 'holo', 'stamp': ['1st-edition']},
          {'type': 'reverse'},
        ],
        pricing: {
          'tcgplayer': {
            'unit': 'USD',
            'holofoil': {'marketPrice': 7.75},
            '1st-edition-holofoil': {'marketPrice': 961.06},
            'reverse-holofoil': {'midPrice': 2},
          },
        },
      );
      expect(_prices(card), [
        r'Holo / Foil: $7.75',
        r'Reverse Holo: $2.00',
        r'Holo / Foil · 1st Edition: $961.06',
      ]);
    });

    test('P3 the variants flags fallback reads prices from the card pricing',
        () {
      final card = _parse(
        variants: {'normal': true, 'reverse': true, 'firstEdition': true},
        pricing: {
          'tcgplayer': {
            'unit': 'USD',
            'normal': {'marketPrice': 0.5},
            '1st-edition-normal': {'marketPrice': 40},
          },
        },
      );
      expect(_prices(card), [
        r'Normal: $0.50',
        'Reverse Holo: none',
        r'1st Edition: $40.00',
      ]);
    });

    test('P4 without a TCGplayer price, Cardmarket trend (EUR) is used: '
        'trend for normal and holo, trend-holo for reverse holo', () {
      final card = _parse(
        detailed: [
          {'type': 'normal'},
          {'type': 'reverse'},
        ],
        pricing: {
          'cardmarket': {'unit': 'EUR', 'trend': 0.18, 'trend-holo': 0.41},
        },
      );
      expect(_prices(card), ['Normal: €0.18', 'Reverse Holo: €0.41']);
      expect(card.variants.first.price!.currency, 'EUR');
    });

    test('P5 a special version never borrows another version\'s price', () {
      final card = _parse(
        detailed: [
          {'type': 'normal'},
          {'type': 'reverse', 'foil': 'masterball', 'pricing': <String, Object>{}},
        ],
        pricing: _sharedPricing,
      );
      expect(_prices(card), [r'Normal: $0.12', 'Master Ball pattern: none']);
    });

    test('P6 missing, empty or malformed pricing gives versions with no '
        'price, and the card still loads', () {
      for (final bad in <Object?>[
        null,
        <String, Object>{},
        'free',
        {'tcgplayer': 'x', 'cardmarket': 3},
        {
          'tcgplayer': {
            'normal': {'marketPrice': -1, 'midPrice': 'cheap'},
            'reverse-holofoil': 'x',
          },
          'cardmarket': {'trend': double.nan, 'trend-holo': 0},
        },
      ]) {
        final card = CardDetails.fromJson(_card(
          detailed: [
            {'type': 'normal', 'pricing': bad},
            {'type': 'reverse', 'pricing': bad},
          ],
          pricing: bad,
        ));
        expect(card, isNotNull, reason: '$bad');
        expect(_prices(card!), ['Normal: none', 'Reverse Holo: none'],
            reason: '$bad');
      }
    });
  });

  group('AC10 a "Normal" that is really the holo', () {
    /// Xerneas (me01-064): TCGplayer sells only a holofoil and a reverse
    /// holo, yet TCGdex also lists a normal and a set-logo stamped normal.
    const holoOnly = {
      'tcgplayer': {
        'unit': 'USD',
        'holofoil': {'marketPrice': 0.15},
        'reverse-holofoil': {'marketPrice': 0.22},
      },
      'cardmarket': {'unit': 'EUR', 'trend': 1.64, 'trend-holo': 0.18},
    };

    test('H1 a plain Normal next to a plain Holo is dropped; a stamped '
        'normal becomes a stamped holo', () {
      final card = _parse(
        detailed: [
          {'type': 'holo', 'size': 'standard', 'pricing': holoOnly},
          {'type': 'reverse', 'size': 'standard', 'pricing': holoOnly},
          {
            'type': 'normal',
            'size': 'standard',
            'pricing': {
              'tcgplayer': <String, Object>{},
              'cardmarket': {'trend': 1.64},
            },
          },
          {
            'type': 'normal',
            'size': 'standard',
            'stamp': ['set-logo'],
            'pricing': {
              'cardmarket': {'trend': 24.14},
            },
          },
        ],
        pricing: holoOnly,
      );
      expect(_prices(card), [
        r'Holo / Foil: $0.15',
        r'Reverse Holo: $0.22',
        'Holo / Foil · Set logo stamp: €24.14',
      ]);
    });

    test('H2 TCGdex lists Normal before Holo: the holo with its TCGplayer '
        'price still wins', () {
      final card = _parse(
        detailed: [
          {'type': 'normal'},
          {'type': 'holo'},
        ],
        pricing: holoOnly,
      );
      expect(_prices(card), [r'Holo / Foil: $0.15']);
    });

    test('H3 a Normal on its own is shown as the holo (Venusaur EX xy1-1)',
        () {
      final card = _parse(
        detailed: [
          {'type': 'normal', 'size': 'standard'},
        ],
        pricing: {
          'tcgplayer': {
            'unit': 'USD',
            'holofoil': {'marketPrice': 12.5},
          },
        },
      );
      expect(_prices(card), [r'Holo / Foil: $12.50']);
    });

    test('H4 the variants flags fallback does the same', () {
      final card = _parse(
        variants: {'normal': true, 'holo': true, 'reverse': true},
        pricing: holoOnly,
      );
      expect(_prices(card), [r'Holo / Foil: $0.15', r'Reverse Holo: $0.22']);
    });

    test('H5 a real Normal is kept when TCGplayer sells one', () {
      for (final tcgplayer in [
        {
          'normal': {'marketPrice': 0.5},
          'holofoil': {'marketPrice': 3},
        },
        {
          'normal': {'marketPrice': 0.5},
          'reverse-holofoil': {'marketPrice': 1},
        },
      ]) {
        final card = _parse(
          detailed: [
            {'type': 'normal'},
            {'type': 'holo'},
          ],
          pricing: {'tcgplayer': tcgplayer},
        );
        expect(_labels(card), ['Normal', 'Holo / Foil'], reason: '$tcgplayer');
      }
    });

    test('H6 without TCGplayer prices nothing is changed', () {
      for (final pricing in <Object?>[
        null,
        {
          'cardmarket': {'trend': 1},
        },
        {'tcgplayer': 'x'},
      ]) {
        final card = _parse(
          detailed: [
            {'type': 'normal'},
            {'type': 'holo'},
          ],
          pricing: pricing,
        );
        expect(_labels(card), ['Normal', 'Holo / Foil'], reason: '$pricing');
      }
    });

    test('H7 older holos filed as unlimited-holofoil and '
        '1st-edition-holofoil get their prices (Neo Genesis)', () {
      const neo = {
        'tcgplayer': {
          'unit': 'USD',
          '1st-edition-holofoil': {'marketPrice': 900},
          'unlimited-holofoil': {'marketPrice': 150},
        },
      };
      final card = _parse(
        detailed: [
          {'type': 'holo', 'pricing': neo},
          {
            'type': 'holo',
            'stamp': ['1st-edition'],
            'pricing': neo,
          },
        ],
        pricing: neo,
      );
      expect(_prices(card), [
        r'Holo / Foil: $150.00',
        r'Holo / Foil · 1st Edition: $900.00',
      ]);
    });
  });

  group('fetch', () {
    test('F1 a real-shaped TCGdex response gives every version and price',
        () async {
      final api = CardDetailsApi(
        client: MockClient((_) async => http.Response.bytes(
            utf8.encode(jsonEncode(_card(
              variants: {'normal': true, 'reverse': true, 'holo': false},
              detailed: _prismatic,
              pricing: _sharedPricing,
            ))),
            200)),
      );
      final card = await api.fetch('sv08.5-001');
      expect(card, isNotNull);
      expect(_prices(card!), [
        r'Normal: $0.12',
        r'Reverse Holo: $0.18',
        r'Poké Ball pattern: $0.30',
        r'Master Ball pattern: $1.04',
      ]);
    });
  });
}
