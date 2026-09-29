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
