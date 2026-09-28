"""Model construction and safe loading."""

from pathlib import Path

import torch
from torch import nn
from torchvision import models


def build_model(architecture: str, num_classes: int, pretrained: bool = False) -> nn.Module:
    if architecture == "mobilenet_v3_small":
        # Small and fast - a good fit for later use in a mobile app.
        weights = models.MobileNet_V3_Small_Weights.DEFAULT if pretrained else None
        model = models.mobilenet_v3_small(weights=weights)
        model.classifier[-1] = nn.Linear(model.classifier[-1].in_features, num_classes)
        # torchvision sets BatchNorm momentum to 0.01 for MobileNetV3, which is too slow
        # for short training runs: validation stays near chance level. Use the default 0.1.
        for m in model.modules():
            if isinstance(m, nn.BatchNorm2d):
                m.momentum = 0.1
    elif architecture == "resnet18":
        weights = models.ResNet18_Weights.DEFAULT if pretrained else None
        model = models.resnet18(weights=weights)
        model.fc = nn.Linear(model.fc.in_features, num_classes)
    else:
        raise ValueError(f"Unsupported architecture: {architecture}")
    return model


def save_checkpoint(path: Path, model: nn.Module, metadata: dict) -> None:
    """Save weights plus the metadata needed to rebuild and use the model."""
    path.parent.mkdir(parents=True, exist_ok=True)
    torch.save({"state_dict": model.state_dict(), "metadata": metadata}, path)


def load_checkpoint(path: Path, device: torch.device) -> tuple[nn.Module, dict]:
    # weights_only=True refuses to run arbitrary pickled code from the file (security).
    checkpoint = torch.load(path, map_location=device, weights_only=True)
    meta = checkpoint["metadata"]
    model = build_model(meta["architecture"], len(meta["classes"]), pretrained=False)
    model.load_state_dict(checkpoint["state_dict"])
    model.to(device).eval()
    return model, meta
