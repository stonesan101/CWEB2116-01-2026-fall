# Camera scan — emulator test (2026-10-05)

Device: Android emulator `poki_x86_64` (Pixel 6, Android 15 / API 35, x86_64),
back camera set to the emulator's virtual scene. Build: debug APK from
`8-build-camera-and-scan-ui`.

| Step | Result | Screenshot |
|---|---|---|
| 1. Open app | Home screen with **Start Scanning** | [1-home.png](1-home.png) |
| 2. Tap **Start Scanning** | Android camera permission prompt | [2-camera-permission.png](2-camera-permission.png) |
| 3. Tap **While using the app** | Live camera with card frame and shutter | [3-live-camera.png](3-live-camera.png) |
| 4. Tap shutter | Photo cropped to the frame; **Retake** / **Find Card** | [4-captured-preview.png](4-captured-preview.png) |
| 5. Tap **Retake** | Back to live camera | [5-after-retake.png](5-after-retake.png) |
| 6. Capture again, tap **Find Card** | Camera closes, back on Home | [6-back-home-after-find-card.png](6-back-home-after-find-card.png) |

App log after step 6:

```
I flutter : Captured 80862 bytes for lookup.
```
