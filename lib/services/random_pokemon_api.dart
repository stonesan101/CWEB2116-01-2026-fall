import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:http/http.dart' as http;
import '../config/app_config.dart';

/// Loads the Pokémon shown on the capture screens, or null when it can't.
typedef WildPokemonLoader = Future<WildPokemon?> Function();

/// The random Pokémon that "appears" on the capture and confirm screens.
class WildPokemon {
  const WildPokemon({required this.id, required this.name, required this.type});

  /// National Pokédex number, used for the official artwork.
  final int id;

  /// Display name, e.g. "Mr. Mime".
  final String name;

  /// Primary type, e.g. "fire".
  final String type;

  /// The color of [type], or null for a type without a standard color.
  Color? get color => PokemonTypeColors.of(type);

  /// Builds one from a PokéAPI `/pokemon/{id}` response, or returns null
  /// when the response is missing the fields we need.
  static WildPokemon? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['name'];
    final types = json['types'];
    if (id is! int || name is! String || types is! List || types.isEmpty) {
      return null;
    }
    // types is ordered by slot; slot 1 is the primary type.
    final first = types.first;
    final type = first is Map<String, dynamic> ? first['type'] : null;
    final typeName = type is Map<String, dynamic> ? type['name'] : null;
    if (typeName is! String) return null;
    return WildPokemon(id: id, name: displayName(name), type: typeName);
  }

  /// Turns PokéAPI's lowercase, hyphenated names into display names:
  /// "charmander" → "Charmander", "mr-mime" → "Mr Mime".
  static String displayName(String apiName) => apiName
      .split('-')
      .where((part) => part.isNotEmpty)
      .map((part) => part[0].toUpperCase() + part.substring(1))
      .join(' ');
}

/// The standard colors for each Pokémon type.
abstract final class PokemonTypeColors {
  static const Map<String, Color> byType = {
    'normal': Color(0xFFA8A77A),
    'fire': Color(0xFFEE8130),
    'water': Color(0xFF6390F0),
    'electric': Color(0xFFF7D02C),
    'grass': Color(0xFF7AC74C),
    'ice': Color(0xFF96D9D6),
    'fighting': Color(0xFFC22E28),
    'poison': Color(0xFFA33EA1),
    'ground': Color(0xFFE2BF65),
    'flying': Color(0xFFA98FF3),
    'psychic': Color(0xFFF95587),
    'bug': Color(0xFFA6B91A),
    'rock': Color(0xFFB6A136),
    'ghost': Color(0xFF735797),
    'dragon': Color(0xFF6F35FC),
    'dark': Color(0xFF705746),
    'steel': Color(0xFFB7B7CE),
    'fairy': Color(0xFFD685AD),
  };

  /// The color for [type] (case-insensitive), or null if it isn't one of
  /// the 18 standard types.
  static Color? of(String type) => byType[type.toLowerCase()];
}

/// Picks a random Pokémon from PokéAPI.
class RandomPokemonApi {
  RandomPokemonApi({
    http.Client? client,
    math.Random? random,
    this.timeout = const Duration(seconds: 8),
  })  : _client = client ?? http.Client(),
        _random = random ?? math.Random();

  /// Highest National Pokédex number PokéAPI has a `/pokemon/{id}` for
  /// (1–1025 are the regular species).
  static const maxId = 1025;

  final http.Client _client;
  final math.Random _random;
  final Duration timeout;

  /// Fetches a random Pokémon, or returns null on any failure (offline,
  /// timeout, bad response) so the screen can keep its default colors.
  Future<WildPokemon?> fetchRandom() async {
    final id = _random.nextInt(maxId) + 1;
    try {
      final response = await _client
          .get(Uri.parse(AppConfig.pokeApiBaseUrl)
          .resolve('pokemon/$id')).timeout(timeout);
      if (response.statusCode != 200) return null;
      return WildPokemon.fromJson(jsonDecode(response.body));
    } catch (_) {
      return null;
    }
  }
}
