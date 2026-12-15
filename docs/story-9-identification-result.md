# Story #9 - Identification Result UI

Shows the user what the scanner identified: the captured photo, object name,
confidence, category and description, with feedback buttons and Scan Again.
Until the identify API is connected (Story #15), the screen shows placeholder
data: **Pikachu, 93%, Pokémon Card**.

## Where the code lives

| File | Purpose |
|---|---|
| `lib/screens/scan/result_screen.dart` | The Result screen and `ResultScreenArgs` |
| `lib/models/scan_result.dart` | UI-safe result model and the placeholder result |
| `lib/screens/home/home_screen.dart` | Start Scanning -> camera -> result, Scan Again loop |
| `lib/app.dart` | `/result` route |
| `test/result_screen_test.dart` | Tests T1-T8, N1-N2, S1-S2 |

## How to see it

1. Get the packages: `flutter pub get`
2. Connect an Android phone with USB debugging on (or start an emulator), then run:
   ```
   flutter run
   ```
3. Log in, or stay a guest (guests see results too since Story #48).
4. Tap **Start Scanning**, allow the camera, line up a card and capture it, then
   tap **Find Card**. The Result screen opens with your photo and the
   placeholder result.
5. Tap **Yes** / **No** to give feedback, **Scan Again** to reopen the camera,
   or **Done** / **X** to return to Home.

Signed out, the result is shown as well. **Save to History** then asks the
guest to log in or create an account (Story #48).

### Logging in during development

The app talks to the auth server in `auth_server/` on port 8080:

```
dart run auth_server/bin/server.dart
```

It needs `auth_server/.env` with a `JWT_SECRET` first (see [Server settings](../README.md#server-settings-env)).

On Android (a real phone or the emulator), run `adb reverse tcp:8080 tcp:8080`
before `flutter run` so the app's `localhost:8080` reaches the server on the PC.
Without it, login fails with "Could not reach the server".

## How to run the tests

```
flutter test test/result_screen_test.dart   # Story #9 tests only
flutter test                                 # whole app
```

Test IDs in the test names match the HW01 Testing Document.

## Connecting the real API later

When `POST /api/identify` returns a result, build a `ScanResult` from it and
pass it in `ResultScreenArgs` instead of `ScanResult.placeholder`
(see `_startScanning` in `home_screen.dart`). Copy only display fields
(name, confidence, category, description); do not pass server IDs or URLs to
the UI.
