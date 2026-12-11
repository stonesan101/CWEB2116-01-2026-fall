import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Looks up a card by its TCGdex id, or returns null when it can't.
typedef CardDetailsLoader = Future<CardDetails?> Function(String cardId);

/// What the Result screen shows about a matched card (Story #53).
@immutable
class CardDetails {
  const CardDetails({
    required this.id,
    required this.name,
    required this.setName,
    required this.number,
    this.rarity,
    this.imageUrl,
    this.prices = const [],
    this.priceSource,
    this.variants = const [],
  });

  final String id;
  final String name;
  final String setName;

  /// The printed number, e.g. "025/165", or just "025" when the set size is
  /// unknown.
  final String number;
  final String? rarity;
  final String? imageUrl;

  /// One price per printed version of the card (Story #86), best first.
  /// Empty when TCGdex has no price for it.
  final List<CardPrice> prices;

  /// Where [prices] come from, e.g. "TCGplayer market price".
  final String? priceSource;

  /// Every printed version of the card TCGdex lists (Story #94), plain
  /// versions first with Normal leading. Empty when TCGdex lists none.
  final List<CardVariant> variants;

  /// Builds one from a TCGdex `/cards/<id>` response, or returns null when
  /// fields we need are missing.
  static CardDetails? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['name'];
    final localId = json['localId'];
    final set = json['set'];
    if (id is! String || name is! String || localId is! String || set is! Map<String, dynamic>) {
      return null;
    }
    final setName = set['name'];
    if (setName is! String) return null;
    final count = set['cardCount'];
    final official = count is Map<String, dynamic> ? count['official'] : null;
    final image = json['image'];
    final rarity = json['rarity'];
    final (prices, priceSource) = _readPricing(json['pricing']);
    return CardDetails(
      id: id,
      name: name,
      setName: setName,
      number: official is int ? '$localId/$official' : localId,
      rarity: rarity is String && rarity.isNotEmpty ? rarity : null,
      // TCGdex image URLs need a quality and format appended.
      imageUrl: image is String && image.isNotEmpty ? '$image/high.png' : null,
      prices: prices,
      priceSource: priceSource,
      variants: _readVariants(
          json['variants_detailed'], json['variants'], json['pricing']),
    );
  }

  /// Reads the card's printed versions (Story #94) from `variants_detailed`,
  /// or from the `variants` flags when that is missing or empty.
  static List<CardVariant> _readVariants(
      Object? detailed, Object? flags, Object? pricing) {
    final cardPricing = pricing is Map<String, dynamic> ? pricing : null;
    final normalIsHolo = _ReadVariant.sellsOnlyHolo(cardPricing);
    final read = <_ReadVariant>[];
    if (detailed is List) {
      for (final entry in detailed) {
        if (entry is Map<String, dynamic>) {
          final variant =
              _ReadVariant.fromDetailed(entry, cardPricing, normalIsHolo);
          if (variant != null) read.add(variant);
        }
      }
    }
    if (read.isEmpty && flags is Map<String, dynamic>) {
      final holo = flags['holo'] == true;
      for (final MapEntry(:key, :value) in flags.entries) {
        if (value == true) {
          read.add(_ReadVariant.fromFlag(key, holo, cardPricing, normalIsHolo));
        }
      }
    }

    // A "Normal" that is really the holo is a duplicate when TCGdex also
    // lists the holo itself.
    if (read.any((v) => v.type == 'holo' && !v.special && !v.fromNormal)) {
      read.removeWhere((v) => v.fromNormal && !v.special);
    }

    // Plain versions first (Normal, Holo, Reverse Holo), then the special
    // ones (ball patterns, stamps, ...) in the order TCGdex lists them.
    final order = {for (final (i, v) in read.indexed) v: i};
    read.sort((a, b) {
      if (a.special != b.special) return a.special ? 1 : -1;
      if (!a.special && a.rank != b.rank) return a.rank.compareTo(b.rank);
      return order[a]!.compareTo(order[b]!);
    });
    final seen = <String>{};
    return [
      for (final v in read)
        if (seen.add(v.variant.label)) v.variant,
    ];
  }

  /// TCGplayer variants in the order a collector expects; others follow
  /// alphabetically.
  static const _variantOrder = [
    'normal',
    'holofoil',
    'reverse-holofoil',
    '1st-edition-normal',
    '1st-edition-holofoil',
  ];

  static const _variantLabels = {
    'normal': 'Normal',
    'holofoil': 'Holofoil',
    'reverse-holofoil': 'Reverse holo',
    '1st-edition-normal': '1st Edition',
    '1st-edition-holofoil': '1st Edition holofoil',
  };

  /// Reads TCGdex `pricing`: TCGplayer (USD) per variant, else the
  /// Cardmarket trend (EUR). Anything malformed is skipped, never thrown.
  static (List<CardPrice>, String?) _readPricing(Object? pricing) {
    if (pricing is! Map<String, dynamic>) return (const [], null);

    final tcgplayer = pricing['tcgplayer'];
    if (tcgplayer is Map<String, dynamic>) {
      final variants = tcgplayer.keys
          .where((k) => tcgplayer[k] is Map<String, dynamic>)
          .toList()
        ..sort((a, b) {
          final ia = _variantOrder.indexOf(a);
          final ib = _variantOrder.indexOf(b);
          if (ia != -1 || ib != -1) {
            if (ia == -1) return 1;
            if (ib == -1) return -1;
            return ia.compareTo(ib);
          }
          return a.compareTo(b);
        });
      final prices = <CardPrice>[
        for (final key in variants)
          if (_variantAmount(tcgplayer[key] as Map<String, dynamic>)
              case final amount?)
            CardPrice(variant: _label(key), amount: amount, currency: 'USD'),
      ];
      if (prices.isNotEmpty) return (prices, 'TCGplayer market price');
    }

    final cardmarket = pricing['cardmarket'];
    if (cardmarket is Map<String, dynamic>) {
      final trend = _amount(cardmarket['trend']);
      if (trend != null) {
        return (
          [CardPrice(variant: 'Trend', amount: trend, currency: 'EUR')],
          'Cardmarket trend price',
        );
      }
    }
    return (const [], null);
  }

  /// A TCGplayer variant's market price, or its mid price when there is none.
  static double? _variantAmount(Map<String, dynamic> variant) =>
      _amount(variant['marketPrice']) ?? _amount(variant['midPrice']);

  /// A usable price, or null for anything that isn't a positive number.
  static double? _amount(Object? value) =>
      value is num && value.isFinite && value > 0 ? value.toDouble() : null;

  /// "special-illustration-foil" -> "Special illustration foil".
  static String _label(String key) {
    final known = _variantLabels[key];
    if (known != null) return known;
    final words = key.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    if (words.isEmpty) return key;
    return words[0].toUpperCase() + words.substring(1);
  }
}

