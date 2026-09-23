# Object Capture — Camera Screen

Single-page Flutter UI implementing the user story: capture an image of an
object so the app can identify it.

## Files
- `lib/camera_capture_page.dart` — the whole flow (permission → live camera →
  capture → preview → retake/submit).
- `lib/main.dart` — minimal app shell wiring the page in.
- `pubspec.yaml` — required dependencies.

## Acceptance criteria coverage
| Criteria | Where |
|---|---|
| Camera permission requested | `_startPermissionFlow()` |
| Camera opens | `_initializeCamera()` + `CameraPreview` |
| Image can be captured | `_captureImage()`, triggered only by the shutter button tap |
| Image preview shown | `_buildPreview()` (`Image.file`) |
| Retake option available | `_retake()` |
| Submit option available | `_submit()` → `widget.onSubmit(File)` |
| Permission denial handled | `_Stage.permissionDenied` / `_Stage.permissionPermanentlyDenied` states, with a "Grant Permission" or "Open Settings" recovery action |
| Camera errors handled | `_Stage.cameraError` state with retry, catches `CameraException` around init and capture |

## Security notes
- Camera is never opened without the OS-level permission being granted first.
- The shutter only fires on an explicit user tap — there's no path that
  captures automatically.
- Captured images live in the OS temp/cache location that the `camera`
  plugin writes to (`XFile.path`). The page deletes that file on retake and
  when the page is disposed, so nothing lingers after the flow ends. If your
  `onSubmit` needs the image beyond that point (e.g. to upload), copy or read
  it synchronously inside `onSubmit` before returning.

## Platform setup required

**Android** — add to `android/app/src/main/AndroidManifest.xml` (inside
`<manifest>`, above `<application>`):
```xml
<uses-permission android:name="android.permission.CAMERA" />
```
Also set `minSdkVersion` to at least 21 in `android/app/build.gradle`.

**iOS** — add to `ios/Runner/Info.plist`:
```xml
<key>NSCameraUsageDescription</key>
<string>We need camera access to capture a photo of the object to identify.</string>
```

## Install
```bash
flutter pub get
flutter run
```
