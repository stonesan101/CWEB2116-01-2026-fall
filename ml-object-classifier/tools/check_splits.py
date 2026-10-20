"""Verify a split dataset. Exit code 1 if any problem is found.

Checks: counts per class per split (table); warns if a class has < 30 train, < 5 val or < 5 test
images; finds images (same SHA-256) that appear in more than one split; checks that every file in
manifest.csv exists and every image on disk is listed.

Usage:
  python tools\\check_splits.py --root C:\\ml-data\\poki-cards-v1
"""
import argparse
import csv
import hashlib
import sys
from collections import defaultdict
from pathlib import Path

EXTS = {".jpg", ".jpeg", ".png"}
MIN = {"train": 30, "val": 5, "test": 5}


def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", required=True, type=Path)
    a = ap.parse_args()
    root, problems = a.root, []

    on_disk = {}
    for split in ("train", "val", "test"):
        if not (root / split).is_dir():
            problems.append(f"missing folder {split}/")
            continue
        for p in (root / split).rglob("*"):
            if p.is_file() and p.suffix.lower() in EXTS:
                on_disk[p.relative_to(root).as_posix()] = (split, p.parent.name, p)

    counts = defaultdict(lambda: {"train": 0, "val": 0, "test": 0})
    for split, cls, _ in on_disk.values():
        counts[cls][split] += 1
    print(f"{'class':32} {'train':>6} {'val':>5} {'test':>5}")
    for cls in sorted(counts):
        c = counts[cls]
        print(f"{cls:32} {c['train']:>6} {c['val']:>5} {c['test']:>5}")
        for split, minimum in MIN.items():
            if c[split] < minimum:
                problems.append(f"{cls}: only {c[split]} {split} images (< {minimum})")

    # cross-split duplicates
    by_hash = defaultdict(set)
    for rel, (split, cls, p) in on_disk.items():
        by_hash[sha256(p)].add((split, rel))
    for h, items in by_hash.items():
        if len({s for s, _ in items}) > 1:
            problems.append(f"same image in several splits ({h[:12]}...): {sorted(r for _, r in items)}")

    # manifest consistency
    mpath = root / "manifest.csv"
    if not mpath.is_file():
        problems.append("manifest.csv missing")
    else:
        with open(mpath, newline="", encoding="utf-8") as f:
            listed = {r["file"]: r for r in csv.DictReader(f)}
        for rel in listed:
            if rel not in on_disk:
                problems.append(f"in manifest but missing on disk: {rel}")
        for rel in on_disk:
            if rel not in listed:
                problems.append(f"on disk but not in manifest: {rel}")

    if problems:
        print("\nPROBLEMS:")
        for p in problems:
            print(" -", p)
        sys.exit(1)
    print("\nOK: no problems found.")


if __name__ == "__main__":
    main()