/// One printed version of a card, e.g. "Poké Ball pattern" (Story #94).
@immutable
class CardVariant {
  const CardVariant({required this.label, this.price});

  /// Name shown to people, e.g. "Reverse Holo" or "Master Ball pattern".
  final String label;

  /// This version's price, or null when TCGdex has none.
  final CardPrice? price;
}

/// A version read from TCGdex, with what it takes to sort it.
class _ReadVariant {
  _ReadVariant(
    this.variant, {
    required this.type,
    required this.special,
    this.fromNormal = false,
  }) : rank = _rank(type);

  final CardVariant variant;

  /// TCGdex's type: normal, holo, reverse, or something new.
  final String type;

  /// A "normal" TCGdex lists that is really the holo (see [sellsOnlyHolo]).
  final bool fromNormal;

  /// Normal 0, Holo 1, Reverse Holo 2, anything else 3.
  final int rank;

  /// A ball pattern, stamp, subtype or size: listed after the plain ones.
  final bool special;

  static const _types = ['normal', 'holo', 'reverse'];

  static const _typeLabels = {
    'normal': 'Normal',
    'holo': 'Holo / Foil',
    'reverse': 'Reverse Holo',
  };

  static const _foilLabels = {
    'pokeball': 'Poké Ball pattern',
    'masterball': 'Master Ball pattern',
  };

  static const _flagLabels = {
    'firstEdition': '1st Edition',
    'wPromo': 'W Promo',
  };

