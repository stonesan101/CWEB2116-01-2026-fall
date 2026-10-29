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

## Random Pokémon type color (2026-10-26)

E asked for the background to use a random Pokémon's "base attack color". Pokémon don't have an attack color, so this uses the color of the random Pokémon's **primary type** (the first entry in PokéAPI's `types`, e.g. Fire `#EE8130`, Electric `#F7D02C`), with the 18 standard type colors.

Each time Capture opens it picks an id from 1–1025, fetches `https://pokeapi.co/api/v2/pokemon/{id}`, fades the top of the background from red to the type color, and shows the official artwork with "A wild … appeared!" and the type between the title and the window. Confirm/Retake is the same screen, so it keeps the same Pokémon and color; Retake doesn't fetch again. Text and the close button switch between white and dark, whichever has better contrast on the color. Offline, slow (8 s timeout) or bad responses keep the red.

Emulator `poki_x86_64` started with `-dns-server 10.1.1.20` (the campus network blocked 8.8.8.8 on this day).

| # | Screen | Result | Screenshot |
|---|---|---|---|
| 6 | Capture, Jumpluff | Grass green, dark text | [06-type-capture-grass.png](06-type-capture-grass.png) |
| 7 | Confirm, same visit | Same Jumpluff and green, banner moves the photo down a little | [07-type-confirm-grass.png](07-type-confirm-grass.png) |
| 8 | Capture, Tapu Koko (light color) | Electric yellow, dark text and close button stay readable | [08-type-capture-electric.png](08-type-capture-electric.png) |
| 9 | Confirm, same visit | Same Tapu Koko and yellow | [09-type-confirm-electric.png](09-type-confirm-electric.png) |
| 10 | Tap **Retake** | Back to the camera with the same Pokémon, no new fetch | [10-type-retake-same-pokemon.png](10-type-retake-same-pokemon.png) |
| 11 | Six more opens (tops only) | Fighting (white text), Steel, Grass, Fairy, Fairy, Normal (dark text) | [11-type-six-opens.png](11-type-six-opens.png) |
| 12 | No DNS on the emulator | Stays red, no banner, camera works as before | [12-type-offline-fallback-red.png](12-type-offline-fallback-red.png) |

Automated: `test/wild_pokemon_test.dart` (16 tests) covers the type-to-color map, PokéAPI parsing, random id range, fallback to null on errors/bad status/bad body/timeout, the white-or-dark contrast choice (and that it is at least 3:1 on every type color), and the page itself with a fake loader: red while loading, fade to the type color with the banner, red on failure/null/no loader, and only one load per visit. No test touches the network. All 92 tests pass; `flutter analyze` shows only the 2 existing `auth_server` infos.

### Bigger artwork

E asked for the Pokémon image to be 50% bigger: the artwork went from 60 to 90 dp and the banner from 60 to 90 dp tall. On Capture it still scales down to the gap above the window (and hides below 36 dp), so it never covers the window or the buttons; on Confirm the photo gets a little smaller to make room.

| # | Screen | Result | Screenshot |
|---|---|---|---|
| 13 | Capture, Baltoy | 1.5x artwork, ends just above the window | [13-bigger-artwork-capture.png](13-bigger-artwork-capture.png) |
| 14 | Confirm, same visit | Same Baltoy at 1.5x, photo and buttons clear | [14-bigger-artwork-confirm.png](14-bigger-artwork-confirm.png) |

### "Confirm Scan" header

E didn't like "Check your photo", so the confirm step's title is now **Confirm Scan**, to pair with **Scan a Card** on Capture.

| # | Screen | Result | Screenshot |
|---|---|---|---|
| 15 | Confirm, Togepi | Title reads "Confirm Scan"; Fairy pink, dark text | [15-confirm-scan-header.png](15-confirm-scan-header.png) |
