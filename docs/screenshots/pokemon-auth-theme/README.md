# Pokémon theme for Login and Sign Up: emulator test (2026-10-21)

Story: #42. Device: Android emulator `poki_x86_64` (1080x2400). No server needed; these screens render without one. The Pokémon art loads from PokéAPI, so the emulator needs internet (started with `-dns-server 8.8.8.8` because its default DNS didn't resolve). Shots 3–6 are from a **release** build (`flutter build apk --release`), which loads the art now that the main manifest has the INTERNET permission.

| # | Screen | Result | Screenshot |
|---|---|---|---|
| 1 | Login, before (master `a699ac8`) | Plain white page, default fields and button | [01-before-login.png](01-before-login.png) |
| 2 | Sign Up, before | Plain white page, default fields and button | [02-before-sign-up.png](02-before-sign-up.png) |
| 3 | Login, after | Red Poké Ball background, Charmander (Fire) standing on the band, flipped to face the ball, the Home screen's spinning Poké Ball in the middle, gold-framed card, yellow **Log in** button | [03-after-login.png](03-after-login.png) |
| 4 | Sign Up, after | Same background widget in blue with Squirtle (Water), also flipped; the ball keeps spinning (shots 4 and 5 catch it at different angles) | [04-after-sign-up.png](04-after-sign-up.png) |
| 5 | Sign Up with the keyboard open | Page scrolls so the focused field stays visible; no overflow | [05-sign-up-keyboard-open.png](05-sign-up-keyboard-open.png) |
| 6 | Login submitted empty | Same validation messages as before, styled in the card | [06-login-validation-errors.png](06-login-validation-errors.png) |
| 7 | Login with no internet | Pokémon space stays empty; the rest of the page is unchanged | [07-login-offline-fallback.png](07-login-offline-fallback.png) |
| 8 | Header watermark, zoomed 2x | Before: the band's ends were lighter where they overlapped the rings. After: drawn as one layer, one even tone | [08-watermark-overlap-fix.png](08-watermark-overlap-fix.png) |

Automated: `test/auth_screens_test.dart` renders both pages on a 320x568 screen with the keyboard open and 200% text (it caught a header overflow during development); all 71 app tests pass.

The spinning ball is the same `assets/images/poke_ball.png` animation as the Home hero card, now shared as `SpinningPokeBall`. It stops when the system "remove animations" setting is on.
