"""Validation loop and metrics."""
import torch
from sklearn.metrics import accuracy_score, classification_report, confusion_matrix


@torch.no_grad()
def validate(model, loader, criterion, device, class_names=None):
    model.eval()
    total_loss, n = 0.0, 0
    y_true, y_pred = [], []
    for x, y in loader:
        x, y = x.to(device), y.to(device)
        out = model(x)
        total_loss += criterion(out, y).item() * x.size(0)
        n += x.size(0)
        y_true += y.cpu().tolist()
        y_pred += out.argmax(1).cpu().tolist()
    result = {"loss": total_loss / n, "accuracy": accuracy_score(y_true, y_pred)}
    if class_names:
        labels = list(range(len(class_names)))
        result["per_class_report"] = classification_report(
            y_true, y_pred, labels=labels, target_names=class_names,
            output_dict=True, zero_division=0)
        result["confusion_matrix"] = confusion_matrix(y_true, y_pred, labels=labels).tolist()
    return result
"""Validation: loss, accuracy, per-class report and confusion matrix.

Used by train.py after every epoch, and can be run on its own against a saved model:
    python src/validate.py --config config/training.yaml
    python src/validate.py --model models/object-classifier-v0.1.0/model.pt --data data
"""

import argparse
from pathlib import Path

import torch
from sklearn.metrics import accuracy_score, classification_report, confusion_matrix
from torch import nn
from torch.utils.data import DataLoader
from torchvision import datasets

from dataset import eval_transforms
from model import load_checkpoint
from utils import get_device, load_config, model_dir_name, project_path


@torch.no_grad()
def evaluate(model: nn.Module, loader: DataLoader, device: torch.device, classes: list[str]) -> dict:
    model.eval()
    criterion = nn.CrossEntropyLoss(reduction="sum")
    total_loss, y_true, y_pred = 0.0, [], []
    for images, labels in loader:
        images, labels = images.to(device), labels.to(device)
        outputs = model(images)
        total_loss += criterion(outputs, labels).item()
        y_true.extend(labels.tolist())
        y_pred.extend(outputs.argmax(dim=1).tolist())

    label_ids = list(range(len(classes)))
    return {
        "loss": total_loss / max(len(y_true), 1),
        "accuracy": accuracy_score(y_true, y_pred),
        "per_class": classification_report(
            y_true, y_pred, labels=label_ids, target_names=classes, output_dict=True, zero_division=0
        ),
        "confusion_matrix": confusion_matrix(y_true, y_pred, labels=label_ids).tolist(),
        "samples": len(y_true),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--config", default="config/training.yaml")
    parser.add_argument("--model", help="path to model.pt (default: the version in the config)")
    parser.add_argument("--data", help="dataset root (default: dataset.root in the config)")
    args = parser.parse_args()

    config = load_config(args.config)
    device = get_device(config["training"].get("device", "auto"))
    model_path = project_path(args.model) if args.model else (
        project_path(config["output"]["models_dir"]) / model_dir_name(config) / "model.pt"
    )
    data_root = project_path(args.data or config["dataset"]["root"])

    model, meta = load_checkpoint(model_path, device)
    val_ds = datasets.ImageFolder(data_root / "val", transform=eval_transforms(meta["image_size"]))
    if val_ds.classes != meta["classes"]:
        raise ValueError(f"Dataset classes {val_ds.classes} do not match model classes {meta['classes']}")
    loader = DataLoader(val_ds, batch_size=config["training"]["batch_size"], shuffle=False)

    metrics = evaluate(model, loader, device, meta["classes"])
    print(f"Model:    {model_path}  ({meta['model_version']})")
    print(f"Samples:  {metrics['samples']}")
    print(f"Loss:     {metrics['loss']:.4f}")
    print(f"Accuracy: {metrics['accuracy']:.4f}\n")
    for name in meta["classes"]:
        r = metrics["per_class"][name]
        print(f"  {name:<20} precision {r['precision']:.3f}  recall {r['recall']:.3f}  f1 {r['f1-score']:.3f}")
    print("\nConfusion matrix (rows = actual, columns = predicted):")
    for name, row in zip(meta["classes"], metrics["confusion_matrix"]):
        print(f"  {name:<20} {row}")


if __name__ == "__main__":
    main()
