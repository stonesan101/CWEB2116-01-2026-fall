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
