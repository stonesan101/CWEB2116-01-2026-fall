# Dataset card: tcgdex-ref-v1 (Story #17)

Reference images of real Pokémon cards, labeled with their TCGdex card id, plus a real phone-photo set for measuring the model. Story #18 trains on this dataset.

Numbers below come from the run on 2026-11-02 (`data/card-ref/summary.json`). Re-run the scripts and update this file whenever the sets change.

## Source API
- TCGdex REST API, English: `https://api.tcgdex.net/v2/en` (free, no API key). The scripts read `CARD_API_BASE_URL` if it is set.
- Card fields used: id, name, set id and name, number (`localId`), rarity, image (`<image>/high.png`, 600×825 PNG).
- pokemontcg.io isn't used. It is deprecated, new keys are no longer issued, and existing keys stop working on 1 March 2027.

## Date pulled
2026-11-02 (`pulled_at` in `summary.json`). JSON responses are cached in `data/card-ref/.cache/`, so a re-run uses the same card data until that folder is deleted.

## Sets
| TCGdex set id | Name | Cards |
|---|---|---|
| sv03.5 | Scarlet & Violet 151 | 207 |

Add sets in `config/dataset.yaml` under `sets:`.

## Classes
One class per card: the label is the TCGdex card id (for example `sv03.5-025` is Pikachu), so set 151 gives 207 classes. The full list with names, numbers and rarities is in `manifest.csv`. The classes were chosen as every card in the sets listed above.

## Splits
| Split | File | Contents |
|---|---|---|
| Train | `train.csv` | 207 reference images + 4,140 `phone-v2` copies (20 per card) = 4,347 images (`augment.py`, #49). Before #49: 5 `phone-v1` copies per card, 1,242 images |
| Validation | `val.csv` | Cleaned real phone photos, for half the photographed cards (`check_photos.py`) |
| Test | `test.csv` | Cleaned real phone photos, for the other half of the cards |
| Stress (#49) | `stress.csv` | 5 hard synthetic `phone-v2` copies of **every** card (1,035 images, `make_stress_set.py`), own seed, never trained on |

Each row is `path,card_id`, with the path relative to `data/card-ref/`. Photos are split by card, so a card's photos are never in both val and test. Real photos and stress images are never in train: `train_matcher.py` stops if a `train.csv` path is under `photos/`, `photos_clean/` or `stress/`, or is also listed in val, test or stress.

## Approval
- Approved by: TODO (instructor)
- Date: TODO
- What was approved: using TCGdex card data and images, downloaded locally and not redistributed, together with team phone photos of cards, for this course project.

## Counts
| Item | Count |
|---|---|
| Cards in the sets | 207 |
| Reference images (`reference/<card_id>.png`) | 207 |
| Skipped (`skipped.csv`) | 0 |
| Augmented images (`augmented/<card_id>/`, 20 per card, `phone-v2`) | 4,140 |
| Stress images (`stress/<card_id>/`, 5 per card) | 1,035 |

## Real phone photos
First batch, collected 2026-11-11: **30 cards, 1 photo each** (photographer `es`, phone `phone1`, 2268×4032). The cards were chosen evenly across set 151 to cover every rarity (see the checklist in `Pictures\Poki card photo set`). The photos were taken from the print sheet on a monitor, at varied angles and with some cards partly cut off.

`check_photos.py` kept 30 and rejected 0. It split the photos by card into 15 val and 15 test (`photos.seed: 42`).

**Still short of the target:** at least 3 photos per card, by at least 2 people on at least 2 phones, preferably of physical or printed cards rather than a screen. Add new photos as `<initials>_<phone>_002.jpg` and so on, then re-run `check_photos.py`.

- Layout: `data/card-ref/photos/<card_id>/<initials>_<phone>_<nnn>.jpg`, for example `photos/sv03.5-025/es_pixel7_001.jpg`.
- `src/check_photos.py` rejects unknown card ids and bad names, strips EXIF/GPS, and drops corrupt, duplicate and too-small photos. It then splits the photos by card into `val` and `test`.
- Real photos are never used for training.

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
`manifest.csv`: `0b160f36bf61f2975f7e59b849feef3c31fc8fb348ee6e594d68ebcf7ddce999`. A second run gave the same hash.

## Copyright and use
Pokémon card images and text are © Nintendo / Creatures / GAME FREAK / The Pokémon Company. They are downloaded only for this CWEB 2116 course project. They are not committed to Git, are not redistributed and are not shared outside the team. TCGdex is a community project and is not affiliated with The Pokémon Company.

## Privacy
- Card images from TCGdex contain no personal data.
- Phone photos must show only the card. No people or faces, IDs or documents, screens, addresses, names, or hands with rings or tattoos.
- Every photo is reviewed by hand before it goes into `photos/`. A photo that breaks a rule is deleted, not cropped.
- `check_photos.py` removes all EXIF/GPS metadata, including location and phone details.
- Photos are never committed to Git or posted on issues.

## Known limitations
- Only one set (207 cards), so the model can only recognize cards from Scarlet & Violet 151.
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
