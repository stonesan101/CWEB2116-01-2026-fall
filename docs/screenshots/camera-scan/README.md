# Camera scan — emulator test (2026-10-05)

Device: Android emulator `poki_x86_64` (Pixel 6, Android 15 / API 35, x86_64),
back camera set to the emulator's virtual scene. Build: debug APK from
`8-build-camera-and-scan-ui`, including the close (X) button fix.
Full write-up: [../../reports/story-8-camera-scan-report.pdf](../../reports/story-8-camera-scan-report.pdf)

| # | Step | Result | Screenshot |
|---|---|---|---|
| 1 | Open app (fresh install) | Home with **Start Scanning** | [01-home.png](01-home.png) |
| 2 | Tap **Start Scanning** | Android camera permission prompt | [02-permission-prompt.png](02-permission-prompt.png) |
| 3 | Tap **Don't allow** | "Camera permission needed" + **Grant Permission** + close (X) | [03-permission-denied.png](03-permission-denied.png) |
| 3b | Deny a second time | "Camera permission blocked" + **Open Settings** + close (X) | [03b-permission-blocked.png](03b-permission-blocked.png) |
| 4 | Allow camera, Start Scanning | Live camera, card frame, shutter, close (X) | [04-live-camera.png](04-live-camera.png) |
| 5 | Tap shutter | Photo cropped to frame; **Retake** / **Find Card** | [05-captured-preview.png](05-captured-preview.png) |
| 6 | Tap **Retake** | Back to live camera | [06-after-retake.png](06-after-retake.png) |
| 7 | Capture, tap **Find Card** | Back on Home; log `Captured 81150 bytes for lookup.` | [07-home-after-find-card.png](07-home-after-find-card.png) |
| 8 | Tap X on live camera | Back on Home | [08-closed-from-live-camera.png](08-closed-from-live-camera.png) |
| 9 | Android back from camera | Back on Home | [09-back-gesture-from-camera.png](09-back-gesture-from-camera.png) |
| 10 | History tab | Blank placeholder (not part of this story) | [10-history-tab.png](10-history-tab.png) |
| 11 | Settings tab | Blank placeholder (not part of this story) | [11-settings-tab.png](11-settings-tab.png) |
| 12 | Profile icon | Blank Login placeholder (login is on `login-registration-ui`) | [12-profile-login.png](12-profile-login.png) |
