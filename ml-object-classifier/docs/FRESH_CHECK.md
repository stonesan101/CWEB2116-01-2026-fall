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

## Results
The rules were committed in 8874205 (photographer named in f50681f) before any photo was scored. Each model scored the 16
photos once, on 2026-12-01.

| Model | Cut-off | Right and accepted | Right but "unknown" | Wrong card | Wrong accepted |
|---|---|---|---|---|---|
| v0.4.0, no crop (baseline) | 0.863 | 8 | 5 | 3 | 0 |
| **v0.4.1** | own and common, 0.863 | **15** | 1 | 0 | 0 |
| v0.5.0, crop | own, 0.825 | 15 | 1 | 0 | 0 |
| | common, 0.863 | 14 | 2 | 0 | 0 |
| v0.6.0 | own, 0.875 | 12 | 4 | 0 | 0 |
| | common, 0.863 | 12 | 4 | 0 | 0 |

| Photo | v0.4.0, no crop | v0.4.1 | v0.5.0, crop | v0.6.0 |
|---|---|---|---|---|
| Exeggutor 005 (1) | 0.880 | 0.954 | 0.952 | 0.958 |
| Exeggutor 005 (2) | 0.812 | 0.883 | 0.874 | 0.858 |
| Centiskorch 030 (1) | 0.846 | 0.926 | 0.932 | 0.940 |
| Centiskorch 030 (2) | 0.905 | 0.951 | 0.941 | 0.961 |
| Eiscue 044 A (1) | 0.855 | 0.957 | 0.963 | 0.930 |
| Eiscue 044 A (2) | 0.855 | 0.935 | 0.928 | 0.911 |
| Eiscue 044 B (1) | wrong: 067 Gimmighoul 0.743 | 0.864 | 0.877 | 0.861 |
| Eiscue 044 B (2) | 0.932 | 0.949 | 0.941 | 0.929 |
| Magnemite 045 (1) | 0.877 | 0.954 | 0.961 | 0.965 |
| Magnemite 045 (2) | 0.922 | 0.956 | 0.960 | 0.947 |
| Heliolisk 053 (1) | 0.856 | 0.931 | 0.955 | 0.938 |
| Heliolisk 053 (2) | 0.917 | 0.917 | 0.925 | 0.928 |
| Greavard 065 (1) | wrong: `sv03.5-092` 0.755 | 0.764 | 0.798 | 0.807 |
| Greavard 065 (2) | 0.941 | 0.972 | 0.967 | 0.960 |
| Fearow 103 (1) | wrong: 095 Dialga 0.716 | 0.866 | 0.846 | 0.835 |
| Fearow 103 (2) | 0.938 | 0.938 | 0.931 | 0.932 |

(A score without a card name is the right card's.)

- **Cropping is confirmed:** the same model goes from 8 to 15 of 16, and its 3 wrong best guesses become right. No model
  accepts a wrong card.
- **v0.4.1 and v0.5.0 tie** by the rule (15 and 14 at 0.863). v0.4.1 beats **v0.6.0** by 3, just past the tie line; two of
  v0.6.0's misses are within 0.005 of 0.863, and two of v0.4.1's passes are within 0.003 (Eiscue B 1 and Fearow 1). The
  order could flip with a few other photos.
- **By the rule, the demo model stays v0.4.1.** The only photo it misses (Greavard 1, small card with flash glare on the
  art) is missed by all four.
- **Limits:** 16 photos of 7 cards, two or four per card, from one known photographer and phone, all in plastic holders on
  the same kind of table. New cards, but not a new phone or place. These photos are used up now.
