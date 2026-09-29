"""Download CIFAR-10 (free research dataset) and write a small subset in the
folder layout the training pipeline expects:

  <dest>/train/<class>/*.png   and   <dest>/val/<class>/*.png

Usage:
  python download_sample_dataset.py
  python download_sample_dataset.py --dest C:\\ml-data\\real --train-per-class 300 --val-per-class 60

Needs internet once (~170 MB download). Keep --dest outside OneDrive.
"""
import argparse
import sys
from pathlib import Path

from PIL import Image
from torchvision.datasets import CIFAR10

ap = argparse.ArgumentParser()
ap.add_argument("--dest", default=r"C:\ml-data\real")
ap.add_argument("--download-dir", default=r"C:\ml-data\downloads")
ap.add_argument("--classes", default="airplane,automobile,cat,dog,ship")
ap.add_argument("--train-per-class", type=int, default=300)
ap.add_argument("--val-per-class", type=int, default=60)
args = ap.parse_args()

dest = Path(args.dest)
if (dest / "train").exists():
    sys.exit(f"{dest}\\train already exists. Choose a new --dest or delete it first.")

wanted = [c.strip() for c in args.classes.split(",")]


def export(split, train_flag, per_class):
    ds = CIFAR10(root=args.download_dir, train=train_flag, download=True)
    for c in wanted:
        if c not in ds.classes:
            sys.exit(f"Unknown class '{c}'. Choose from: {ds.classes}")
    idx_of = {c: ds.classes.index(c) for c in wanted}
    counts = {c: 0 for c in wanted}
    for img_arr, label in zip(ds.data, ds.targets):
        for c, idx in idx_of.items():
            if label == idx and counts[c] < per_class:
                out = dest / split / c
                out.mkdir(parents=True, exist_ok=True)
                Image.fromarray(img_arr).save(out / f"{counts[c]:04d}.png")
                counts[c] += 1
    print(split, counts)


export("train", True, args.train_per_class)
export("val", False, args.val_per_class)
print(f"Done. Train: {dest}\\train   Val: {dest}\\val")