  /// TCGplayer's names for each type's product; older sets add
  /// "unlimited-".
  static const _tcgplayerKeys = {
    'normal': ['normal', 'unlimited-normal'],
    'holo': ['holofoil', 'unlimited-holofoil'],
    'reverse': ['reverse-holofoil'],
  };

  /// True when TCGplayer sells the card as a holo but not as a normal print.
  /// TCGdex still lists a "normal" for some holo rares (e.g. Xerneas
  /// me01-064); that version is really the holo.
  static bool sellsOnlyHolo(Map<String, dynamic>? cardPricing) {
    final tcgplayer = cardPricing?['tcgplayer'];
    if (tcgplayer is! Map<String, dynamic>) return false;
    bool sells(List<String> keys) =>
        keys.any((k) => tcgplayer[k] is Map<String, dynamic>);
    return sells(const ['holofoil', 'unlimited-holofoil', '1st-edition-holofoil']) &&
        !sells(const ['normal', 'unlimited-normal', '1st-edition-normal']);
  }

  static int _rank(String type) {
    final i = _types.indexOf(type);
    return i == -1 ? _types.length : i;
  }

  /// One `variants_detailed` entry, e.g. `{type: reverse, foil: pokeball}`,
  /// or null when it has no type.
  static _ReadVariant? fromDetailed(Map<String, dynamic> entry,
      Map<String, dynamic>? cardPricing, bool normalIsHolo) {
    final listed = entry['type'];
    if (listed is! String || listed.trim().isEmpty) return null;
    final fromNormal = normalIsHolo && listed == 'normal';
    final type = fromNormal ? 'holo' : listed;
    final foil = _string(entry['foil']);
    final subtype = _string(entry['subtype']);
    final size = _string(entry['size']);
    final stamps = [
      if (entry['stamp'] case final List list)
        for (final s in list) ?_string(s),
    ];
    final firstEdition = stamps.remove('1st-edition');

    final pattern = _foilLabels[foil];
    final parts = [
      pattern ?? _typeLabels[type] ?? _words(type),
      if (foil != null && pattern == null) '${_words(foil)} foil',
      if (subtype != null) _words(subtype),
      if (size != null && size != 'standard') _words(size),
      for (final stamp in stamps) '${_words(stamp)} stamp',
      if (firstEdition) '1st Edition',
    ];
    final special = foil != null ||
        subtype != null ||
        (size != null && size != 'standard') ||
        stamps.isNotEmpty ||
        firstEdition;

    final own = entry['pricing'];
    final ownPricing = own is Map<String, dynamic> ? own : null;
    return _ReadVariant(
      CardVariant(
        label: parts.join(' · '),
        price: _price(
          type: type,
          ownPricing: ownPricing,
          cardPricing: cardPricing,
          special: special,
          firstEdition: firstEdition,
        ),
      ),
      type: type,
      special: special,
      fromNormal: fromNormal,
    );
  }

  /// One `variants` flag that is true, e.g. `reverse` or `firstEdition`.
  static _ReadVariant fromFlag(String listed, bool holo,
      Map<String, dynamic>? cardPricing, bool normalIsHolo) {
    final fromNormal = normalIsHolo && listed == 'normal';
    final flag = fromNormal ? 'holo' : listed;
    final label = _typeLabels[flag] ?? _flagLabels[flag] ?? _words(flag);
    final known = _typeLabels.containsKey(flag);
    final firstEdition = flag == 'firstEdition';
    return _ReadVariant(
      CardVariant(
        label: label,
        price: known || firstEdition
            ? _price(
                type: firstEdition && holo ? 'holo' : flag,
                ownPricing: null,
                cardPricing: cardPricing,
                special: firstEdition,
                firstEdition: firstEdition,
              )
            : null,
      ),
      type: flag,
      special: !known,
      fromNormal: fromNormal,
    );
  }

