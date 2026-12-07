# Dataset card: tcgdex-ref-v2 (Stories #17, #49 and #73)

Reference images of real Pokémon cards, labeled with their TCGdex card id, plus a real phone-photo set for measuring the model. Story #18 trains on this dataset.

Numbers below come from the run on 2026-11-30, which added Mega Evolution (`data/card-ref/summary.json`). Re-run the scripts and update this file whenever the sets change.

## Source API
- TCGdex REST API, English: `https://api.tcgdex.net/v2/en` (free, no API key). The scripts read `CARD_API_BASE_URL` if it is set.
- Card fields used: id, name, set id and name, number (`localId`), rarity, image (`<image>/high.png`, 600×825 PNG).
- pokemontcg.io isn't used. It is deprecated, new keys are no longer issued, and existing keys stop working on 1 March 2027.

## Date pulled
2026-11-30 (`pulled_at` in `summary.json`); the sv03.5 card data is cached from earlier runs. JSON responses are cached in `data/card-ref/.cache/`, so a re-run uses the same card data until that folder is deleted.

## Sets
| TCGdex set id | Name | Cards |
|---|---|---|
| sv03.5 | Scarlet & Violet 151 | 207 |
| me01 | Mega Evolution (set code MEG) | 188 |

The bottom-left corner of a card gives its set. On a me01 card it reads "I MEG EN": regulation mark I, set code MEG, English. That code is what tells reprints with the same art apart, but it's only a few pixels at the matcher's 224×224 input, so the model can't read it.

Add sets in `config/dataset.yaml` under `sets:`.

## Classes
One class per card: the label is the TCGdex card id (for example `sv03.5-025` is Pikachu), so the two sets give 395 classes (207 + 188). The full list with names, numbers and rarities is in `manifest.csv`. The classes were chosen as every card in the sets listed above.

