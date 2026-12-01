# Fresh photo check (Story #77)

These rules were committed **before any photo was scored**. The labels were checked by eye against the
name and printed number on each card, without looking at any score.

## Photos
16 photos received 2026-12-01, two of each card copy, 1450×2576, taken by EV with the same iPhone as
before (`ev`, `iphone16`; E's answer, added before scoring). So these are new cards from a known phone, not a new-phone test. No file matches an earlier photo. 7 different cards: 005 Exeggutor, 030 Centiskorch, 044 Eiscue
(two copies, A and B, the same print), 045 Magnemite, 053 Heliolisk, 065 Greavard, 103 Fearow. Magnemite also
has photos in the test set, and the other six cards were never photographed before. None of the 7 is a training card.

They are kept in `data/card-ref/fresh/` with `fresh.csv` (git-ignored, metadata removed). They are never used for
training, tuning, choosing a cut-off or changing the crop.

## What is compared
1. Baseline: v0.4.0 without cropping, at its own cut-off (0.863).
2. v0.4.1, v0.5.0 and v0.6.0 with cropping, each at its own saved cut-off (0.863, 0.825, 0.875).
3. The same three with cropping at the common cut-off 0.863.

## Rules
- All models score all 16 photos once.
- Main number: photos with the right card **and** accepted. Also reported: right but "unknown", wrong, wrong accepted.
- **A wrong card accepted counts against a model before anything else.**
- A difference of 2 photos or fewer out of 16 is a **tie**.
- The demo model (v0.4.1) changes only if another model is at least 3 photos better at the common cut-off with no more
  wrong cards accepted, and then only with E's OK.
- Nothing about the models, cut-offs or crop is changed because of these photos. Once scored they are no longer fresh.
- Two photos of the same card are not independent, so this is closer to 7 or 8 results than to 16.
