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
"""Train the object-classification model.

    python src/train.py --config config/training.yaml

Loads the dataset, trains, validates every epoch, records metrics, saves the
best model with its version, and writes training_results.json - with no source
code edits needed. All settings come from the config file.
"""

import argparse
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
import torch
from torch import nn

from dataset import build_dataloaders
from model import build_model, save_checkpoint
from utils import (
    dataset_fingerprint,
    get_device,
    load_config,
    model_dir_name,
    project_path,
    set_seed,
    sha256_file,
    write_json,
)
from validate import evaluate


def train_one_epoch(model, loader, criterion, optimizer, device) -> tuple[float, float]:
    model.train()
    total_loss, correct, seen = 0.0, 0, 0
    for images, labels in loader:
        images, labels = images.to(device), labels.to(device)
        optimizer.zero_grad()
        outputs = model(images)
        loss = criterion(outputs, labels)
        loss.backward()
        optimizer.step()
        total_loss += loss.item() * labels.size(0)
        correct += (outputs.argmax(dim=1) == labels).sum().item()
        seen += labels.size(0)
    return total_loss / seen, correct / seen


def export_onnx(model: nn.Module, image_size: int, path: Path) -> None:
    model.eval().cpu()
    dummy = torch.randn(1, 3, image_size, image_size)
    torch.onnx.export(
        model, dummy, path, input_names=["image"], output_names=["logits"],
        dynamic_axes={"image": {0: "batch"}, "logits": {0: "batch"}},
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--config", default="config/training.yaml")
    args = parser.parse_args()

    config = load_config(args.config)
    mcfg, dcfg, tcfg, ocfg = config["model"], config["dataset"], config["training"], config["output"]

    run_name = model_dir_name(config)
    model_dir = project_path(ocfg["models_dir"]) / run_name
    results_dir = project_path(ocfg["results_dir"]) / run_name
    model_path = model_dir / "model.pt"
    if model_path.exists() and not ocfg.get("overwrite", False):
        sys.exit(
            f"Model version already exists: {model_path}\n"
            "Bump model.version in the config (e.g. v0.1.1) or set output.overwrite: true."
        )

    # Everything printed is also written to train.log, so progress can be watched
    # live in an editor and the run is documented afterwards.
    results_dir.mkdir(parents=True, exist_ok=True)
    log_file = open(results_dir / "train.log", "w", encoding="utf-8")

    def log(message: str) -> None:
        print(message, flush=True)
        log_file.write(message + "\n")
        log_file.flush()

    set_seed(tcfg["seed"])
    device = get_device(tcfg.get("device", "auto"))
    data_root = project_path(dcfg["root"])

    train_loader, val_loader, classes = build_dataloaders(
        data_root, dcfg["image_size"], tcfg["batch_size"], dcfg.get("num_workers", 0)
    )
    log(f"Run:     {run_name}")
    log(f"Device:  {device}")
    log(f"Classes: {classes}")
    log(f"Images:  {len(train_loader.dataset)} train / {len(val_loader.dataset)} val\n")

    model = build_model(mcfg["architecture"], len(classes), mcfg.get("pretrained", False)).to(device)
    criterion = nn.CrossEntropyLoss()
    optimizer = torch.optim.AdamW(model.parameters(), lr=tcfg["learning_rate"], weight_decay=tcfg["weight_decay"])
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=tcfg["epochs"])

    metadata = {
        "model_name": mcfg["name"],
        "model_version": mcfg["version"],
        "architecture": mcfg["architecture"],
        "classes": classes,
        "image_size": dcfg["image_size"],
    }

    history, best = [], None
    started = time.time()
    for epoch in range(1, tcfg["epochs"] + 1):
        train_loss, train_acc = train_one_epoch(model, train_loader, criterion, optimizer, device)
        val = evaluate(model, val_loader, device, classes)
        scheduler.step()
        history.append({
            "epoch": epoch,
            "train_loss": round(train_loss, 4),
            "train_accuracy": round(train_acc, 4),
            "val_loss": round(val["loss"], 4),
            "val_accuracy": round(val["accuracy"], 4),
        })
        log(f"Epoch {epoch:>2}/{tcfg['epochs']}  train loss {train_loss:.4f} acc {train_acc:.4f}  "
              f"| val loss {val['loss']:.4f} acc {val['accuracy']:.4f}")

        # Keep the checkpoint with the best validation accuracy.
        if best is None or val["accuracy"] > best["val"]["accuracy"]:
            best = {"epoch": epoch, "train_loss": train_loss, "train_accuracy": train_acc, "val": val}
            save_checkpoint(model_path, model, {**metadata, "epoch": epoch})
    duration = time.time() - started

    model_sha256 = sha256_file(model_path)
    (model_dir / "model.sha256").write_text(f"{model_sha256}  model.pt\n")
    write_json(model_dir / "labels.json", {"classes": classes})

    onnx_path = None
    if config.get("export", {}).get("onnx", False):
        best_model = build_model(mcfg["architecture"], len(classes))
        best_model.load_state_dict(torch.load(model_path, weights_only=True)["state_dict"])
        onnx_path = model_dir / "model.onnx"
        export_onnx(best_model, dcfg["image_size"], onnx_path)

    results = {
        "model_name": mcfg["name"],
        "model_version": mcfg["version"],
        "architecture": mcfg["architecture"],
        "pretrained": mcfg.get("pretrained", False),
        "dataset_version": dcfg["version"],
        "dataset_fingerprint": dataset_fingerprint(data_root),
        "trained_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "training_duration_seconds": round(duration, 1),
        "device": str(device),
        "torch_version": torch.__version__,
        "classes": classes,
        "train_samples": len(train_loader.dataset),
        "val_samples": len(val_loader.dataset),
        "epochs": tcfg["epochs"],
        "batch_size": tcfg["batch_size"],
        "learning_rate": tcfg["learning_rate"],
        "weight_decay": tcfg["weight_decay"],
        "image_size": dcfg["image_size"],
        "seed": tcfg["seed"],
        "best_epoch": best["epoch"],
        "training_loss": round(best["train_loss"], 4),
        "training_accuracy": round(best["train_accuracy"], 4),
        "validation_loss": round(best["val"]["loss"], 4),
        "validation_accuracy": round(best["val"]["accuracy"], 4),
        "per_class_metrics": {c: best["val"]["per_class"][c] for c in classes},
        "confusion_matrix": best["val"]["confusion_matrix"],
        "history": history,
        "model_path": model_path.relative_to(project_path(".")).as_posix(),
        "model_sha256": model_sha256,
        "onnx_path": onnx_path.relative_to(project_path(".")).as_posix() if onnx_path else None,
        "config": config,
    }
    results_path = results_dir / "training_results.json"
    write_json(results_path, results)

    log(f"\nBest epoch {best['epoch']}: val accuracy {best['val']['accuracy']:.4f}, val loss {best['val']['loss']:.4f}")
    log(f"Model saved:   {model_path}")
    log(f"Results saved: {results_path}")
    log(f"Duration:      {duration:.1f}s")
    log_file.close()


if __name__ == "__main__":
    main()
