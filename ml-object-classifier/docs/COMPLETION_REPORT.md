# Developer Completion Report - Train Object-Classification Model

**User story:** As an ML developer, I want to train an object-classification model,
so the application can identify scanned objects.
**Priority:** P1 **Time limit:** 5.00 hours **Branch:** `train-object-classification-model`

## Summary

| Field | Value |
|---|---|
| Developer | Amalan Pulendran |
| Date | 2026-09-28 |
| Model version | `object-classifier-v0.1.0` |
| Architecture | MobileNetV3-Small, ImageNet-pretrained, fine-tuned (4-class head) |
| Dataset version | `shapes-synthetic-v1` (fingerprint `38ac22f0066e4255`) |
| Classes | circle, square, star, triangle |
| Samples | 1,200 train / 300 validation (balanced, 300 / 75 per class) |
| Hyper-parameters | 8 epochs, batch size 32, learning rate 0.001 (AdamW, cosine schedule), weight decay 0.0001, image size 96, seed 42 |
| Training duration | 49.1 s on CPU |
| Training accuracy | 0.9867 (best epoch 7) |
| Validation accuracy | **0.9900** |
| Training loss | 0.0372 |
| Validation loss | 0.0279 |
| Saved model location | `ml-object-classifier/models/object-classifier-v0.1.0/model.pt` |
| Model checksum (SHA-256) | `0a0f6ed691ab2ef6002da86ce4ba015799bab6f1584fd18d2080e1b0d4ca48d4` |
| Results file location | `ml-object-classifier/results/object-classifier-v0.1.0/training_results.json` |
| Training log | `ml-object-classifier/results/object-classifier-v0.1.0/train.log` |

**Reproduce the run:**

```bash
cd ml-object-classifier
python scripts/generate_sample_dataset.py
python src/train.py --config config/training.yaml
```

### Per-class validation results

| Class | Precision | Recall | F1 |
|---|---|---|---|
| circle | 0.987 | 1.000 | 0.993 |
| square | 1.000 | 0.987 | 0.993 |
| star | 1.000 | 0.987 | 0.993 |
| triangle | 0.974 | 0.987 | 0.980 |

Confusion matrix (rows = actual, columns = predicted; order circle, square, star, triangle):

```
circle    [75,  0,  0,  0]
square    [ 0, 74,  0,  1]
star      [ 0,  0, 74,  1]
triangle  [ 1,  0,  0, 74]
```

## Acceptance criteria

| # | Criterion | Result | Evidence |
|---|---|---|---|
| 1 | Training script works | ✅ Pass | `python src/train.py --config config/training.yaml` runs end-to-end with no code edits |
| 2 | Model trains without error | ✅ Pass | 8/8 epochs completed, exit code 0 (`train.log`) |
| 3 | Validation runs successfully | ✅ Pass | Runs every epoch inside training, and standalone via `python src/validate.py` (0.9900 on 300 images) |
| 4 | Accuracy is recorded | ✅ Pass | `validation_accuracy`, `training_accuracy`, per-class metrics and per-epoch history in `training_results.json` |
| 5 | Model is saved | ✅ Pass | `models/object-classifier-v0.1.0/model.pt` (6.2 MB) + `labels.json`; reloads and predicts via `python src/predict.py` |
| 6 | Model version is assigned | ✅ Pass | `v0.1.0` from config, stored inside the checkpoint, the folder name and the results; re-training the same version is refused |
| 7 | Training results are documented | ✅ Pass | `training_results.json`, `train.log`, this report, `README.md` |
| 8 | Security requirements are followed | ✅ Pass | See below |
| 9 | Training code contains no credentials | ✅ Pass | Scanned for passwords/keys/tokens/connection strings - none (only match is the warning comment in the config). Pipeline needs no credentials |
| 10 | Model artifacts are stored securely | ✅ Pass (local) | Artifacts are git-ignored, SHA-256 checksum recorded, loaded with `weights_only=True`. See follow-up for shared storage |

### Security measures

- No secrets in code, config, logs or notebooks. Future credentials go in environment variables / the team secret manager (`.env` is git-ignored).
- `data/`, `models/`, `results/`, `*.pt`, `*.pth`, `*.onnx`, `.env`, `*.key`, `*.pem` are git-ignored - confirmed with `git add -n` that only code and config are committed.
- Model files are loaded with `torch.load(weights_only=True)`, which blocks code execution from a tampered file; `model.sha256` allows integrity checks before deployment.
- Config parsed with `yaml.safe_load`. Logs contain only counts, file names and metrics - never image data.

## Known issues / limitations

1. **Placeholder dataset.** No team dataset was available, so the pipeline was proven on a synthetic
   shapes dataset (`scripts/generate_sample_dataset.py`). The 99% accuracy reflects that easy task,
   **not** real scanned-object performance.
2. **Pretrained weights need internet once.** `model.pretrained: true` downloads MobileNetV3 ImageNet
   weights (~10 MB) from download.pytorch.org on first run, then caches them.
3. **Fix applied:** torchvision's MobileNetV3 uses BatchNorm momentum 0.01, which kept validation at
   chance level (25%) on short runs. `src/model.py` sets it to 0.1.
4. CPU-only training environment; GPU is used automatically if available (`device: auto`).
5. ONNX export is implemented but off by default (`export.onnx: true` + `pip install onnx`).

## Blockers / follow-up work

1. **Obtain the real dataset** and the agreed class list; drop it into `data/train` and `data/val`,
   run `scripts/inspect_dataset.py`, bump `dataset.version` and `model.version` (e.g. `v0.2.0`), retrain.
2. **Approved artifact storage:** agree with the team on the secured location (e.g. private cloud
   bucket with access limited to the ML and API services) and upload `models/` there.
3. **API integration:** `src/predict.py` already returns `{"prediction", "confidence", "model_version"}`,
   matching the architecture's `/api/identify` response - the backend story can reuse `load_checkpoint` + `predict`.
4. Accuracy optimisation (more epochs, larger image size, class balancing) in a later story, per the task brief.
