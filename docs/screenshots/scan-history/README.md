# Scan history: emulator test (2026-12-02)

Story: #56. Device: Android emulator `poki_api35` (Android 15), a small screen (720x1280, 360x640 dp) and a large one (1080x2400).
Before: master `245da5f`. After: `56-show-real-scan-history`. Debug builds against the Dart `auth_server` with the throwaway MySQL database and one test account.

A local stand-in matcher (not committed) answered the scans with two made-up cards ("Test Set") and an unknown one, because the real card seed and model are not on this PC. The photos are the emulator's test pattern and images from this repository. The wording for deleting a "Not recognised" scan was changed after these screenshots.

| Screen | Before | After |
|---|---|---|
| History | [small](small-before-history.png), [large](large-before-history.png) (mock scans) | [small](small-after-history.png), [large](large-after-history.png), [landscape](landscape-after-history.png) (the user's scans) |
| A signed-in scan | None | [already Saved](large-after-scan-saved.png), then [at the top of History](large-after-new-scan.png) |
| Delete | None | [confirm](large-after-delete-confirm.png), [deleted](large-after-deleted.png) |
| Server unreachable | None | [small](small-after-offline.png), [large](large-after-offline.png) |
