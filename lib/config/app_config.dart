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

  // TODO: Make release builds refuse an http:// address
  //       ("HTTPS required for production"). Hint: look up kReleaseMode.

  /// PokéAPI, a free public Pokémon database (no key needed).
    /// RandomPokemonApi asks it for a random Pokémon's data.
    /// Must end with "/" because each request adds `pokemon/<id>` to it.
  static const String pokeApiBaseUrl = String.fromEnvironment
  (
    'POKE_API_BASE_URL',
    defaultValue: 'https://pokeapi.co/api/v2/',
  );
}
