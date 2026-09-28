"""Shared helpers: config loading, seeding, device selection, hashing."""

import hashlib
import json
import random
from pathlib import Path

import numpy as np
import torch
import yaml

# Resolve relative paths in the config from the project folder, so the scripts
# work no matter which directory they are started from.
PROJECT_ROOT = Path(__file__).resolve().parent.parent


def load_config(path: str) -> dict:
    config_path = Path(path)
    if not config_path.is_absolute() and not config_path.exists():
        config_path = PROJECT_ROOT / config_path
    with open(config_path, "r", encoding="utf-8") as f:
        return yaml.safe_load(f)  # safe_load: never executes code from the file


def project_path(path: str) -> Path:
    p = Path(path)
    return p if p.is_absolute() else PROJECT_ROOT / p


def set_seed(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)


def get_device(setting: str = "auto") -> torch.device:
    if setting == "auto":
        return torch.device("cuda" if torch.cuda.is_available() else "cpu")
    return torch.device(setting)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def dataset_fingerprint(root: Path) -> str:
    """Short hash of every file path + size under root.

    Changes whenever images are added, removed or replaced, so each training
    result can be traced back to the exact data it used.
    """
    h = hashlib.sha256()
    for f in sorted(root.rglob("*")):
        if f.is_file() and f.name != ".gitkeep":
            h.update(f"{f.relative_to(root).as_posix()}:{f.stat().st_size}".encode())
    return h.hexdigest()[:16]


def model_dir_name(config: dict) -> str:
    return f"{config['model']['name']}-{config['model']['version']}"


def write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2), encoding="utf-8")
