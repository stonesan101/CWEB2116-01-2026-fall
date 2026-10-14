"""Train an object-classification model.

Usage: python src/train.py --config config/training.yaml
"""
import argparse
import hashlib
import json
import logging
import os
import random
import stat
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import yaml
from torch.utils.data import DataLoader
from torchvision import models

sys.path.insert(0, str(Path(__file__).parent))
from dataset import ImageFolderDataset, get_transforms, inspect_dataset, list_classes  # noqa: E402
from validate import validate  # noqa: E402

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("train")


def set_seed(seed):
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    torch.cuda.manual_seed_all(seed)


def pick_device(name):
    if name != "auto":
        return torch.device(name)
    if torch.cuda.is_available():
        return torch.device("cuda")
    if getattr(torch.backends, "mps", None) and torch.backends.mps.is_available():
        return torch.device("mps")
    return torch.device("cpu")


def build_model(arch, num_classes, pretrained):
    ctor = getattr(models, arch)
    try:
        model = ctor(weights="DEFAULT" if pretrained else None)
    except Exception as e:  # e.g. offline
        log.warning("Could not load pretrained weights (%s); using random init", type(e).__name__)
        model = ctor(weights=None)
    model.fc = nn.Linear(model.fc.in_features, num_classes)
    return model


def secure_dir(path: Path):
    path.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path, stat.S_IRWXU)  # owner-only (0700)
    except OSError:
        pass


def secure_file(path: Path):
    try:
        os.chmod(path, stat.S_IRUSR | stat.S_IWUSR)  # 0600
    except OSError:
        pass