  /// This version's price: TCGplayer (USD), else Cardmarket trend (EUR).
  ///
  /// A special version (ball pattern, stamp, ...) is its own product, so it
  /// only reads its own pricing, never the plain card's. A 1st Edition
  /// without its own pricing reads TCGplayer's 1st Edition prices.
  static CardPrice? _price({
    required String type,
    required Map<String, dynamic>? ownPricing,
    required Map<String, dynamic>? cardPricing,
    required bool special,
    required bool firstEdition,
  }) {
    final pricing =
        ownPricing ?? (special && !firstEdition ? null : cardPricing);
    if (pricing == null) return null;

    final holo = type != 'normal';
    final keys = firstEdition
        ? [
            holo ? '1st-edition-holofoil' : '1st-edition-normal',
            holo ? '1st-edition-normal' : '1st-edition-holofoil',
          ]
        : _tcgplayerKeys[type] ?? const <String>[];

    final tcgplayer = pricing['tcgplayer'];
    if (tcgplayer is Map<String, dynamic>) {
      for (final key in keys) {
        if (tcgplayer[key] case final Map<String, dynamic> product) {
          if (CardDetails._variantAmount(product) case final amount?) {
            return CardPrice(variant: '', amount: amount, currency: 'USD');
          }
        }
      }
      // A special version's own product may be filed under another name,
      // e.g. a Poké Ball pattern reverse holo under "holofoil".
      if (special && ownPricing != null) {
        final amounts = [
          for (final product in tcgplayer.values)
            if (product is Map<String, dynamic>)
              ?CardDetails._variantAmount(product),
        ];
        if (amounts.length == 1) {
          return CardPrice(variant: '', amount: amounts.single, currency: 'USD');
        }
      }
    }

    // Cardmarket has one product per card: "-holo" is its reverse holo.
    if (firstEdition && ownPricing == null) return null;
    final cardmarket = pricing['cardmarket'];
    if (cardmarket is Map<String, dynamic>) {
      final key = type == 'reverse' && !special ? 'trend-holo' : 'trend';
      if (CardDetails._amount(cardmarket[key]) case final amount?) {
        return CardPrice(variant: '', amount: amount, currency: 'EUR');
      }
    }
    return null;
  }

  static String? _string(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  /// "set-logo" -> "Set logo", "shinyFoil" -> "Shiny foil".
  static String _words(String key) {
    final words = key
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAll(RegExp(r'[-_\s]+'), ' ')
        .trim()
        .toLowerCase();
    if (words.isEmpty) return key;
    return words[0].toUpperCase() + words.substring(1);
  }
}

/// One price for one version of a card, e.g. Normal at $0.28 (Story #86).
@immutable
class CardPrice {
  const CardPrice({
    required this.variant,
    required this.amount,
    required this.currency,
  });

  /// The printed version, e.g. "Normal" or "Reverse holo".
  final String variant;
  final double amount;

  /// ISO code from TCGdex: "USD" or "EUR".
  final String currency;

  static const _symbols = {'USD': r'$', 'EUR': '€'};

  /// "$1,234.50", "€0.18", or "GBP 2.00" for a currency without a symbol.
  String get formatted {
    final cents = (amount * 100).round();
    final whole = (cents ~/ 100).toString();
    final grouped = whole.replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final number = '$grouped.${(cents % 100).toString().padLeft(2, '0')}';
    final symbol = _symbols[currency];
    return symbol == null ? '$currency $number' : '$symbol$number';
  }
}

/// Reads card details from the free TCGdex API (no key), the same source the
/// model was trained on.
class CardDetailsApi {
  CardDetailsApi({
    http.Client? client,
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 10),
  })  : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? Uri.parse('https://api.tcgdex.net/v2/en/');

  final http.Client _client;
  final Uri baseUrl;
  final Duration timeout;

  /// TCGdex ids look like "sv03.5-025"; anything else could change the path.
  static final _validId = RegExp(r'^[A-Za-z0-9.]+-[A-Za-z0-9.]+$');

  Future<CardDetails?> fetch(String cardId) async {
    if (!_validId.hasMatch(cardId) || cardId.contains('..')) return null;
    try {
      final response =
          await _client.get(baseUrl.resolve('cards/$cardId')).timeout(timeout);
      if (response.statusCode != 200) return null;
      return CardDetails.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
    } on TimeoutException {
      return null;
    } on FormatException {
      return null;
    } on Exception {
      // ClientException, SocketException, ...: offline or TCGdex is down.
      return null;
    }
  }
}
