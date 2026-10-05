"""Run a saved model on one image.

Usage: python src/predict.py --model models/object-classifier-v0.1.0/model.pt --image photo.jpg
"""
import argparse
import json
import sys
from pathlib import Path

import torch
import torch.nn as nn
from PIL import Image
from torchvision import models

sys.path.insert(0, str(Path(__file__).parent))
from dataset import get_transforms  # noqa: E402


def load(model_path):
    ckpt = torch.load(model_path, map_location="cpu", weights_only=True)
    net = getattr(models, ckpt["architecture"])(weights=None)
    net.fc = nn.Linear(net.fc.in_features, len(ckpt["classes"]))
    net.load_state_dict(ckpt["state_dict"])
    return net.eval(), ckpt


@torch.no_grad()
def predict(model_path, image_path):
    net, ckpt = load(model_path)
    x = get_transforms(ckpt["image_size"], False)(Image.open(image_path).convert("RGB")).unsqueeze(0)
    probs = torch.softmax(net(x), 1)[0]
    conf, idx = probs.max(0)
    return {"prediction": ckpt["classes"][idx], "confidence": round(conf.item(), 4),
            "model_version": ckpt["model_version"]}


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--image", required=True)
    a = ap.parse_args()
    print(json.dumps(predict(a.model, a.image)))
"""Classify a single image with a saved model.

    python src/predict.py path/to/image.jpg
    python src/predict.py path/to/image.jpg --model models/object-classifier-v0.1.0/model.pt

Prints JSON in the same shape the REST API will return:
    {"prediction": "...", "confidence": 0.93, "model_version": "v0.1.0"}
"""

import argparse
import json

import torch
from PIL import Image

from dataset import eval_transforms
from model import load_checkpoint
from utils import get_device, load_config, model_dir_name, project_path


@torch.no_grad()
def predict(model, meta: dict, image_path: str, device: torch.device, top_k: int = 3) -> dict:
    with Image.open(image_path) as img:
        tensor = eval_transforms(meta["image_size"])(img.convert("RGB")).unsqueeze(0).to(device)
    probs = torch.softmax(model(tensor), dim=1)[0]
    top = torch.topk(probs, k=min(top_k, len(meta["classes"])))
    return {
        "prediction": meta["classes"][top.indices[0].item()],
        "confidence": round(top.values[0].item(), 4),
        "model_version": meta["model_version"],
        "top_k": [
            {"label": meta["classes"][i.item()], "confidence": round(p.item(), 4)}
            for p, i in zip(top.values, top.indices)
        ],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("image")
    parser.add_argument("--config", default="config/training.yaml")
    parser.add_argument("--model", help="path to model.pt (default: the version in the config)")
    args = parser.parse_args()

    config = load_config(args.config)
    device = get_device(config["training"].get("device", "auto"))
    model_path = project_path(args.model) if args.model else (
        project_path(config["output"]["models_dir"]) / model_dir_name(config) / "model.pt"
    )
    model, meta = load_checkpoint(model_path, device)
    print(json.dumps(predict(model, meta, args.image, device), indent=2))


if __name__ == "__main__":
    main()
