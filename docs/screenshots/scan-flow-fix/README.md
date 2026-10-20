# Scan flow fix: emulator test (2026-10-20)

Story: #36. Device: Android emulator `poki_x86_64` (`sdk gphone64 x86_64`).
API: Dart `auth_server` on port 8080 (`10.0.2.2:8080` from the emulator), logged in with a local test account.

| # | Step | Result | Screenshot |
|---|---|---|---|
| 1 | Start Scanning, tap shutter | Photo cropped to frame; **Retake** / **Find Card** | [01-captured-preview.png](01-captured-preview.png) |
| 2 | Tap **Find Card** | Buttons disabled while the photo uploads | [02-uploading.png](02-uploading.png) |
| 3 | Before the fix (master `f982479`) | Upload succeeds, but the app returns to Home and the Result screen never opens | [03-before-fix-back-on-home.png](03-before-fix-back-on-home.png) |
| 4 | After the fix | Result screen with the photo and the server's answer: **Unknown card, 0%** | [04-after-fix-result-screen.png](04-after-fix-result-screen.png) |
| 5 | Find Card with a token from an older server run | "Your session has expired. Please log in again." with **Log in** | [05-expired-session-error.png](05-expired-session-error.png) |
| 6 | Find Card with the server stopped | "Could not reach the server. Check your connection." and the photo stays on screen | [06-server-offline-error.png](06-server-offline-error.png) |

Automated: `test/scan_flow_test.dart` fails on master and passes with the fix; all 69 app tests pass.
