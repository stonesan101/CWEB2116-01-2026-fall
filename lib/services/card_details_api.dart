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
    );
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
