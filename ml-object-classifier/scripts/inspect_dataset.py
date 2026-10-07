"""Inspect the dataset before training.

Checks: classes, samples per class, class mismatch between train/val,
corrupt/unreadable images, exact duplicate files, and non-image files.
Prints only counts and file names - never image contents.

Usage:
    python scripts/inspect_dataset.py --root data
"""

import argparse
import hashlib
import json
import sys
from collections import defaultdict
from pathlib import Path

from PIL import Image

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}


def file_hash(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inspect(root: Path) -> dict:
    report = {"root": str(root), "splits": {}, "problems": []}
    hashes = defaultdict(list)

    for split in ("train", "val"):
        split_dir = root / split
        if not split_dir.is_dir():
            report["problems"].append(f"missing folder: {split_dir}")
            continue
        counts = {}
        for class_dir in sorted(p for p in split_dir.iterdir() if p.is_dir()):
            n = 0
            for f in sorted(class_dir.iterdir()):
                if f.suffix.lower() not in IMAGE_EXTS:
                    report["problems"].append(f"non-image file: {f}")
                    continue
                try:
                    with Image.open(f) as img:
                        img.verify()
                except Exception:
                    report["problems"].append(f"corrupt image: {f}")
                    continue
                hashes[file_hash(f)].append(str(f))
                n += 1
            counts[class_dir.name] = n
            if n == 0:
                report["problems"].append(f"empty class folder (no labeled samples): {class_dir}")
        loose = [f for f in split_dir.iterdir() if f.is_file() and f.name != ".gitkeep"]
        for f in loose:
            report["problems"].append(f"unlabeled file (not inside a class folder): {f}")
        report["splits"][split] = counts

    train_classes = set(report["splits"].get("train", {}))
    val_classes = set(report["splits"].get("val", {}))
    if train_classes != val_classes:
        report["problems"].append(
            f"class mismatch - only in train: {sorted(train_classes - val_classes)}, "
            f"only in val: {sorted(val_classes - train_classes)}"
        )

    duplicates = [paths for paths in hashes.values() if len(paths) > 1]
    for paths in duplicates:
        report["problems"].append(f"duplicate images: {paths}")
    report["classes"] = sorted(train_classes)
    report["duplicate_groups"] = len(duplicates)
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default="data")
    parser.add_argument("--json", help="optional path to save the report as JSON")
    args = parser.parse_args()

    report = inspect(Path(args.root))
    print(f"Dataset: {report['root']}")
    print(f"Classes ({len(report['classes'])}): {', '.join(report['classes'])}")
    for split, counts in report["splits"].items():
        total = sum(counts.values())
        print(f"\n{split} ({total} images)")
        for label, n in counts.items():
            print(f"  {label:<20} {n}")
    print(f"\nProblems found: {len(report['problems'])}")
    for problem in report["problems"][:50]:
        print(f"  - {problem}")

    if args.json:
        Path(args.json).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json).write_text(json.dumps(report, indent=2))
        print(f"\nReport saved to {args.json}")
    sys.exit(1 if report["problems"] else 0)


if __name__ == "__main__":
    main()