def sha256_file(path: Path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", required=True)
    ap.add_argument("--overwrite", action="store_true",
                    help="allow overwriting an existing model version (off by default)")
    args = ap.parse_args()

    cfg = yaml.safe_load(open(args.config))
    version = cfg["model_version"]
    d, m, t, o = cfg["data"], cfg["model"], cfg["training"], cfg["output"]

    # Output locations: env vars let ops point at an approved, access-controlled store.
    models_root = Path(os.environ.get("MODEL_ARTIFACT_DIR", o["models_dir"]))
    results_root = Path(os.environ.get("RESULTS_DIR", o["results_dir"]))
    model_dir, results_dir = models_root / version, results_root / version
    if model_dir.exists() and not args.overwrite:
        sys.exit(f"{model_dir} already exists. Bump model_version in the config (or use --overwrite).")

    set_seed(t["seed"])
    device = pick_device(t["device"])
    log.info("Device: %s | version: %s", device, version)

    # 1. Dataset inspection
    classes = list_classes(d["train_dir"])
    if len(classes) < 2:
        sys.exit("Need at least 2 class folders under train_dir")
    if list_classes(d["val_dir"]) != classes:
        sys.exit("Train and val class folders must match")
    dataset_report = {}
    if d.get("check_dataset", True):
        for split in ("train_dir", "val_dir"):
            rep = inspect_dataset(d[split])
            dataset_report[split] = {k: rep[k] for k in
                                     ("samples_per_class", "corrupt_files", "duplicate_files", "content_hash")}
            if rep["empty_classes"]:
                sys.exit(f"Empty classes in {split}: {rep['empty_classes']}")
            log.info("%s: %s | corrupt=%d duplicates=%d", split, rep["samples_per_class"],
                     len(rep["corrupt_files"]), len(rep["duplicate_files"]))
    dataset_hash = dataset_report.get("train_dir", {}).get("content_hash", "n/a")

    # 2. Data
    train_ds = ImageFolderDataset(d["train_dir"], classes, get_transforms(d["image_size"], True))
    val_ds = ImageFolderDataset(d["val_dir"], classes, get_transforms(d["image_size"], False))
    train_dl = DataLoader(train_ds, t["batch_size"], shuffle=True, num_workers=d["num_workers"])
    val_dl = DataLoader(val_ds, t["batch_size"], shuffle=False, num_workers=d["num_workers"])

    # 3. Model
    model = build_model(m["architecture"], len(classes), m["pretrained"]).to(device)
    criterion = nn.CrossEntropyLoss()
    optimizer = torch.optim.AdamW(model.parameters(), lr=t["learning_rate"],
                                  weight_decay=t["weight_decay"])

    # 4. Train + validate each epoch
    history, best = [], {"val_accuracy": -1.0, "epoch": 0, "state": None}
    start = time.time()
    for epoch in range(1, t["epochs"] + 1):
        model.train()
        loss_sum, correct, n = 0.0, 0, 0
        for x, y in train_dl:
            x, y = x.to(device), y.to(device)
            optimizer.zero_grad()
            out = model(x)
            loss = criterion(out, y)
            loss.backward()
            optimizer.step()
            loss_sum += loss.item() * x.size(0)
            correct += (out.argmax(1) == y).sum().item()
            n += x.size(0)
        val = validate(model, val_dl, criterion, device)
        rec = {"epoch": epoch, "train_loss": loss_sum / n, "train_accuracy": correct / n,
               "val_loss": val["loss"], "val_accuracy": val["accuracy"]}
        history.append(rec)
        log.info("epoch %d/%d train_loss=%.4f train_acc=%.4f val_loss=%.4f val_acc=%.4f",
                 epoch, t["epochs"], rec["train_loss"], rec["train_accuracy"],
                 rec["val_loss"], rec["val_accuracy"])
        if val["accuracy"] > best["val_accuracy"]:
            best = {"val_accuracy": val["accuracy"], "epoch": epoch,
                    "state": {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}}
    duration = time.time() - start

    # 5. Final validation with the best checkpoint (full per-class metrics)
    model.load_state_dict(best["state"])
    final_val = validate(model, val_dl, criterion, device, classes)
    final_train = history[best["epoch"] - 1]

    # 6. Save model (state_dict + metadata; load with weights_only=True)
    for p in (models_root, model_dir, results_root, results_dir):
        secure_dir(p)
    model_path = model_dir / "model.pt"
    torch.save({"state_dict": best["state"], "classes": classes, "architecture": m["architecture"],
                "image_size": d["image_size"], "model_version": version}, model_path)
    secure_file(model_path)

    onnx_path = None
    if o.get("export_onnx"):
        try:
            model.eval().cpu()
            onnx_path = model_dir / "model.onnx"
            torch.onnx.export(model, torch.randn(1, 3, d["image_size"], d["image_size"]),
                              str(onnx_path), input_names=["image"], output_names=["logits"],
                              dynamic_axes={"image": {0: "batch"}, "logits": {0: "batch"}})
            secure_file(onnx_path)
        except Exception as e:
            log.warning("ONNX export skipped: %s", e)
            onnx_path = None

    # 7. Results
    results = {
        "model_version": version,
        "dataset_version": cfg["dataset_version"],
        "dataset_content_hash": dataset_hash,
        "datetime_utc": datetime.now(timezone.utc).isoformat(),
        "classes": classes,
        "architecture": m["architecture"],
        "pretrained": m["pretrained"],
        "epochs": t["epochs"],
        "batch_size": t["batch_size"],
        "learning_rate": t["learning_rate"],
        "best_epoch": best["epoch"],
        "training_loss": final_train["train_loss"],
        "training_accuracy": final_train["train_accuracy"],
        "validation_loss": final_val["loss"],
        "validation_accuracy": final_val["accuracy"],
        "training_duration_seconds": round(duration, 1),
        "model_path": str(model_path),
        "onnx_path": str(onnx_path) if onnx_path else None,
        "model_sha256": sha256_file(model_path),
        "dataset_checks": dataset_report,
        "per_class_report": final_val["per_class_report"],
        "confusion_matrix": final_val["confusion_matrix"],
        "history": history,
    }
    results_path = results_dir / "training_results.json"
    with open(results_path, "w") as f:
        json.dump(results, f, indent=2)
    secure_file(results_path)
    log.info("Saved model -> %s | results -> %s | val_acc=%.4f",
             model_path, results_path, final_val["accuracy"])


if __name__ == "__main__":
    main()
