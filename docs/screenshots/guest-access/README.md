# Guest access: emulator test (2026-12-02)

Story: #48. Device: Android emulator `poki_api35` (Android 15), resized with `wm size` to a small screen (720x1280, 360x640 dp) and a large one (1600x2560, 800x1280 dp).
Before: master `170951c`. After: `48-guest-access` with the PR #72 review fixes. Debug builds against the Dart `auth_server` on port 8080 (in-memory users, test account only).

The trained card model isn't on this PC, so a local stand-in matcher (not committed) answered every scan with Pikachu. The photos are the emulator's test pattern, and the card details lookup didn't load on the emulator, so no card art is shown.

| Screen | Before | After | What changed |
|---|---|---|---|
| History as a guest | [small](small-before-history-guest.png), [large](large-before-history-guest.png) | [small](small-after-history-guest.png), [large](large-after-history-guest.png) | Was locked behind "Sign in required"; now says scans need an account to be saved, with Start Scanning, Log in and Create account |
| Settings as a guest | [small](small-before-settings-guest.png), [large](large-before-settings-guest.png) | [small](small-after-settings-guest.png), [large](large-after-settings-guest.png) | Was locked; now shows Preferences and About, with Log in in place of the profile |
| Find Card as a guest | [small](small-before-find-card-guest.png), [large](large-before-find-card-guest.png) | [small](small-after-result-guest.png), [large](large-after-result-guest.png) | Was "Please log in to identify cards."; now shows the result |
| Save to History button | None | [small, scrolled](small-after-result-guest-save.png), [large](large-after-result-guest.png) | New |
| Tap Save to History as a guest | None | [small](small-after-save-prompt.png), [large](large-after-save-prompt.png) | Asks to log in or create an account; can be cancelled |
| After logging in | None | [small](small-after-saved.png), [large](large-after-saved.png) | Returns to the same result and saves it |
