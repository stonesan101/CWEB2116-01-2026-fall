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
