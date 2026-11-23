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
  });

  final String id;
  final String name;
  final String setName;

  /// The printed number, e.g. "025/165", or just "025" when the set size is
  /// unknown.
  final String number;
  final String? rarity;
  final String? imageUrl;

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
    return CardDetails(
      id: id,
      name: name,
      setName: setName,
      number: official is int ? '$localId/$official' : localId,
      rarity: rarity is String && rarity.isNotEmpty ? rarity : null,
      // TCGdex image URLs need a quality and format appended.
      imageUrl: image is String && image.isNotEmpty ? '$image/high.webp' : null,
    );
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
