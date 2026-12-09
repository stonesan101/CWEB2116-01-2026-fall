import 'package:flutter/foundation.dart';

/// Every server address and setting the app uses, in one place.
///
/// The values come from a file in the project's `config/` folder when the
/// app is built, for example:
///   flutter run --dart-define-from-file=config/dev.json
///   flutter build apk --release --dart-define-from-file=config/prod.json
class AppConfig {
  const AppConfig._(); // Only static values; never create an instance.

  /// Our backend (auth_server). Uses localhost when no file is given,
  /// which works on Chrome, and on Android after
  /// `adb reverse tcp:8080 tcp:8080`.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8080',
  );

  /// TCGdex, the free public Pokémon card database (no key needed).
  /// CardDetailsApi asks it for a card's name, set and image after our
  /// backend identifies the card. Same address in dev and production.
  /// Must end with "/" because each request adds `cards/<id>` to it.
  static const String tcgDexBaseUrl = String.fromEnvironment(
    'TCGDEX_BASE_URL',
    defaultValue: 'https://api.tcgdex.net/v2/en/',
  );

  /// Official Pokémon artwork from PokéAPI's sprite collection on GitHub
  /// (plain PNG files, not an API). PokemonArtwork shows Charmander and
  /// Squirtle on the Login and Sign Up pages. Must end with "/" because
  /// each image adds `<id>.png` to it.
  static const String pokeSpriteBaseURL = String.fromEnvironment(
    'POKE_SPRITE_BASE_URL',
    defaultValue: 'https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/pokemon/other/official-artwork/',
  );

  /// Every server address above, by the config key it comes from. Add any
  /// new address here too, so [validate] checks it.
  static const Map<String, String> allUrls = {
    'API_BASE_URL': apiBaseUrl,
    'TCGDEX_BASE_URL': tcgDexBaseUrl,
    'POKE_API_BASE_URL': pokeApiBaseUrl,
    'POKE_SPRITE_BASE_URL': pokeSpriteBaseURL,
  };

  /// "HTTPS required for production": in a release build, every address in
  /// [allUrls] must start with `https://`. Debug builds skip the check, so
  /// `http://localhost` still works while developing. Called from `main()`
  /// before the app starts.
  ///
  /// Throws a [StateError] naming the first bad setting. Tests can pass their
  /// own [urls] and [isRelease], since tests never run as release builds.
  static void validate({
    Map<String, String> urls = allUrls,
    bool isRelease = kReleaseMode,
  }) {
    if (!isRelease) return;
    for (final entry in urls.entries) {
      if (!entry.value.startsWith('https://')) {
        throw StateError(
          '${entry.key} must start with https:// in a release build, '
          'but is "${entry.value}". Check the config file you built with.',
        );
      }
    }
  }

  /// PokéAPI, a free public Pokémon database (no key needed).
  /// RandomPokemonApi asks it for a random Pokémon's data.
  /// Must end with "/" because each request adds `pokemon/<id>` to it.
  static const String pokeApiBaseUrl = String.fromEnvironment(
    'POKE_API_BASE_URL',
    defaultValue: 'https://pokeapi.co/api/v2/',
  );
}
