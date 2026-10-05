"""Split a folder of per-class images into train/val sets (copies files, originals untouched).

Usage:
  python split_dataset.py --source C:\\ml-data\\raw --dest C:\\ml-data\\real [--val-ratio 0.2] [--seed 42]

Input layout:  <source>/<class_name>/*.jpg
Output layout: <dest>/train/<class_name>/*.jpg and <dest>/val/<class_name>/*.jpg
"""
import argparse
import random
import shutil
import sys
from pathlib import Path

IMG_EXT = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}

ap = argparse.ArgumentParser()
ap.add_argument("--source", required=True)
ap.add_argument("--dest", required=True)
ap.add_argument("--val-ratio", type=float, default=0.2)
ap.add_argument("--seed", type=int, default=42)
args = ap.parse_args()

src, dest = Path(args.source), Path(args.dest)
if not src.is_dir():
    sys.exit(f"Source folder not found: {src}")
if (dest / "train").exists():
    sys.exit(f"{dest}\\train already exists. Choose a new --dest or delete it first.")

random.seed(args.seed)
classes = sorted(p for p in src.iterdir() if p.is_dir())
if len(classes) < 2:
    sys.exit("Need at least 2 class folders in the source folder.")

for cdir in classes:
    files = sorted(f for f in cdir.rglob("*") if f.suffix.lower() in IMG_EXT)
    if len(files) < 2:
        print(f"WARNING: '{cdir.name}' has {len(files)} image(s); skipped (need at least 2).")
        continue
    random.shuffle(files)
    n_val = max(1, round(len(files) * args.val_ratio))
    splits = {"val": files[:n_val], "train": files[n_val:]}
    for split, items in splits.items():
        out = dest / split / cdir.name
        out.mkdir(parents=True, exist_ok=True)
        for i, f in enumerate(items):
            shutil.copy2(f, out / f"{i:04d}{f.suffix.lower()}")
    print(f"{cdir.name}: {len(splits['train'])} train / {len(splits['val'])} val")
    if len(files) < 20:
        print(f"  note: only {len(files)} images - accuracy will be limited; add more if you can.")

print(f"Done. Train: {dest}\\train  Val: {dest}\\val")
