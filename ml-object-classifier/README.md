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
data/test/<class_name>/*.jpg     # used once, for the final evaluation of a trained model
manifest.csv                     # file, class, split, sha256 (written by split_dataset.py)
```
Data stays in approved storage (e.g. `C:\ml-data\poki-cards-v1`) and is git-ignored. Set `dataset_version` in `config/training.yaml`.

Build a dataset (Story #17), all commands from this folder:
```
python tools\clean_images.py --source C:\ml-data\raw --dest C:\ml-data\clean --report C:\ml-data\clean_report.csv
python split_dataset.py --source C:\ml-data\clean --dest C:\ml-data\poki-cards-v1 --val-ratio 0.15 --test-ratio 0.15 --seed 42
python tools\check_splits.py --root C:\ml-data\poki-cards-v1
```
See `docs/DATASET.md` for the dataset card (classes, counts, sources, cleaning rules, privacy, hashes).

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
