"""Dataset loading, preprocessing and integrity checks."""
import argparse
import hashlib
import logging
from collections import Counter
from pathlib import Path

from PIL import Image, UnidentifiedImageError
from torch.utils.data import Dataset
from torchvision import transforms

log = logging.getLogger(__name__)
IMG_EXT = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
MEAN, STD = [0.485, 0.456, 0.406], [0.229, 0.224, 0.225]


def get_transforms(image_size: int, train: bool):
    if train:
        return transforms.Compose([
            transforms.RandomResizedCrop(image_size, scale=(0.7, 1.0)),
            transforms.RandomHorizontalFlip(),
            transforms.ColorJitter(0.2, 0.2, 0.2),
            transforms.ToTensor(),
            transforms.Normalize(MEAN, STD),
        ])
    return transforms.Compose([
        transforms.Resize(int(image_size * 1.14)),
        transforms.CenterCrop(image_size),
"""Dataset loading and image preprocessing.

Expected folder layout (one sub-folder per class = the label):
    data/train/<class_name>/*.jpg
    data/val/<class_name>/*.jpg
"""

from pathlib import Path

from torch.utils.data import DataLoader
from torchvision import datasets, transforms

# ImageNet statistics - standard for torchvision models, and must match at prediction time.
MEAN = [0.485, 0.456, 0.406]
STD = [0.229, 0.224, 0.225]


def train_transforms(image_size: int) -> transforms.Compose:
    # Light augmentation to mimic real phone scans (angle, lighting, framing).
    return transforms.Compose([
        transforms.RandomResizedCrop(image_size, scale=(0.8, 1.0)),
        transforms.RandomHorizontalFlip(),
        transforms.RandomRotation(15),
        transforms.ColorJitter(brightness=0.2, contrast=0.2, saturation=0.2),
        transforms.ToTensor(),
        transforms.Normalize(MEAN, STD),
    ])


def list_classes(root: Path):
    return sorted(p.name for p in Path(root).iterdir() if p.is_dir())


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def inspect_dataset(root, verify_images=True):
    """Return a summary: per-class counts, corrupt files, duplicates, empty classes.

    Only counts and relative paths are reported - no image content is logged.
    """
    root = Path(root)
    counts, corrupt, seen, duplicates, manifest = Counter(), [], {}, [], hashlib.sha256()
    for cls in list_classes(root):
        for f in sorted((root / cls).rglob("*")):
            if f.suffix.lower() not in IMG_EXT:
                continue
            rel = f.relative_to(root).as_posix()
            if verify_images:
                try:
                    with Image.open(f) as im:
                        im.verify()
                except (UnidentifiedImageError, OSError):
                    corrupt.append(rel)
                    continue
            digest = _sha256(f)
            manifest.update(f"{rel}:{digest}\n".encode())
            if digest in seen:
                duplicates.append((rel, seen[digest]))
            else:
                seen[digest] = rel
            counts[cls] += 1
    classes = list_classes(root)
    return {
        "classes": classes,
        "samples_per_class": {c: counts.get(c, 0) for c in classes},
        "empty_classes": [c for c in classes if counts.get(c, 0) == 0],
        "corrupt_files": corrupt,
        "duplicate_files": duplicates,
        "content_hash": manifest.hexdigest()[:16],
    }


class ImageFolderDataset(Dataset):
    """Loads <root>/<class>/<image>; skips corrupt files with a warning."""

    def __init__(self, root, classes, transform=None):
        self.transform = transform
        self.class_to_idx = {c: i for i, c in enumerate(classes)}
        self.samples = []
        for cls in classes:
            cdir = Path(root) / cls
            if not cdir.is_dir():
                raise FileNotFoundError(f"Class folder '{cls}' missing in {root}")
            for f in sorted(cdir.rglob("*")):
                if f.suffix.lower() in IMG_EXT:
                    self.samples.append((f, self.class_to_idx[cls]))
        if not self.samples:
            raise RuntimeError(f"No images found in {root}")

    def __len__(self):
        return len(self.samples)

    def __getitem__(self, i):
        for step in range(len(self.samples)):
            path, label = self.samples[(i + step) % len(self.samples)]
            try:
                img = Image.open(path).convert("RGB")
            except (UnidentifiedImageError, OSError):
                log.warning("Skipping unreadable image at index %d", (i + step) % len(self.samples))
                continue
            return (self.transform(img) if self.transform else img), label
        raise RuntimeError("No readable images in dataset")


if __name__ == "__main__":
    import json
    import yaml
    ap = argparse.ArgumentParser(description="Inspect dataset quality")
    ap.add_argument("--config", default="config/training.yaml")
    args = ap.parse_args()
    cfg = yaml.safe_load(open(args.config))
    for name in ("train_dir", "val_dir"):
        print(name, json.dumps(inspect_dataset(cfg["data"][name]), indent=2))
def eval_transforms(image_size: int) -> transforms.Compose:
    # No randomness for validation/prediction - results must be repeatable.
    return transforms.Compose([
        transforms.Resize((image_size, image_size)),
        transforms.ToTensor(),
        transforms.Normalize(MEAN, STD),
    ])


def build_dataloaders(root: Path, image_size: int, batch_size: int, num_workers: int = 0):
    train_dir, val_dir = root / "train", root / "val"
    for d in (train_dir, val_dir):
        if not d.is_dir():
            raise FileNotFoundError(
                f"Dataset folder not found: {d}\n"
                "Run: python scripts/generate_sample_dataset.py  (placeholder data) "
                "or copy the real dataset into data/train and data/val."
            )

    train_ds = datasets.ImageFolder(train_dir, transform=train_transforms(image_size))
    val_ds = datasets.ImageFolder(val_dir, transform=eval_transforms(image_size))
    if train_ds.classes != val_ds.classes:
        raise ValueError(f"Train/val classes differ: {train_ds.classes} vs {val_ds.classes}")

    train_loader = DataLoader(train_ds, batch_size=batch_size, shuffle=True, num_workers=num_workers)
    val_loader = DataLoader(val_ds, batch_size=batch_size, shuffle=False, num_workers=num_workers)
    return train_loader, val_loader, train_ds.classes