## Splits
| Split | File | Contents |
|---|---|---|
| Train | `train.csv` | 395 reference images + 7,900 `phone-v2` copies (20 per card) = 8,295 images (`augment.py`) |
| Validation | `val.csv` | Cleaned real phone photos, for half the photographed cards (`check_photos.py`) |
| Test | `test.csv` | Cleaned real phone photos, for the other half of the cards |
| Stress (#49) | `stress.csv` | 5 hard synthetic `phone-v2` copies of **every** card (1,975 images: 1,035 sv03.5 and 940 me01, `make_stress_set.py`), own seed, never trained on |

Each row is `path,card_id`, with the path relative to `data/card-ref/`. Photos are split by card, so a card's photos are never in both val and test. Stress images are never in train, and neither are real photos except those of listed training cards (see Real phone photos): `train_matcher.py` stops if a `train.csv` path is under `photos/`, `photos_clean/` or `stress/`, or is also listed in val, test or stress.

## Approval
- Approved by: TODO (instructor)
- Date: TODO
- What was approved: using TCGdex card data and images, downloaded locally and not redistributed, together with team phone photos of cards, for this course project.

## Counts
| Item | Count |
|---|---|
| Cards in the sets | 395 (sv03.5 207, me01 188) |
| Reference images (`reference/<card_id>.png`) | 395 |
| Skipped (`skipped.csv`) | 0 |
| Augmented images (`augmented/<card_id>/`, 20 per card, `phone-v2`) | 7,900 |
| Stress images (`stress/<card_id>/`, 5 per card) | 1,975 |

## Real phone photos
**Mega Evolution (MEG, `me01`).** 2026-11-30: **19 physical cards, 67 photos** from 2 people and 2 phones. E (`es`, `phone1`, 2268×4032): 30 photos of all 19 cards. EV (`ev`, `iphone16`, 720×1280): 37 photos of 18 cards. Every label was checked by eye against the reference image and the printed number. `check_photos.py` kept all 67. Byte-identical copies were left out before that (1 of E's, 10 of EV's), and 9 of EV's unique files had GPS data, which was removed without re-encoding before they went into `photos/`. The other 169 me01 cards have no photos, so their accuracy is still a synthetic-only estimate.

5 cards are used for training (all their photos, 21 in total, none in val or test): Chi-Yu 031, Corphish 033, Frosmoth 043, Raikou 048 and Xerneas 064. Left for val: 6 cards / 20 photos. Left for test: 8 cards / 26 photos. Two cards (Xerneas 064 and the Basic Fighting Energy) were photographed lying sideways by EV.

Four more photos, of the Basic Fighting Energy printed "MEE EN 006", aren't in `photos/` because that set (`mee`) isn't in the index. They were used as a check that an unknown card is rejected.

Limits: all cards are in plastic holders; flash glare in most of E's photos and some of EV's; a second card shows behind the front one in several of E's; the card is small in the frame in EV's, and some clothing shows at the edge. No Mega ex, full-art or illustration rare cards.

| Card id | Name | es / phone1 | ev / iphone16 | Split |
|---|---|---|---|---|
| me01-001 | Bulbasaur | 1 | 2 | test |
| me01-007 | Tangrowth | 1 | 2 | test |
| me01-019 | Vulpix | 1 | 2 | test |
| me01-023 | Litleo | 2 | 2 | test |
| me01-031 | Chi-Yu | 2 | 2 | train |
| me01-033 | Corphish | 2 | 2 | train |
| me01-043 | Frosmoth | 2 | 2 | train |
| me01-045 | Magnemite | 1 | 2 | test |
| me01-048 | Raikou | 1 | 3 | train |
| me01-055 | Kadabra | 3 | 2 | val |
| me01-059 | Kirlia | 1 | 2 | test |
| me01-061 | Shedinja | 2 | 2 | test |
| me01-064 | Xerneas | 3 | 2 | train |
| me01-080 | Marshadow | 2 | 2 | val |
| me01-083 | Naclstack | 1 | 2 | val |
| me01-084 | Garganacl | 2 | 0 | val |
| me01-096 | Tinkatink | 1 | 2 | val |
| me01-120 | Lt. Surge's Bargain | 1 | 2 | val |
| me01-129 | Surfing Beach | 1 | 2 | test |

**Still needed:** photos of any Mega ex, full-art or illustration rare card (for example `photos/me01-003/es_pixel7_001.jpg`), at least 3 per card by 2+ people on 2+ phones, one more photo of 084, and EV's photo of 084.

**Rob's photos (`rb`, `phone4`, 2026-12-02): the first new-phone test.** 51 photos from E's Desktop folder (copied; the originals are untouched), all new, with no GPS and no phone model in the files (924×2000 or 2000×924, probably reduced when shared). Labels were checked by eye against each card's name and printed number. 47 show 36 regular me01 cards (24 common, 20 uncommon, 3 rare), with **no special card**. The other 4 aren't indexed cards: an empty wall, Basic Fighting Energy (MEE 006) and two of Basic Fire Energy (MEE 002). Those 4 are not in `photos/`.

Scored once with **v0.4.1** (cropping when matching, 0.863):

| Rob's photos | Images | Right | Right and accepted | Wrong accepted |
|---|---|---|---|---|
| Card upright in the photo | 25 | 25 | **25** | 0 |
| Card lying sideways (landscape photo) | 22 | 17 | **17** | 0 |
| **All** | **47** | **42** | **42** | **0** |
| Not an indexed card (wall, 3 energy cards) | 4 | – | all 4 "unknown" (0.76–0.79) | 0 |

- **All 5 misses are sideways photos:** Chi-Yu 031, Steelix 093, Lopunny 108, Mega Signal 121 and Premium Power Pro 124. All were rejected, so no wrong card was shown.
- **Why:** the card finder chose the dark monitor corner (3 photos), only the art (1), or nothing (1). The whole photo is never tried turned upright. Turned 270°, the whole photo gives the right card above 0.863 for all 5 (0.869 to 0.926).
- **Possible fix, not built:** also try the whole photo turned both ways when it's landscape, and prefer a card-coloured region over a dark one. It would need fresh sideways photos to measure fairly, because these 5 showed the problem.

**White Flare (`sv10.5w`, Story #84), 2026-12-07: 48 cards, 97 photos.** From E's Desktop folder (copied; the originals are untouched), no GPS, no duplicates. E (`es`, `phone1`, 4032×2268): 19 photos of 19 cards. EV (`ev`, `iphone16`, 1450×2576, larger than EV's earlier 720×1280): 78 photos of all 48 cards. 23 common, 24 uncommon, 1 rare, no special card. Every label was checked by eye against the reference image; a model's suggestion was wrong only for Deerling (006). Two more photos of a plain Basic Psychic Energy aren't indexed cards and are not in `photos/`. None of these 48 cards is trained on in the `wf-20-photos` run.

**Scarlet & Violet 151.** First batch, collected 2026-11-11: **30 cards, 1 photo each** (photographer `es`, phone `phone1`, 2268×4032). The cards were chosen evenly across set 151 to cover every rarity (see the checklist in `Pictures\Poki card photo set`). The photos were taken from the print sheet on a monitor, at varied angles and with some cards partly cut off.

`check_photos.py` kept 30 and rejected 0. It split the photos by card into 15 val and 15 test (`photos.seed: 42`).

**Still short of the target:** at least 3 photos per card, by at least 2 people on at least 2 phones, preferably of physical or printed cards rather than a screen. Add new photos as `<initials>_<phone>_002.jpg` and so on, then re-run `check_photos.py`.

- Layout: `data/card-ref/photos/<card_id>/<initials>_<phone>_<nnn>.jpg`, for example `photos/sv03.5-025/es_pixel7_001.jpg`.
- `src/check_photos.py` rejects unknown card ids and bad names, strips EXIF/GPS, and drops corrupt, duplicate and too-small photos. It then splits the photos by card into `val` and `test`.
- Real photos are never used for training, with one exception (#73). The cards listed in both `photos.train_cards` (`dataset.yaml`) and `train_photo_cards` (`training.yaml`) have **all** their photos in `photos_clean/train/` and `train_photos.csv`, and none in val or test. `train_matcher.py` stops before training if any other photo gets in. E asked Claude to pick the cards and explain the choice (2026-11-30); the reasons are on #73.
- A model records the cards whose photos it trained on. `evaluate_matcher.py` refuses to score it on photos of those cards, and compares models on one CSV when `--model-dir` is repeated.

| Card id | Photos | Photographer / phone | Split |
|---|---|---|---|
| sv03.5-001 | 1 | es / phone1 | test |
| sv03.5-008 | 1 | es / phone1 | test |
| sv03.5-015 | 1 | es / phone1 | test |
| sv03.5-022 | 1 | es / phone1 | test |
| sv03.5-029 | 1 | es / phone1 | test |
| sv03.5-037 | 1 | es / phone1 | val |
| sv03.5-044 | 1 | es / phone1 | val |
| sv03.5-051 | 1 | es / phone1 | test |
| sv03.5-058 | 1 | es / phone1 | test |
| sv03.5-065 | 1 | es / phone1 | val |
| sv03.5-072 | 1 | es / phone1 | val |
| sv03.5-079 | 1 | es / phone1 | val |
| sv03.5-086 | 1 | es / phone1 | val |
| sv03.5-093 | 1 | es / phone1 | test |
| sv03.5-100 | 1 | es / phone1 | val |
| sv03.5-108 | 1 | es / phone1 | val |
| sv03.5-115 | 1 | es / phone1 | val |
| sv03.5-122 | 1 | es / phone1 | test |
| sv03.5-129 | 1 | es / phone1 | test |
| sv03.5-136 | 1 | es / phone1 | val |
| sv03.5-143 | 1 | es / phone1 | test |
| sv03.5-150 | 1 | es / phone1 | val |
| sv03.5-157 | 1 | es / phone1 | val |
| sv03.5-164 | 1 | es / phone1 | test |
| sv03.5-171 | 1 | es / phone1 | test |
| sv03.5-179 | 1 | es / phone1 | val |
| sv03.5-186 | 1 | es / phone1 | val |
| sv03.5-193 | 1 | es / phone1 | test |
| sv03.5-200 | 1 | es / phone1 | test |
| sv03.5-207 | 1 | es / phone1 | val |
## Seeds
- Augmentation: `augment.seed: 42` (each card's random stream comes from the seed and its card id). `augment.json` records the profile, copies per card and seed.
- Stress set: `stress.seed: 1049`, `stress.intensity: 1.25`. It must differ from `augment.seed`, and the stress random stream is kept apart even if it didn't.
- Photo split: `photos.seed: 42`, `photos.val_ratio: 0.5`.

## Manifest SHA-256
`manifest.csv`: `6d12d2b6cf6e08e8c2adc78d2ad44c27e107e6f1f12c035d9effe28f5179486f` (tcgdex-ref-v1, set 151 only: `0b160f36…ce999`).

## Copyright and use
Pokémon card images and text are © Nintendo / Creatures / GAME FREAK / The Pokémon Company. They are downloaded only for this CWEB 2116 course project. They are not committed to Git, are not redistributed and are not shared outside the team. TCGdex is a community project and is not affiliated with The Pokémon Company.

## Privacy
- Card images from TCGdex contain no personal data.
- Phone photos must show only the card. No people or faces, IDs or documents, screens, addresses, names, or hands with rings or tattoos.
- Every photo is reviewed by hand before it goes into `photos/`. A photo that breaks a rule is deleted, not cropped.
- `check_photos.py` removes all EXIF/GPS metadata, including location and phone details.
- Photos are never committed to Git or posted on issues.

## Known limitations
- Only two sets (395 cards): Scarlet & Violet 151 and Mega Evolution. Cards from any other set aren't known.
- 19 of the 188 me01 cards have real photos (67, two people, two phones), and 5 of those are training cards. The other 169 are synthetic-only estimates. The unknown threshold of v0.4.0 (0.863) was picked from sv03.5 photos alone.
- `data/card-ref/fresh/` holds 16 photos of 7 me01 cards (EV, iPhone) that only judged finished models. They are never trained on, tuned on or tested on again; see `FRESH_CHECK.md`.
- The matcher can crop to the card before matching (#77, `crop: true`). A crop can only add a look at the photo; the whole photo always counts too.
- 46 me01 photos of 14 cards are held out. One or two photos either way don't prove a difference between two models.
- TCGdex images are clean, flat scans. `phone-v2` (#49) adds tilt, rotation, glare, blur, motion blur, sensor noise, shadows, color casts, screen moiré, cards cut off by the frame edge, low-resolution resampling, lighting changes and plain backgrounds. It does not add sleeves, holo foil shine, fingers or real clutter, so accuracy on synthetic images (including the stress set) is an estimate. The real-photo test set is the honest number.
- Reverse holo and other print variants share one id and one image.
- Each card has a single reference image. Per-card classification won't scale to thousands of cards, so #18 should consider matching the nearest reference image instead.

## How to rebuild
```powershell
cd ml-object-classifier
python -m venv .venv; .\.venv\Scripts\python.exe -m pip install -r requirements-dataset.txt
.\.venv\Scripts\python.exe src\build_reference_set.py   # ~3 minutes cold, a few seconds from cache
.\.venv\Scripts\python.exe src\augment.py
.\.venv\Scripts\python.exe src\make_stress_set.py      # #49 stress set, every card
.\.venv\Scripts\python.exe src\check_photos.py          # after photos are added
.\.venv\Scripts\python.exe -m pytest tests
```

## Where the data lives
`ml-object-classifier/data/card-ref/` on each developer's machine. It is git-ignored through `data/`. To share it, run the scripts again instead of passing images around.
