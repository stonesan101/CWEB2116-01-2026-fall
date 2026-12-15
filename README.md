# CWEB2116-01-2026-fall

[![CI](https://github.com/stonesan101/CWEB2116-01-2026-fall/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/stonesan101/CWEB2116-01-2026-fall/actions/workflows/ci.yml)

Pokémon Card Scanner App

## Docs

- [Camera upload to the identify API](docs/camera-upload.md): how to run and test Story #15
- [Stories6_14_How_To_Run_And_Test.docx](https://github.com/user-attachments/files/33781144/Stories6_14_How_To_Run_And_Test.docx): how to run and test login registration UI and JWT tokens
- [App configuration and health check](docs/app-config.md): server addresses, config files and the backend health check (Story #10)

## Server settings (.env)

`auth_server` reads every setting from environment variables first, then from `auth_server/.env`
(git-ignored). It checks them all at startup and stops with a message naming the problem setting.

1. Copy the example: `Copy-Item .env.example auth_server/.env`
2. Make a secret for signing login tokens and put it after `JWT_SECRET=` in `auth_server/.env`:

   ```powershell
   [Convert]::ToBase64String((1..48 | ForEach-Object { Get-Random -Maximum 256 }))
   ```

   Use your own value, at least 32 characters. Never commit or share it.
3. Fill in anything else you need (the database, the card matcher); every setting is explained in
   [`.env.example`](.env.example). Empty settings use safe defaults.
4. Start the server: `dart run auth_server/bin/server.dart`. It logs its settings with secrets shown as `****`.

Without `JWT_SECRET` the server won't start. With `APP_ENV=production` it also needs a `JWT_SECRET` of at least
32 characters and `CORS_ORIGINS`.

## Card recognition demo

Story #53: the app scans a card, `auth_server` sends the photo to the card-recognition service, and the Result
screen shows the matched card from TCGdex. Start three things, each in its own PowerShell window, from the repo root.

**1. Recognition service** (Python, runs the trained matcher). `MODEL_DIR` must point at a trained model folder with
`matcher.json`, `backbone.pt`, `index.npy` and `labels.json`. For the demo, use `card-matcher-v0.4.1` from the model
artifact folder (on E's PC: `C:\ml-artifacts\models\card-matcher-v0.4.1`). Model files stay out of Git.
v0.4.1 also matches the card cut out of the photo (#77). Code from before #77 ignores that setting without a warning.

```powershell
cd ml-object-classifier
$env:MODEL_DIR = "C:\ml-artifacts\models\card-matcher-v0.4.1"
.\.venv\Scripts\python.exe src\serve_matcher.py
```

It prints `Card matcher card-matcher-v0.4.1 listening on http://127.0.0.1:8765`. Check it with
`curl http://127.0.0.1:8765/health`. It refuses to start if `MODEL_DIR` is unset or the folder is incomplete.
`MATCHER_HOST` and `MATCHER_PORT` change where it listens.

**2. auth_server** (Dart). `CARD_MATCHER_URL` is where the service listens (default `http://127.0.0.1:8765`).
Accounts are kept in memory (a restart wipes them) unless MySQL is set up: see
[Connecting the API](docs/database.md#connecting-the-api-story-12) (Story #12).
It needs `auth_server/.env` with a `JWT_SECRET` first: see [Server settings](#server-settings-env).

```powershell
$env:CARD_MATCHER_URL = "http://127.0.0.1:8765"
dart run auth_server/bin/server.dart
```

If the service is down or too slow, `POST /api/identify` answers 503 `CARD_MATCHER_UNAVAILABLE` and the app asks the
user to try again.

**3. The app.** For the Android emulator or a phone over USB, forward the server port first, then run the app:

```powershell
adb reverse tcp:8080 tcp:8080
flutter run --dart-define-from-file=config/dev.json
```

Tap Start Scanning (no login needed), frame a card and tap Find Card. The Result screen shows the card's picture, name, set,
number and confidence from `https://api.tcgdex.net/v2/en/cards/<cardId>`. A card scoring below the model's unknown
threshold shows "We couldn't recognise this card" with Retake. To scan without a real card on the emulator, start it
with a card photo on the virtual-scene wall:
`emulator -avd <avd> -camera-back virtualscene -virtualscene-poster wall=<photo.jpg>`.

### Testing with your own card photos on the emulator

The emulator camera can't see a real card, so use **Choose a photo** (the gallery button beside the Poké Ball on Scan
a Card) instead. Copy a photo onto the emulator first; it then shows up in the photo picker:

```powershell
adb push ml-object-classifier\data\card-ref\photos_clean\test\sv03.5-008\es_phone1_001.jpg /sdcard/Pictures/
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Pictures/es_phone1_001.jpg
```

The picked photo goes to Confirm Scan, and Find Card sends it through the same `/api/identify` path as a camera shot.
Photos are scaled to at most 1600 px on the long side so they stay under the 5 MB upload limit.

## API

### GET /api/health (Story #54)

Reports whether the server, the database (#12) and the card matcher (#53) are working. No login needed. Read-only.

```powershell
curl http://localhost:8080/api/health
```

| Situation | Status code | `status` |
|---|---|---|
| Every configured dependency is up | 200 | `"ok"` |
| A configured dependency is down, failing or slower than 2 s | 503 | `"degraded"` |

Example (everything up):

```json
{
  "status": "ok",
  "version": "1.0.0",
  "checks": {
    "database": "ok",
    "cardMatcher": "ok",
    "modelVersion": "card-matcher-v0.3.0"
  }
}
```

Each check is `"ok"`, `"down"` or `"not_configured"`:

- **`database`** is checked only when `DB_HOST` is set (runs `SELECT 1`). Without it: `"not_configured"`.
- **`cardMatcher`** is checked only when `CARD_MATCHER_URL` is set (calls the matcher's `GET /health`). Without it: `"not_configured"`.
- **`modelVersion`** comes from the card matcher while it is up, otherwise `null`.
- `"not_configured"` does not make the status `"degraded"`, so the endpoint works before MySQL or the matcher are set up.

Behaviour:

- Checks run at the same time, each limited to 2 seconds, so the whole request finishes in under 3 seconds even if a dependency hangs.
- Results are cached for 10 seconds, so the endpoint can't be used to hammer the database.
- The response never includes hostnames, ports, usernames, connection strings or error messages: only the words above.

Tests: `auth_server/test/health_test.dart` (fake checks), `auth_server/test/card_matcher_test.dart` (matcher check),
`auth_server/test/server_test.dart` (real server).

## CI

Every pull request and every push to `master` runs the checks in
[`.github/workflows/ci.yml`](.github/workflows/ci.yml). A pull request should
only be merged when all of them are green.

| Job | What it does | Fails when |
|---|---|---|
| **Flutter (analyze + test)** | `flutter analyze`, `flutter test`, and a `flutter pub outdated` report | an analyzer issue or a failing app test |
| **Server (dart test + MySQL)** | Starts a throwaway MySQL 8.4 database, runs the setup scripts in `database/setup/`, then `dart test auth_server/test/` | a failing server test |
| **Python (pytest + pip-audit)** | Installs CPU-only PyTorch and `ml-object-classifier/requirements.txt`, runs `pytest`, then `pip-audit` | a failing test, or any Python package with a known vulnerability |
| **Android (debug APK)** | `flutter build apk --debug` | the build fails |
| **Secret scan (gitleaks)** | Scans the commits for passwords, keys and tokens | something that looks like a secret |

**Download the APK:** open the run under the **Actions** tab, scroll to **Artifacts**,
and download `app-debug-apk` (kept for 7 days).

**Secrets:** CI uses only made-up test values (for example `ci-root-test-only`) for a
database that exists only during the run. No real passwords, keys or tokens are stored
in the workflow. The workflow can only read the repo (`permissions: contents: read`).

**Dependency updates:** [Dependabot](.github/dependabot.yml) checks the pub, pip and
GitHub Actions packages weekly and opens a pull request for each update.

**Not included:** GitHub's dependency review needs a public repo (or GitHub Advanced
Security), so it's skipped while this repo is private.

**Run the same checks locally:**

    flutter analyze
    flutter test
    dart test auth_server/test/
    cd ml-object-classifier && pytest