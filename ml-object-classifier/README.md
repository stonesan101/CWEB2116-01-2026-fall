# ML Object Classifier – Training Pipeline (baseline v0.1.0)

## Card reference dataset (Story #17)
Card data and images come from the TCGdex API (`api.tcgdex.net`, free, no key). Labels are TCGdex card ids
such as `sv03.5-025`. Images and photos stay in the git-ignored `data/card-ref/`; see `docs/DATASET.md`.

```powershell
python -m venv .venv; .\.venv\Scripts\python.exe -m pip install -r requirements-dataset.txt
.\.venv\Scripts\python.exe src\build_reference_set.py   # card data + one image per card -> manifest.csv
.\.venv\Scripts\python.exe src\augment.py               # phone-like copies of each card (profile: phone-v2, #49)
.\.venv\Scripts\python.exe src\make_stress_set.py      # #49: hard synthetic copies of every card, never trained on
.\.venv\Scripts\python.exe src\check_photos.py          # check, clean and val/test-split real phone photos
.\.venv\Scripts\python.exe -m pytest tests              # no network needed
```
Sets, seeds and paths are in `config/dataset.yaml`. `CARD_API_BASE_URL` overrides the API URL.

## Card matcher (Story #47)
Identifies a card by **matching**, not by a fixed classifier. A ResNet-18 backbone (ImageNet weights, fine-tuned on the
#17 training images) turns an image into an L2-normalised embedding. A photo gets the card whose reference/augmented
images are most similar. Below the validation-picked threshold, the answer is `unknown`. Adding a set means
rebuilding the #17 dataset and re-running this script, with no code changes.

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements.txt -r requirements-dataset.txt
$env:MODEL_ARTIFACT_DIR="C:\ml-artifacts\models"; $env:RESULTS_DIR="C:\ml-artifacts\results"
.\.venv\Scripts\python.exe src\train_matcher.py                       # config: card_matcher section of config/training.yaml
.\.venv\Scripts\python.exe src\predict_card.py --model-dir C:\ml-artifacts\models\card-matcher-v0.2.0 --image photo.jpg
```
Outputs in `<MODEL_ARTIFACT_DIR>/<version>/` are `backbone.pt`, `backbone.onnx`, `index.npy`, `labels.json` and
`matcher.json` (image size, threshold, normalisation). Results go to `<RESULTS_DIR>/<version>/training_results.json`.
The script refuses to overwrite an existing version unless `--overwrite` is passed.

**Training on the GPU (optional, #74).** `device: auto` uses an NVIDIA GPU when PyTorch can, otherwise the CPU. The
normal install is CPU-only and needs no change. For the CUDA build (about 3 GB, needs a recent NVIDIA driver), run
`.\setup.ps1 -Gpu`, but not while a training run is using the environment. `--device cpu` or `--device cuda` overrides
the config for one run. Models trained on either load on both.

**Interrupted runs (#74).** Progress is saved after every fine-tune pass in `<MODEL_ARTIFACT_DIR>/checkpoints/<version>/`
and removed when the model is saved. After a flat battery or a crash, run the same command again and it continues after
the last finished pass. On the CPU the result is exactly that of an uninterrupted run. If the settings or training images
have changed since, it stops and says which; put them back, or pass `--fresh` to start over.

**When the real phone photos arrive:** put them in `data/card-ref/photos/` and run `src\check_photos.py` (#17). Then
bump `model_version` and re-run `train_matcher.py`. It picks up `val.csv` / `test.csv` automatically, and the results
switch from `"eval_source": "synthetic"` to `"real_photos"`.

## Two sets: Mega Evolution (Story #73)
`config/dataset.yaml` lists `sv03.5` (Scarlet & Violet 151) and `me01` (Mega Evolution, printed "MEG EN"). Results are
also given per set (`*_by_set`), with the images matched to a card from the other set (`*_cross_set_*`) and the cards
whose name is in both sets (`*_same_name_cards`). `eval_source_by_set` says which sets have real photos.

### Completion report: card-matcher-v0.4.0 (2026-11-30), Mega Evolution added
| | v0.3.0, sv03.5 | **v0.4.0, sv03.5** | **v0.4.0, me01** |
|---|---|---|---|
| Real photos, val / test top-1 | 15/15 / 15/15 | **15/15 / 15/15** | **19/19 / 11/11** (added after training, see below) |
| Stress images | 1,035 | 1,035 (the same files) | 940 |
| Stress top-1 / top-5 | 0.999 / 1.000 | **0.999 / 1.000** | **1.000 / 1.000** (synthetic-only) |
| Stress: right card but "unknown" | 0.29% | 0.48% (5 images, was 3) | 0.21% (2 images) |
| Stress: wrong card accepted | 0.0% | **0.0%** | **0.0%** |
| Cards below 100% on the stress set | Snorlax `sv03.5-143`, 4/5 | Nidoran♀ `sv03.5-029`, 4/5, once taken for `sv03.5-030` (rejected) | none |

Cross-set confusions: **0 of 1,975** stress images were matched to a card from the other set, so none were accepted and
there are no confused pairs. All 16 names found in both sets (Bulbasaur, Ivysaur, Exeggcute, Exeggutor, Tangela, Vulpix,
Magnemite, Magneton, Abra, Kadabra, Sandshrew, Sandslash, Onix, Spearow, Fearow, Switch) score 100% on every card.

| Field | Value |
|---|---|
| Dataset | tcgdex-ref-v2, sv03.5 207 + me01 188 = 395 cards, 0 skipped (manifest `6d12d2b6…9486f`) |
| Training images | 8,295 (395 reference + 7,900 phone-v2, seed 42); stress 1,975 (seed 1049, intensity 1.25) |
| Model | ResNet-18, ImageNet weights, fine-tuned 8 epochs (last epoch loss 0.047, accuracy 0.997) |
| Unknown threshold | 0.863 (val margin, 15 sv03.5 photos) |
| Run time | 4,455 s on the clock, CPU (Ryzen 7 7840HS). The laptop slept for about 28 minutes of that (lid closed), so about 47 minutes awake |
| Peak memory | 3,538 MB (of 32 GB) |
| Model SHA-256 | `00202a57…e0c57` |
| Location | `C:\ml-artifacts\models\card-matcher-v0.4.0\`, results in `C:\ml-artifacts\results\card-matcher-v0.4.0\` |
| Known limitations | 169 of the 188 me01 cards are still a **synthetic-only** estimate; the other 19 have 30 photos from one person and phone (see `docs/DATASET.md`). The threshold was picked without any me01 photo. The stress copies come from the same generator and source images as the training copies, so they say little about holo shine or sleeves. The set code in the corner can't be read at 224×224: a reprint with the same art from a set that isn't indexed can be accepted as the wrong card. |

### First real Mega Evolution photos (2026-11-30), scored with v0.4.0 as it is
30 photos of 19 physical cards, never trained on. `training_results.json` of v0.4.0 still says `synthetic` for me01,
because the photos came after that run.

| me01 photos | Right card | Right card but "unknown" | Wrong card accepted |
|---|---|---|---|
| val (10 cards, 19 photos) | 19/19 | 1 (Marshadow 080, score 0.846) | 0 |
| test (9 cards, 11 photos) | 11/11 | 1 (Shedinja 061, score 0.804) | 0 |
| **All** | **30/30** | **2** (both in flash glare) | **0** |

The sv03.5 photos are unchanged: 15/15 and 15/15, none unknown. Basic Fighting Energy (not in the index), 2 photos: both
"unknown" (0.707 and 0.761).

**Threshold kept at 0.863.** The margin rule on the 34 val photos of both sets would give 0.824. Measured with v0.4.0:

| | 0.863 (kept) | 0.824 |
|---|---|---|
| me01 val / test photos shown as "unknown" | 1 of 19 / 1 of 11 | 0 of 19 / 1 of 11 |
| Stress: right card but "unknown" | 7 of 1,975 | 1 of 1,975 |
| Stress: wrong card accepted | 0 | 1 (Nidoran♀ as `sv03.5-030`) |
| Stress, the photo's own card taken out of the index: another card accepted | 0 | 12 of 1,975 (0.6%) |

A retake costs less than showing the wrong card, and 0.824 rescues no test photo, so it isn't worth it on this data.
Note that re-running `train_matcher.py` now would pick a threshold from both sets' val photos.

## Cropping to the card and tuning (Story #77)
`src/card_crop.py` finds the card in a photo (Pillow and NumPy only). With `crop: true` the matcher looks at the whole photo
**and** the card cut out of it, and the better score counts. A card lying sideways is tried turned both ways, and when no
card is found the middle 80% is the second look. Training photos, evaluation and `POST /identify` use the same code.
`matcher.json` records the setting; models made before this story don't crop. `evaluate_matcher.py --crop` / `--no-crop`
overrides it. `src/sweep_matcher.py` trains the runs in `config/sweep.yaml`, scored on val and stress only:

```powershell
.\.venv\Scripts\python.exe src\sweep_matcher.py
.\.venv\Scripts\python.exe src\sweep_matcher.py --promote base card-matcher-v0.6.0
```

### Completion report: card-matcher-v0.6.0 (2026-12-01): cropping helps a lot, tuning doesn't
All runs with cropping, the same data, seed 42 and RTX A1000. No run accepts a wrong card on val or stress. "Own card
removed" counts stress images (of 1,975) where another card is accepted once the image's own card is taken out of the index.

| Run | Change | Threshold | Val right and accepted | Val margin | Stress right | Stress accepted | Own card removed | Minutes |
|---|---|---|---|---|---|---|---|---|
| base | 8 epochs, lr 0.0001, random crops from 60%, 224 px | 0.875 | 35/35 | 0.214 | 1,975 | 1,968 | 1 | 8.9 |
| small-cards | random crops from 30% | 0.897 | 35/35 | 0.190 | 1,975 | 1,964 | 1 | 10.2 |
| photo-weight-5 | the 21 real training photos shown 5 times | 0.864 | 35/35 | 0.210 | 1,975 | 1,971 | 2 | 8.5 |
| lr-low | lr 0.00005, 12 epochs | 0.859 | 35/35 | 0.216 | 1,975 | 1,970 | 3 | 12.0 |
| lr-high | lr 0.0003 | 0.915 | 33/35 | 0.130 | 1,972 | 1,918 | 6 | 8.0 |
| big-image | 288 px, random crops from 40% | 0.882 | 35/35 | 0.197 | 1,975 | 1,973 | 3 | 11.6 |
| (v0.4.0, no crop) | | 0.863 | 28/35 | 0.178 | 1,974 | 1,967 | 0 | |
| (v0.4.0, crop) | | 0.863 | **35/35** | 0.203 | 1,974 | 1,972 | 1 | |
| (v0.5.0, crop) | 1 wrong card accepted on stress | 0.825 | 35/35 | 0.214 | 1,974 | 1,974 | 12 | |

**Chosen: `base`**, promoted unchanged to `card-matcher-v0.6.0`. The rule was most right-and-accepted on val, then on stress,
with no wrong card accepted and no more "own card removed" than v0.4.0 with cropping (1). The script's limit was first 0,
stricter than the story's criterion 7, and chose nothing. It was set to 1 after the runs and before any test photo was
scored. `base` and `small-cards` pass that limit. `big-image` accepts the most stress images but has 3 there.

**Test photos (41: 26 me01, 15 sv03.5), scored once for v0.6.0.** These photos were already used to compare v0.4.0 with
v0.5.0, and EV's were in the #73 crop diagnostic that led to this story, so these numbers are optimistic:

| | Right | Right and accepted | Wrong accepted | Margin | Own card removed |
|---|---|---|---|---|---|
| v0.4.0 as released (no crop) | 41 | 30 | 0 | 0.191 | 0 |
| **v0.4.0 with cropping** | 41 | **40** | 0 | 0.218 | 0 |
| v0.5.0 with cropping | 41 | 41 | 0 | 0.230 | 0 |
| v0.6.0 | 41 | 39 | 0 | 0.220 | 0 |

- EV's test photos go from 6 to 16 of 16 accepted with v0.4.0. The only photo it still misses is E's Shedinja es_002 (0.856).
  v0.6.0 misses both of E's Shedinja photos (0.873 and 0.866 against its 0.875 cut-off).
- v0.5.0 with cropping accepts every test photo, but accepts a wrong card on stress and 12 unindexed ones.
- The 4 Basic Fighting Energy photos are "unknown" in all four.
- **The three models with cropping are about tied.** The rows above use each model's own cut-off. At the same 0.863 the
  test photos accepted are 40 (v0.4.0), 41 (v0.5.0) and 41 (v0.6.0) of 41; at 0.875 they are 39, 40 and 39. No model trained
  on a val or test photo, but the crop was designed while scoring only v0.4.0, so it may suit that model slightly. Cropping
  is the one clear gain; new photos would be needed to rank the models.
- **Fresh photos (2026-12-01, rules fixed beforehand, 16 photos of 7 cards, [docs/FRESH_CHECK.md](docs/FRESH_CHECK.md)):**
  right and accepted 8 without cropping, **15 with v0.4.1**, 14 v0.5.0 and 12 v0.6.0 at the same 0.863; no wrong card
  accepted.
- **Decision (criterion 9): v0.6.0 is not better on stress or test, so it isn't the demo model.** The demo uses
  **`card-matcher-v0.4.1`**: v0.4.0's exact weights, index and 0.863 cut-off with `crop: true`, the "v0.4.0 with cropping" row.
  Made with `src/copy_model.py --source card-matcher-v0.4.0 --version card-matcher-v0.4.1 --crop`; v0.4.0 is untouched.

| Field | Value |
|---|---|
| Model SHA-256, v0.6.0 | see `training_results.json` (`promoted_from: sweep-story77-base`); ONNX wasn't exported for it |
| Device | NVIDIA RTX A1000 6 GB, torch 2.15.0+cu132 |
| Interruption | The laptop slept during run 2, after its last epoch; the saved epochs were used and nothing was retrained |
| Known limitations | 35 val photos are too few to separate these settings (all but `lr-high` accept all 35). 14 held-out me01 cards, two phones, plastic holders. Cards turned upside down, and a card on a busy background, aren't covered |

### Completion report: card-matcher-v0.5.0 (2026-11-30), trained on the photos of 5 cards: not recommended
Same data, seed, epochs and synthetic images as v0.4.0, plus 21 real photos (both phones) of Chi-Yu 031, Corphish 033,
Frosmoth 043, Raikou 048 and Xerneas 064. Scored on the same held-out photos (14 me01 cards, 46 photos; 30 sv03.5 photos)
and the same stress set. **v0.4.0 stays the demo model.**

| At each model's own cut-off | v0.4.0 (0.863) | v0.5.0 (0.825) |
|---|---|---|
| me01 val (20): right / right and accepted / wrong accepted | 18 / 13 / 0 | 18 / 16 / **1** |
| me01 test (26): right / right and accepted / wrong accepted | **26** / 15 / 0 | 24 / **20** / 0 |
| sv03.5 val and test (15 + 15): right and accepted | 15 + 15 | 15 + 15 |
| Stress (1,975): right / "unknown" / wrong accepted | 1,974 / 7 / 0 | 1,974 / 1 / **1** |

At the **same** cut-off, the models accept about the same number of photos, so the gain comes from the cut-off, not from
the training photos:

| me01, right and accepted (wrong accepted) | v0.4.0 | v0.5.0 |
|---|---|---|
| cut-off 0.863: val (20) / test (26) | 13 (0) / 15 (0) | 14 (**1**) / 16 (0) |
| cut-off 0.825: val (20) / test (26) | 16 (1) / **21** (0) | 16 (1) / 20 (0) |
| Average score of the right card, val / test | 0.840 / 0.872 | 0.846 / 0.877 |

- **New errors in v0.5.0:** two test photos that v0.4.0 got right, one Kirlia taken for Xerneas 064 (a training card) at
  0.810 and one Shedinja taken for Alakazam 056 at 0.739. Both were rejected. One wrong card is accepted in val: Lt. Surge's
  Bargain as Daisy's Help `sv03.5-158`, at 0.879 (v0.4.0 scores it 0.842, also wrong, and rejects it).
- **Marshadow and Shedinja** ("unknown" in v0.4.0): Marshadow's es_002 is accepted now (0.846 → 0.900), but both EV photos of
  Marshadow are lower (0.756 → 0.717, 0.836 → 0.803). Shedinja's es_002 goes from 0.804 to 0.849 (accepted at 0.825), one
  EV photo improves (0.771 → 0.793) and the other becomes wrong.
- Its cut-off uses the percentile rule, because one wrong val match scores above some right ones.
- Own card taken out of the index on the stress set: 9 of 1,975 images accepted as another card at 0.825 (v0.4.0: 0 at 0.863,
  10 at 0.825).
- Both models call all 4 Basic Fighting Energy photos "unknown".

**What would help more: cropping to the card.** The matcher shrinks the whole photo to 224×224, so a small card loses its
detail. EV's 26 held-out photos, cropped to the middle of the frame (a diagnostic on val and test, nothing shipped), at each
model's own cut-off, right and accepted (wrong accepted):

| Middle of the photo used | v0.4.0 (0.863) | v0.5.0 (0.825) |
|---|---|---|
| 100% (as now) | 10 (0) | 16 (1) |
| 80% | 19 (0) | 26 (0) |
| 65% | 24 (0) | 26 (0) |
| 50% | 24 (0) | 26 (0) |

Sideways photos: EV's two sideways Xerneas photos match the wrong card in v0.4.0 (rejected). Turned upright they match at
0.804 and 0.839. Xerneas is a training card, so v0.5.0 can't be tested on them.

| Field | Value |
|---|---|
| Training images | 8,316 (v0.4.0's 8,295 + 21 real photos), 8 epochs, seed 42 |
| Run time / Peak memory | 3,105 s, CPU (8 threads) / 3,496 MB |
| Model SHA-256 | `ec595067…9cf3c1` |
| Location | `C:/ml-artifacts/models/card-matcher-v0.5.0/`, results in `C:/ml-artifacts/results/card-matcher-v0.5.0/` |
| Known limitations | 46 held-out me01 photos, all in plastic holders, from two phones. Differences of one or two photos aren't proof. The test photos have now been looked at to compare models, so a later choice should use new photos. |

## More copies of the special Mega Evolution cards (Story #78)
`augment.extra_variants` in `config/dataset.yaml` gives chosen rarities more `phone-v2` copies, only in the sets of
`extra_variants_sets` (set 151 uses the same rarity names). The 66 special me01 cards (Mega ex, illustration rares, ultra
rares, special illustration rares, Mega Hyper Rares) get 60 copies instead of 20: 2,640 more images, 10,935 in all. Every
other card's copies, and the stress set, are byte-identical to before.

### Completion report: card-matcher-v0.7.0 (2026-12-02): no better, one extra wrong card, v0.4.1 stays
v0.7.0 is v0.4.0's training (8 epochs, lr 0.0001, 224 px, seed 42, no card cropping, no real photos) plus the extra
copies, trained on aidev's RTX 3080 in 201 s. `card-matcher-v0.7.1` is the same model cropping when matching
(`copy_model.py`). The comparison rules were committed first ([docs/V07_CHECK.md](docs/V07_CHECK.md)): every real
photo as a test photo, cut-off 0.863. On all 113 real photos v0.4.1 and v0.7.1 both accept 111, with no wrong card. On
the stress set, synthetic like the training copies, v0.7.1 gets all 330 special-card images right and accepted (v0.4.1:
329), but on the other cards it accepts one wrong card (Nidoran♀ as Snom, 0.864), which v0.4.1 doesn't. By the rule
agreed with E (no regression, no extra wrong cards), **v0.4.1 stays the demo model**. No real photo of a special card
exists, so the stress numbers say little about real special cards.

## White Flare and cards never trained on (Story #84)
`config/dataset.yaml` adds White Flare (`sv10.5w`, 173 cards; dataset `tcgdex-ref-v3`, 568 cards). Every card is in the
index, but `trained_subset` picks which cards of one set the backbone is fine-tuned on: a seeded share (`fraction`, 0 to 1),
spread across rarities, never one listed in `keep_out` (e.g. cards photographed for testing). The picked and never-trained
cards are saved in `matcher.json`, and the results give `*_by_training` (trained / never_trained) next to `*_by_set`.
`config/sweep84.yaml` (on aidev) trains three times on v0.4.0's recipe (20 copies per card, 8 epochs, ResNet-18), with 0,
35 (20%) and all 173 White Flare cards, scored like v0.4.1 (cropping when matching, cut-off 0.863). The images of the
old cards are byte-identical to `data/card-ref`.

### Results (2026-12-07): cards never trained on are recognised just as well
| Run | WF cards trained | Min | WF never trained, right / accepted | WF trained, right / accepted | 151 + MEG stress, accepted | Wrong card accepted (stress) | Own card removed (WF / other) | Real photos (151 + MEG), accepted |
|---|---|---|---|---|---|---|---|---|
| wf-0 | 0 | 2.7 | 865 / 864 of 865 | – | 1972/1975 | 0 | 59 / 33 | 94/97 |
| wf-20 | 35 | 2.8 | 690 / 688 of 690 | 175 / 175 of 175 | 1971/1975 | 2 (151 cards 083, 116) | 37 / 45 | 91/97 |
| wf-100 | 173 | 3.6 | – | 865 / 863 of 865 | 1972/1975 | 0 | 0 / 2 | 92/97 |

- **The matcher recognises White Flare cards it never trained on.** With no White Flare training at all, every one of the
  865 stress images matched its own card and 864 were accepted, the same as training on all 173 (863).
- **What training buys is a safety margin.** "Own card removed" counts the images that would be accepted as another card
  if their own card were missing (e.g. a card from a set we don't have). Untrained White Flare cards have 59 of those,
  trained ones none. Training on 35 cards halves it, and was the only run that accepted a wrong card (2 of 2,840).
- **Known limitations.** Stress images are synthetic copies, which have flattered every model so far; see the real
  photos below. Differences of 1 to 3 are noise. No model is promoted; v0.4.1 stays the demo model.

### Real White Flare photos (2026-12-07)
97 photos of 48 White Flare cards (23 common, 24 uncommon, 1 rare) by E (`es`, `phone1`, 19) and EV (`ev`, `iphone16`,
78), labels checked by eye; see `docs/DATASET.md`. `wf-20-photos` is `wf-20` with all 48 cards in `keep_out`, so none
of them is trained on. Scored on the cleaned photos (val and test together), cropping, cut-off 0.863.

| Run | Photographed cards trained | Right | Accepted | Wrong card accepted | Stress: wrong accepted / own card removed |
|---|---|---|---|---|---|
| wf-0 | 0 of 48 | 95/97 | 88/97 | 0 | 0 / 92 |
| wf-20 | 8 of 48 | 96/97 | 92/97 | 0 | 2 / 82 |
| **wf-20-photos** | **0 of 48** | **96/97** | **92/97** | **0** | 1 / 62 |
| wf-100 | 48 of 48 | 97/97 | 96/97 | 0 | 0 / 2 |

- **Real photos agree: cards never trained on are recognised.** With none of the 48 cards trained on, 96 of 97 photos
  matched the right card and none was answered wrongly. Training on every card gets 97/97.
- **Training mostly adds confidence.** The photos the cards-never-trained runs miss are below the cut-off ("unknown"),
  not wrong: 92 answered against 96 with all cards trained. Training on 35 other White Flare cards (wf-20-photos)
  answered 4 more than no White Flare training (wf-0).
- **The one hard card is Deerling (006)**, plain and reverse holo. Without training it is closest to the Ferroseed
  illustration rare (148), below the cut-off; trained, it is right.
- Two more photos show a plain Basic Psychic Energy, which isn't an indexed card; they were left out.


## Networks, fingerprint size and epochs (Story #79)
`embed_dim` adds a projection layer after the backbone (a smaller fingerprint); `architecture` can be resnet18, resnet34 or
resnet50. `config/sweep79.yaml` ran one change at a time with `sweep_matcher.py`, on aidev.
Result: no change beats v0.4.0's training, so v0.4.1 stays. The choice was made on real photos already looked at,
which makes any winner optimistic.

Each run is v0.4.0's training (`data/card-ref-v04`: v0.4.0's exact `train.csv`, 20 copies per card, no real photos,
no card cropping in training, learning rate 0.0001, 8 epochs, ResNet-18) with one change, trained on aidev's RTX 3080.
All runs are scored like v0.4.1: cropping when matching, cut-off 0.863. "Right and accepted" counts are shown; the real
photos are all 151 (val, test and the 16 of #77's check), including the 38 added on 2026-12-02.

| Run | Change | Min | set 151 | MEG es | MEG ev | MEG ev (#77 check) | **All real** | Stress special | Stress other | Wrong accepted (real / stress) | Own card removed (real / stress) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| v0.4.1 | v0.4.1 (v0.4.0, trained on the laptop CPU) | – | 30/30 | 59/60 | 42/45 | 15/16 | 146/151 | 329/330 | 1643/1645 | 0 / 0 | 0 / 1 |
| base | v0.4.0's training again, on the 3080 | 2.6 | 30/30 | 59/60 | 43/45 | 15/16 | 147/151 | 329/330 | 1642/1645 | 0 / 0 | 0 / 0 |
| epochs-12 | 12 epochs | 3.4 | 30/30 | 60/60 | 42/45 | 13/16 | 145/151 | 330/330 | 1641/1645 | 0 / 0 | 0 / 0 |
| epochs-16 | 16 epochs | 4.3 | 30/30 | 58/60 | 39/45 | 15/16 | 142/151 | 330/330 | 1642/1645 | 0 / 0 | 0 / 1 |
| epochs-20 | 20 epochs | 5.4 | 30/30 | 57/60 | 40/45 | 15/16 | 142/151 | 330/330 | 1642/1645 | 1 / 0 | 1 / 1 |
| resnet34 | ResNet-34 | 3.3 | 30/30 | 58/60 | 41/45 | 13/16 | 142/151 | 329/330 | 1643/1645 | 0 / 0 | 2 / 1 |
| resnet50 | ResNet-50 | 4.3 | 30/30 | 58/60 | 40/45 | 12/16 | 140/151 | 327/330 | 1640/1645 | 0 / 0 | 0 / 1 |
| fp-256 | fingerprint 256 | 2.5 | 30/30 | 60/60 | 42/45 | 13/16 | 145/151 | 330/330 | 1642/1645 | 0 / 0 | 1 / 3 |
| fp-128 | fingerprint 128 | 2.5 | 30/30 | 57/60 | 40/45 | 13/16 | 140/151 | 329/330 | 1639/1645 | 0 / 0 | 2 / 2 |
| resnet50-fp-256 | ResNet-50, fingerprint 256 | 4.3 | 30/30 | 59/60 | 42/45 | 13/16 | 144/151 | 330/330 | 1642/1645 | 1 / 0 | 17 / 74 |

- **No change beats v0.4.0's training.** The best run is `base`, v0.4.0's own recipe retrained on the 3080: 147/151 against
  v0.4.1's 146, with no wrong card and no unindexed card accepted. One photo is the difference between two training runs
  of the same recipe, not an improvement, so I didn't make it v0.8.0, and **v0.4.1 stays the demo model**.
- **More epochs at the same learning rate:** 12 epochs about the same (145), 16 and 20 worse (142, 142). 20 epochs
  accepts one wrong card on a real photo (Steelix 093 as Dialga 095 at 0.891).
- **Bigger networks:** ResNet-34 142, ResNet-50 140. Both are slower and no better.
- **Smaller fingerprint:** 256 about the same (145, with 1 more unindexed card accepted), 128 worse (140). ResNet-50 with
  256 accepts a wrong card on a real photo and **74 stress images with their own card taken out of the index** (v0.4.1: 1).
  It would often name a card we don't have.
- The photos every run struggles with are EV's small, glary ones: Nincada 016 (1), Greavard 065 (101), Steelix 093 (2)
  and Shedinja 061.
- **Optimistic:** choosing on photos that have been looked at before (most of them more than once) makes the winner look
  better than it is. Here the winner is v0.4.0's own recipe, so that matters little.
- Run times: 2.5 to 5.4 minutes each, 33 minutes for all nine.

### A new phone: Rob's photos (2026-12-02)
v0.4.1 on 47 photos of 36 cards from a third person and phone: **42 right and accepted, 0 wrong accepted**. All 25 upright
photos pass; the 5 misses are all photos with the card lying sideways (details in `docs/DATASET.md`).

## Training on the classroom GPU server (aidev)
`aidev` (10.254.26.101, user `student`, Ubuntu, RTX 3080 10 GB) trains about 3× faster than the laptop: 163 s against
536 s for the v0.6.0 settings. Everything lives in `~/eric/poki`: `.venv` (PyTorch 2.15.0+cu132), `code/ml-object-classifier`
with `data/card-ref`, `artifacts/` and `logs/`. Log in with an SSH key (`ssh-keygen`, then add the public key to
`~/.ssh/authorized_keys` on aidev). The server has no `python3-venv` package, so the venv was made with `--without-pip`
and pip added from its PyPI wheel.

```powershell
# Copy the code and data after changes (from ml-object-classifier on the laptop; photos/ and .cache aren't needed)
git archive --format=tar HEAD | ssh student@10.254.26.101 "tar -x -C ~/eric/poki/code/ml-object-classifier"
tar -cf - --exclude=data/card-ref/photos --exclude=data/card-ref/.cache data/card-ref | ssh student@10.254.26.101 "cd ~/eric/poki/code/ml-object-classifier && tar -xf -"
# Train in the background (keeps running when the laptop sleeps), then follow the log
ssh student@10.254.26.101 "cd ~/eric/poki/code/ml-object-classifier && MODEL_ARTIFACT_DIR=~/eric/poki/artifacts/models RESULTS_DIR=~/eric/poki/artifacts/results nohup ../../.venv/bin/python src/train_matcher.py > ~/eric/poki/logs/train.log 2>&1 &"
ssh student@10.254.26.101 "tail -5 ~/eric/poki/logs/train.log"
# Bring a finished model back for the demo
scp -r student@10.254.26.101:eric/poki/artifacts/models/<version> C:\ml-artifacts\models```
Tests there need a scratch folder outside `/tmp`, which is small and has a quota:
`mkdir -p ~/eric/poki/tmp && ../../.venv/bin/python -m pytest tests --basetemp ~/eric/poki/tmp/pytest`, then delete it. The
Git check fails there because the copy isn't a Git checkout.

## Recognising every card (Story #49)
Real photos only cover the cards someone photographed. `augment.py` now has a `phone-v2` profile (cut-off edges, motion
blur, sensor noise, shadows, warm/cool casts, screen moiré, low-res resampling) and makes 20 copies per card.
`make_stress_set.py` writes 5 harder copies of **every** card with their own seed (`stress.csv`). `train_matcher.py`
scores them per card, and `evaluate_matcher.py` scores any saved model on any split without retraining:

```powershell
.\.venv\Scripts\python.exe src\evaluate_matcher.py --model-dir C:\ml-artifacts\models\card-matcher-v0.2.1 --csv data\card-ref\stress.csv
```
On Windows, set `$env:PYTHONIOENCODING="utf-8"` before `train_matcher.py` when its output is redirected to a file.
Otherwise torch's ONNX exporter can't print its emoji and the ONNX export is skipped (the PyTorch model still saves).

### Completion report: card-matcher-v0.3.0 (2026-11-16), phone-v2 training copies
| | v0.2.1 pretrained only | v0.2.1 (phone-v1, 5 copies) | **v0.3.0 (phone-v2, 20 copies)** |
|---|---|---|---|
| Real photos, val top-1 (15 cards) | 0.800 | 1.000 | **1.000** |
| Real photos, test top-1 (15 cards) | 0.667 | 1.000 | **1.000** |
| Stress set top-1 / top-5 (207 cards × 5) | 0.401 / 0.647 | 0.974 / 0.995 | **0.999 / 1.000** |
| Stress: right card but "unknown" | 3.4% | 28.7% | **0.3%** |
| Stress: wrong card accepted | 53.3% | 0.0% | **0.0%** |
| Cards below 100% on the stress set | 196 | 23 | **1** (Snorlax `sv03.5-143`, 4/5, once taken for `sv03.5-153`) |
| Unknown threshold (val margin) | n/a | 0.879 | 0.854 |

| Field | Value |
|---|---|
| Dataset | tcgdex-ref-v1, set sv03.5, 207 cards (manifest `0b160f36…ce999`) |
| Training images | 4,347 (207 reference + 4,140 phone-v2, seed 42); stress 1,035 (seed 1049, intensity 1.25) |
| Model | ResNet-18, ImageNet weights, fine-tuned 8 epochs (last epoch loss 0.050, accuracy 0.998), CPU, 1,837 s |
| Model SHA-256 | `a4c7fc2c…c6aef` |
| Known limitations | The stress set is synthetic, so 99.9% is an estimate for the 177 unphotographed cards, not a measured real-world number. The 30 real photos are from one person and phone, taken of a monitor. Thresholds are picked from 15 val photos. |

### Completion report: card-matcher-v0.2.1 (2026-11-11), the first real photos
| Field | Value |
|---|---|
| Dataset | tcgdex-ref-v1, set sv03.5, 207 cards (manifest `0b160f36…ce999`) |
| Eval source | **real_photos**: 30 cards, 1 phone photo each, split by card into 15 val and 15 test (see `docs/DATASET.md`) |
| Images | 1,242 train (207 reference + 1,035 augmented), 15 val, 15 test |
| Backbone | resnet18, ImageNet weights, fine-tuned 8 epochs (lr 1e-4), image size 224, seed 42 |
| Val top-1 / top-5 | 1.000 / 1.000, i.e. 15/15 (without fine-tuning: 0.800 / 0.867) |
| Test top-1 / top-5 | 1.000 / 1.000, i.e. 15/15 (without fine-tuning: 0.667 / 0.800) |
| Unknown threshold | 0.8788, halfway between the lowest correct val score (0.92) and the highest wrong-card score (0.84). No correct test photo fell below it. |
| Run time | 440 s, CPU |
| Model SHA-256 | `7593e13d783ff5ea7cc7ffc5a1a7e2102b5705054aaa80d4501f1914cc0c2bce` |
| Location | `C:\ml-artifacts\models\card-matcher-v0.2.1\`, results in `C:\ml-artifacts\results\card-matcher-v0.2.1\` |
| Known limitations | Only 15 test photos, all by one person on one phone, and taken of a monitor rather than physical cards, so 15/15 carries wide error bars. The model only knows set 151. The threshold was tuned on 15 photos. Collect 3+ photos per card from 2+ people and phones, then re-run as v0.2.2. |

v0.2.1 first used a 5th-percentile threshold (0.928), which returned "unknown" for 8 of the 30 correct matches. The margin
rule replaced it before the numbers above were recorded.

### Completion report: card-matcher-v0.2.0 (2026-11-03)
| Field | Value |
|---|---|
| Dataset | tcgdex-ref-v1, set sv03.5, 207 cards (manifest `0b160f36…ce999`) |
| Eval source | **synthetic**: no phone photos yet, so 1 held-out augmented image per card for val and 1 for test |
| Images | 828 train, 207 val, 207 test |
| Backbone | resnet18, ImageNet weights, fine-tuned 8 epochs (lr 1e-4), image size 224, seed 42 |
| Fine-tune accuracy | 0.0097 → 0.9976 over 8 epochs (loss 5.41 → 0.85) |
| Val top-1 / top-5 | 1.000 / 1.000 (without fine-tuning: 0.556 / 0.749) |
| Test top-1 / top-5 | 1.000 / 1.000 (without fine-tuning: 0.493 / 0.720) |
| Unknown threshold | 0.8878 (5th percentile of correct validation scores) |
| Run time | 280 s, CPU |
| Model SHA-256 | `77bf8d6210ae244469c7428aff283bb038e23aca352a3aaa9ee284643fe9148c` |
| Location | `C:\ml-artifacts\models\card-matcher-v0.2.0\`, results in `C:\ml-artifacts\results\card-matcher-v0.2.0\` |
| Known limitations | The synthetic val/test images come from the same augmenter as training, so 100% is an upper bound, not real-world accuracy. Re-run with real photos for the real number. One set only. |

Trains an image classifier (ResNet, PyTorch) on a custom dataset so the app can identify scanned objects.

## Setup
```bash
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
```

## Dataset layout
```
data/train/<class_name>/*.jpg
data/val/<class_name>/*.jpg      # same class folders as train
```
Data stays in approved storage and is git-ignored. Set `dataset_version` in `config/training.yaml`.

## Run
Windows one-liner: `.\setup.ps1 -Train` (creates venv, installs deps, trains).

```bash
python src/dataset.py --config config/training.yaml    # optional: inspect dataset quality
python src/train.py   --config config/training.yaml    # train + validate + save + document
python src/predict.py --model models/object-classifier-v0.1.0/model.pt --image sample.jpg
```
No source edits needed – everything is driven by `config/training.yaml`.

## Outputs
| Artifact | Path |
|---|---|
| Model | `models/object-classifier-v0.1.0/model.pt` (+ `model.onnx` if enabled) |
| Results | `results/object-classifier-v0.1.0/training_results.json` |

Results JSON: model version, dataset version + content hash, timestamp, classes, epochs, batch size,
learning rate, training/validation loss, validation accuracy, per-class metrics, confusion matrix,
per-epoch history, model path, model SHA-256.

**Versioning:** `model_version` in the config (`object-classifier-v0.1.0`). The script refuses to overwrite an
existing version – bump the config (v0.1.1, v0.2.0 …) for each new run, or pass `--overwrite` deliberately.
The saved checkpoint is the best-validation-accuracy epoch.

## Security
- No credentials anywhere in code/config; nothing in the pipeline requires any.
- Point artifacts at the approved secured store via env vars: `MODEL_ARTIFACT_DIR`, `RESULTS_DIR`.
- Artifact dirs are created `0700`, files `0600`; model SHA-256 recorded for integrity checks.
- Models load with `torch.load(..., weights_only=True)` (no arbitrary pickle execution).
- Logs contain counts and relative file paths only – no image content or sensitive data.
- `.gitignore` excludes data, models, results, `.env`, keys.
- `pretrained: true` downloads public torchvision weights (unauthenticated). Set `false` for air-gapped runs.

## Acceptance checklist (fill in after your run)
| # | Criterion | Pass/Fail | Evidence |
|---|---|---|---|
| 1 | Training script works | Pass | `python src/train.py --config config/training.yaml` completes with exit 0 |
| 2 | Model trains without error | Pass | 5-epoch log, best val accuracy 0.7433 |
| 3 | Validation runs | Pass | Per-epoch val loss/accuracy in log |
| 4 | Accuracy recorded | Pass | `training_results.json` |
| 5 | Model saved | Pass | `model.pt`, `model.onnx` and `model.onnx.data` in `C:\ml-artifacts\models\object-classifier-v0.1.0\` |
| 6 | Model version assigned | Pass | `object-classifier-v0.1.0` |
| 7 | Results documented | Pass | Results JSON and this README |
| 8 | Security requirements followed | Pass | See rows 9 and 10 |
| 9 | No credentials in code | Pass | Secret scan clean; no secrets in code or config |
| 10 | Artifacts stored securely | Pass | Stored in `C:\ml-artifacts` with owner-only NTFS permissions (`icacls`); SHA-256 recorded |
## Developer completion report
| Field | Value |
|---|---|
| Developer | Salma Muse |
| Date | 2026-09-28 |
| Model version | object-classifier-v0.1.0 |
| Dataset version | cifar10-subset-v1 (5 classes, 300 train and 60 val images each) |
| Training duration | 441.1 seconds |
| Train / Val accuracy | 0.786 / 0.7433 |
| Train / Val loss | 0.5349 / 0.6326 |
| Model location | `C:\ml-artifacts\models\object-classifier-v0.1.0\model.pt` |
| Results location | `C:\ml-artifacts\results\object-classifier-v0.1.0\training_results.json` |
| Model SHA-256 | 4df0643eb49665f522f77c90fc6d68131b13002b87930e7015746a32125bb2aa |
| Known limitations | CIFAR-10 stand-in data, not scanned objects; 32×32 source images; 5 epochs; CPU only |
| Blockers / follow-up | Retrain on real scanned-object photos; tune epochs and learning rate |
