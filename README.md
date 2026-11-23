# CWEB2116-01-2026-fall
Pokémon Card Scanner App

## Docs

- [Camera upload to the identify API](docs/camera-upload.md): how to run and test Story #15
- [Stories6_14_How_To_Run_And_Test.docx](https://github.com/user-attachments/files/33781144/Stories6_14_How_To_Run_And_Test.docx): how to run and test login registration UI and JWT tokens

## Card recognition demo

Story #53: the app scans a card, `auth_server` sends the photo to the card-recognition service, and the Result
screen shows the matched card from TCGdex. Start three things, each in its own PowerShell window, from the repo root.

**1. Recognition service** (Python, runs the trained matcher). `MODEL_DIR` must point at a trained model folder with
`matcher.json`, `backbone.pt`, `index.npy` and `labels.json`. For the demo, use `card-matcher-v0.3.0` from the model
artifact folder (on E's PC: `C:\ml-artifacts\models\card-matcher-v0.3.0`). Model files stay out of Git.

```powershell
cd ml-object-classifier
$env:MODEL_DIR = "C:\ml-artifacts\models\card-matcher-v0.3.0"
.\.venv\Scripts\python.exe src\serve_matcher.py
```

It prints `Card matcher card-matcher-v0.3.0 listening on http://127.0.0.1:8765`. Check it with
`curl http://127.0.0.1:8765/health`. It refuses to start if `MODEL_DIR` is unset or the folder is incomplete.
`MATCHER_HOST` and `MATCHER_PORT` change where it listens.

**2. auth_server** (Dart). `CARD_MATCHER_URL` is where the service listens (default `http://127.0.0.1:8765`).
Accounts are kept in memory, so a restart wipes them; register again after each restart.

```powershell
$env:CARD_MATCHER_URL = "http://127.0.0.1:8765"
dart run auth_server/bin/server.dart
```

If the service is down or too slow, `POST /api/identify` answers 503 `CARD_MATCHER_UNAVAILABLE` and the app asks the
user to try again.

**3. The app.** For the Android emulator or a phone over USB, forward the server port first, then run the app:

```powershell
adb reverse tcp:8080 tcp:8080
flutter run
```

Log in, tap Start Scanning, frame a card and tap Find Card. The Result screen shows the card's picture, name, set,
number and confidence from `https://api.tcgdex.net/v2/en/cards/<cardId>`. A card scoring below the model's unknown
threshold shows "We couldn't recognise this card" with Retake. To scan without a real card on the emulator, start it
with a card photo on the virtual-scene wall:
`emulator -avd <avd> -camera-back virtualscene -virtualscene-poster wall=<photo.jpg>`.
