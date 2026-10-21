# Pokémon theme for Capture and Confirm/Retake: emulator test (2026-10-21)

Story: #45. Device: Android emulator `poki_x86_64` (1080x2400) with its virtual-scene back camera. API: Dart `auth_server` on port 8080 (`10.0.2.2:8080` from the emulator), logged in with a local test account.

| # | Screen | Result | Screenshot |
|---|---|---|---|
| 1 | Capture, before (branch `42-pokemon-auth-theme`) | Black scrim around the window, red corner brackets, plain red circle shutter | [01-before-capture.png](01-before-capture.png) |
| 2 | Confirm/Retake, before | Photo on black, white outlined **Retake**, red **Find Card** | [02-before-confirm.png](02-before-confirm.png) |
| 3 | Capture, after | Poké Ball background outside the window (red top, black band through the frame, light bottom), gold card frame, spinning Poké Ball shutter. Window position and camera feed unchanged | [03-after-capture.png](03-after-capture.png) |
| 4 | Confirm/Retake, after | Photo in a gold trading-card frame on the same background, navy **Retake**, yellow **Find Card** | [04-after-confirm.png](04-after-confirm.png) |
| 5 | Tap **Find Card** | Button dims and shows a spinner while the photo uploads; then the Result screen opens with the server's answer, as before | [05-after-finding-card.png](05-after-finding-card.png) |

Also checked: **Retake** goes back to the live camera, and the close button still leaves the scanner.

Automated: `test/poke_ball_shutter_button_test.dart` covers the new shutter (tap takes the photo, "Take photo" screen reader label, 48x48+ tap target, busy state ignores taps, works with animations off); all 76 app tests pass.
