# Poki App - Pokémon Card Scanner

CWEB2116-01 (Fall 2026) research and development project. A Flutter mobile app
that scans Pokémon cards with the phone camera and identifies them with a custom
machine-learning model.

**Architecture (target):** mobile app → REST API → custom ML model + card database
→ LLM explanation → result back to the user, with user feedback feeding retraining.

## Project status

_Last updated: 2026-09-28._

| Area | Status | Where | Who |
|---|---|---|---|
| Home screen UI | ✅ Merged (PR #19) | `lib/screens/home/` | Eduardo |
| Android device setup (app name/icon, NDK pin, device test) | ✅ Merged (PR #19) | `android/`, `docs/device-test-report.pdf` | Eduardo |
| ML training pipeline, model `object-classifier-v0.1.0` | ✅ Merged (PR #20) | [`ml-object-classifier/`](ml-object-classifier/README.md) | amalan01 |
| **Start Scanning opens the camera** (live preview, card frame, capture, retake) | 🔍 In review | `lib/screens/scan/camera_screen.dart`, branch `start-scanning-open-camera` | amalan01 (based on Eric's prototype) |
| Camera prototype (standalone project) | Superseded by the row above | branch `8-build-camera-and-scan-ui` | Eric |
| Login / Register UI (issue #6) | Not merged yet | branch `login-registration-ui` | Amy |
| Send captured card to the API (issue #15) | ⏳ Not started | branch `15-connect-camera-upload-to-api` | - |
| Scan session, Result, History, Settings, Login screens in `lib/` | Placeholders (empty `Scaffold`) | `lib/screens/` | - |
| REST API / backend, card database, LLM | ⏳ Not started | - | - |

### What works on a phone today

1. The app opens on **Home** (temporarily - see Known issues).
2. **Start Scanning** asks for camera permission, then opens a full-screen camera
   with a card-shaped frame.
3. Line the card up, tap the shutter, then **Retake** or **Use This Card**.
4. The photo is cropped to the card frame and handed back to Home, which shows
   "Card captured (N KB)". Identifying the card is the next story (issue #15).

## Repository layout

```
lib/                      Flutter app
  app.dart, app_routes.dart   routes (named routes table)
  screens/home/               Home + bottom navigation shell
  screens/scan/               camera_screen.dart (scanner), scan_frame.dart (crop math),
                              scan/result screens (placeholders)
  screens/auth|history|settings/   placeholders
test/                     Flutter tests (scan_frame_test.dart covers the crop math)
android/, ios/, web/ ...  platform projects
ml-object-classifier/     Python/PyTorch training pipeline - see its README
docs/                     device test report
```

## Getting started (Flutter app)

### Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Flutter | **3.47.x** (Dart 3.13) | `pubspec.yaml` requires Dart `^3.13.2`; older Flutter fails with `Unresolved reference 'fileMode'`. Run `flutter upgrade`. |
| Android SDK Platform | **36** | |
| Android NDK | **30.0.16248370** | Pinned in `android/app/build.gradle.kts`. |
| Android Build-Tools | 36.0.0 | |

If Gradle cannot auto-install the SDK parts ("Package ndk not found"), install them
with the new slash-style names:

```bash
sdkmanager "ndk/30.0.16248370" "platforms/android-36" "build-tools/36.0.0"
```

(`sdkmanager` is in `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin`.)

### Run

```bash
flutter pub get
flutter devices                 # find your phone / emulator id
flutter run -d <device-id>
flutter test test/scan_frame_test.dart
flutter analyze
```

To mirror an Android phone on your PC while testing, [scrcpy](https://github.com/Genymobile/scrcpy)
works well (`winget install Genymobile.scrcpy`).

## Camera / scan flow (for whoever builds the API upload)

- `CameraScreen` (`lib/screens/scan/camera_screen.dart`) returns a `CapturedCard`
  with `bytes` - a JPEG already **cropped to the card frame** and rotated upright.
- The hand-off point is `_openCamera()` in `lib/screens/home/home_screen.dart`
  (marked `TODO(camera-upload story)`): send `result.bytes` to `/api/identify` and
  navigate to the Result screen instead of showing the SnackBar.
- `CameraScreen(onSubmit: ...)` lets a scan-session screen collect several cards
  without closing the camera.
- Privacy: the camera's temporary photo file is deleted as soon as it is read; only
  the cropped bytes are kept in memory. The app does not request the microphone.
- The ML model's prediction output already matches the planned API response:
  `{"prediction": "...", "confidence": 0.93, "model_version": "v0.1.0"}`
  (see `ml-object-classifier/src/predict.py`).

## Machine-learning model

See [`ml-object-classifier/README.md`](ml-object-classifier/README.md) and the
[completion report](ml-object-classifier/docs/COMPLETION_REPORT.md).
Summary: `python src/train.py --config config/training.yaml` trains and versions a
MobileNetV3-Small classifier. `v0.1.0` was trained on a **placeholder shapes
dataset** (99% validation accuracy) to prove the pipeline - it still needs the
real Pokémon card photos and an agreed class list.

## Known issues / troubleshooting

- **`test/widget_test.dart` fails on `master`.** It expects the Login screen, but
  `lib/app.dart` temporarily starts on Home (`// TEMP: start on Home for device
  testing`). Switch `initialRoute` back to `AppRoutes.login` when Login is merged.
- **Windows: `Could not close incremental caches ... different roots`** when building
  Android. Happens when the project and the Flutter pub cache are on different drives
  (e.g. project on `D:`). Add `kotlin.incremental=false` to your personal
  `%USERPROFILE%\.gradle\gradle.properties` (not the project's), then delete
  `build/<plugin>/kotlin` and rebuild.
- **`INSTALL_FAILED_UPDATE_INCOMPATIBLE`** on a phone that has a build from another
  PC: debug builds are signed per machine. `flutter run` uninstalls the old copy
  automatically (its local data is lost).
- **iOS (not yet tested - needs a Mac):** the project uses Swift Package Manager,
  so `permission_handler` enables the camera permission automatically from
  `NSCameraUsageDescription` in `Info.plist`. Builds started from Xcode.app need
  `PERMISSION_HANDLER_INFO_PLIST` set (see the permission_handler_apple README);
  if you switch to CocoaPods, add the `PERMISSION_CAMERA=1` macro to the Podfile.
- **Web:** the scanner works in a browser, but the captured photo's blob URL is not
  revoked (minor memory use until the page reloads).
- `permission_handler` is pinned to **12.x** on purpose: 13.x requires Android
  compileSdk 37 and the project builds with 36.

## Team workflow

- Branch per issue: `<issue#>-short-name`, pull request into `master`.
- Copilot code review is requested automatically on new pull requests.
- Don't commit personal files (`.vscode/`) or line-ending-only changes to the
  generated plugin registrants under `linux/`, `macos/`, `windows/`.
