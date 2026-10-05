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
