# ML Object Classifier – Training Pipeline (baseline v0.1.0)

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
# ML Object Classifier

Training pipeline for the object-classification model used by the mobile app's
scan feature. **User story:** *As an ML developer, I want to train an
object-classification model, so the application can identify scanned objects.*

This folder is self-contained. It does not change any Flutter app code.

## Quick start (Windows)

```bash
cd ml-object-classifier
python -m venv .venv
.venv\Scripts\activate
pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu
pip install -r requirements.txt

# 1. Get data - placeholder shapes dataset (until the real dataset is available)
python scripts/generate_sample_dataset.py

# 2. Check the data
python scripts/inspect_dataset.py --root data

# 3. Train (the required command)
python src/train.py --config config/training.yaml

# 4. Re-run validation on the saved model
python src/validate.py --config config/training.yaml

# 5. Classify one image
python src/predict.py data/val/star/star_0000.jpg
```

On macOS/Linux, activate with `source .venv/bin/activate`.

## Project structure

```
ml-object-classifier/
├── config/training.yaml           all settings (model, data, hyper-parameters, version)
├── data/train/<class>/            training images  (not in Git)
├── data/val/<class>/              validation images (not in Git)
├── models/<name>-<version>/       model.pt, labels.json, model.sha256 (not in Git)
├── results/<name>-<version>/      training_results.json
├── scripts/
│   ├── generate_sample_dataset.py placeholder dataset generator
│   └── inspect_dataset.py         class counts, corrupt files, duplicates, missing labels
├── src/
│   ├── train.py                   training + validation + saving + results
│   ├── validate.py                evaluation (used by train.py and standalone)
│   ├── predict.py                 single-image prediction (API-shaped JSON)
│   ├── dataset.py                 loading, preprocessing, augmentation
│   ├── model.py                   model construction, safe save/load
│   └── utils.py                   config, seeding, hashing helpers
├── docs/COMPLETION_REPORT.md      developer completion report for this story
├── requirements.txt
└── .gitignore
```

## Using the real dataset

1. Put images in `data/train/<class_name>/` and `data/val/<class_name>/`.
   The folder name is the label. Train and val must have the same class folders.
2. Run `python scripts/inspect_dataset.py` and fix any problems it reports.
3. In `config/training.yaml`, set `dataset.version` (e.g. `objects-v1`) and a
   new `model.version`. Keep `model.pretrained: true` (the default) - it
   downloads ImageNet weights once and makes a big difference to accuracy.
4. Run `python src/train.py --config config/training.yaml`.

## Versioning

- The model version comes from `model.version` in the config. The first working
  model is `object-classifier-v0.1.0`.
- Training refuses to overwrite an existing version unless `output.overwrite: true`,
  so a released model is never replaced by accident.
- Each run records `dataset_version` plus a `dataset_fingerprint` (hash of file
  names and sizes), so any result can be traced back to the exact data used.

## Outputs

| File | Contents |
|---|---|
| `models/object-classifier-v0.1.0/model.pt` | Best weights (by validation accuracy) + metadata (classes, image size, version) |
| `models/object-classifier-v0.1.0/labels.json` | Class index → name, for the API/app |
| `models/object-classifier-v0.1.0/model.sha256` | Checksum to verify the file was not altered |
| `results/object-classifier-v0.1.0/training_results.json` | Model/dataset version, date, classes, epochs, batch size, learning rate, train/val loss, val accuracy, per-class metrics, confusion matrix, per-epoch history, model path |

## Security

- No credentials anywhere in code or config. If cloud storage is added later,
  read credentials from environment variables (e.g. a local `.env` file, which is
  git-ignored) or the team's secret manager - never from the config file.
- `data/`, `models/`, `*.pt`, `*.onnx`, `.env` are git-ignored, so training data
  and model artifacts never end up in source control.
- Models are loaded with `torch.load(..., weights_only=True)`, which blocks
  malicious pickled code in a tampered model file. Verify `model.sha256` before
  deploying a model.
- Config is read with `yaml.safe_load`.
- Scripts log only counts, file names and metrics - never image contents.
- For shared/production use, store `models/` in the team's approved private
  storage (e.g. a private bucket with access limited to the ML and API services).
