# App configuration and health check (Story #10)

Every server address the app uses lives in one place: `lib/config/app_config.dart` (`AppConfig`).
The values come from a JSON file in `config/` when the app is built.

## Config files

| File | Use for |
|---|---|
| `config/dev.json` | Running on your own computer, the emulator, or a phone over USB |
| `config/prod.json` | Release builds (the backend address is a placeholder until a real server exists) |

| Key | What it is | dev | prod |
|---|---|---|---|
| `API_BASE_URL` | Our backend (auth_server) | `http://localhost:8080` | `https://api.example.com` (placeholder) |
| `TCGDEX_BASE_URL` | TCGdex card details | `https://api.tcgdex.net/v2/en/` | same |
| `POKE_API_BASE_URL` | PokéAPI Pokémon data | `https://pokeapi.co/api/v2/` | same |
| `POKE_SPRITE_BASE_URL` | Pokémon artwork on Login and Sign Up | GitHub sprite folder | same |

Every file must have every key. If you add an address, add it to `AppConfig`, `AppConfig.allUrls` and both files.

## Running

```powershell
# Development (Chrome, emulator, or phone after: adb reverse tcp:8080 tcp:8080)
flutter run --dart-define-from-file=config/dev.json

# Release build
flutter build apk --release --dart-define-from-file=config/prod.json
```

With no file, `AppConfig` uses the same values as `dev.json`.

## HTTPS in production

`AppConfig.validate()` runs in `main()` before the app starts. In a **release** build, every address must start with
`https://`, or the app stops with an error naming the bad key. Debug builds skip the check, so `http://localhost`
works while developing.

## Health check

- **Server:** `GET /api/health` on auth_server. No login needed. Returns `200 {"status":"ok", ...}` when every configured dependency is up, or `503 {"status":"degraded", ...}` when one is down. See [GET /api/health](../README.md#get-apihealth-story-54) for the full response.
- **App:** `HealthApi` (`lib/services/health_api.dart`) calls it once when Home opens. The result is `healthy`,
  `unreachable` (no connection), `timeout` (no reply in 5 seconds) or `invalidResponse` (wrong status or body).
- **Shown:** Home's status line drops "Offline mode" only when the server is healthy. Until the check answers, it shows
  "Offline mode".
- **Logged:** one line in the `flutter run` terminal, e.g. `Backend health: healthy`. Only the status name is logged.

Try it by hand: start the server, then `curl http://localhost:8080/api/health`.

## Tests

```powershell
flutter test test/health_api_test.dart          # HealthApi: healthy, server error, bad JSON, offline, timeout
flutter test test/widget_test.dart              # Home shows/hides "Offline mode"
dart test auth_server/test/server_test.dart     # GET /api/health on the server
```