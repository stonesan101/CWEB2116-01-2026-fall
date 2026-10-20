"""Split a cleaned dataset into train / val / test, per class (stratified), keeping groups together.

Source: <source>/<class>/<initials>_<session>_<nnn>.jpg   (never modified)
Output: <dest>/train|val|test/<class>/<original file name>  and  <dest>/manifest.csv
        manifest columns: file, class, split, sha256

Grouping: all photos with the same "<initials>_<session>" prefix (e.g. ab_s1) form one group and
always land in the SAME split, so near-identical shots from one session never appear in both train
and test. Groups are shuffled with --seed, then whole groups are assigned to test, then val, then
train, trying to get close to --test-ratio / --val-ratio. A class needs >= 3 groups (4 recommended:
2 students x 2 sessions) so that every split is non-empty. Files not named like the rule are treated
as their own group (with a warning).

Refuses to run if <dest> already exists.

Usage:
  python split_dataset.py --source C:\\ml-data\\clean --dest C:\\ml-data\\poki-cards-v1 ^
      --val-ratio 0.15 --test-ratio 0.15 --seed 42
"""
import argparse
import csv
import hashlib
import random
import re
import shutil
import sys
from collections import defaultdict
from pathlib import Path

EXTS = {".jpg", ".jpeg", ".png"}
GROUP_RE = re.compile(r"^([a-z]+_s\d+)_")


def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def assign_groups(groups, n, val_ratio, test_ratio, rng):
    """groups: dict name -> list of files. Returns dict split -> list of files."""
    names = sorted(groups)
    rng.shuffle(names)
    out = {"train": [], "val": [], "test": []}
    remaining = list(names)
    for split, ratio in (("test", test_ratio), ("val", val_ratio)):
        target = n * ratio
        if not remaining:
            break
        # keep at least one group for each split still to be filled (incl. train)
        need_after = 1 if split == "val" else 2
        g = remaining.pop(0)
        out[split] += groups[g]
        while len(remaining) > need_after:
            cur = len(out[split])
            nxt = len(groups[remaining[0]])
            if abs(cur + nxt - target) < abs(cur - target):
                out[split] += groups[remaining.pop(0)]
            else:
                break
    for g in remaining:
        out["train"] += groups[g]
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", required=True, type=Path)
    ap.add_argument("--dest", required=True, type=Path)
    ap.add_argument("--val-ratio", type=float, default=0.15)
    ap.add_argument("--test-ratio", type=float, default=0.15)
    ap.add_argument("--seed", type=int, default=42)
    a = ap.parse_args()

    if not a.source.is_dir():
        sys.exit(f"source not found: {a.source}")
    if a.dest.exists():
        sys.exit(f"{a.dest} already exists - use a new --dest name or delete the old output folder.")
    if a.val_ratio <= 0 or a.test_ratio <= 0 or a.val_ratio + a.test_ratio >= 1:
        sys.exit("ratios must be > 0 and val + test < 1")
    classes = sorted(d for d in a.source.iterdir() if d.is_dir())
    if not classes:
        sys.exit("no class folders in source")

    rng = random.Random(a.seed)
    rows, counts, problems = [], {}, []
    for cdir in classes:
        files = sorted(p for p in cdir.iterdir() if p.is_file() and p.suffix.lower() in EXTS)
        groups = defaultdict(list)
        for p in files:
            m = GROUP_RE.match(p.name)
            if not m:
                print(f"WARNING: {cdir.name}/{p.name} does not follow <initials>_<session>_<nnn>; own group")
            groups[m.group(1) if m else p.name].append(p)
        if len(groups) < 3:
            problems.append(f"{cdir.name}: only {len(groups)} session group(s); need >= 3 (4 recommended). Take another session.")
            continue
        parts = assign_groups(groups, len(files), a.val_ratio, a.test_ratio, rng)
        counts[cdir.name] = {s: len(v) for s, v in parts.items()}
        counts[cdir.name]["groups"] = len(groups)
        for split, items in parts.items():
            for p in items:
                rows.append((p, cdir.name, split))
    if problems:
        sys.exit("\n".join(problems) + "\nNothing was written.")

    for p, c, split in rows:
        d = a.dest / split / c
        d.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, d / p.name)
    with open(a.dest / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["file", "class", "split", "sha256"])
        for p, c, split in sorted(rows, key=lambda r: (r[1], r[2], r[0].name)):
            w.writerow([f"{split}/{c}/{p.name}", c, split, sha256(p)])

    print(f"{'class':32} {'train':>6} {'val':>5} {'test':>5} {'groups':>7}")
    for c, s in counts.items():
        flag = "  <-- EMPTY SPLIT" if 0 in (s["train"], s["val"], s["test"]) else ""
        print(f"{c:32} {s['train']:>6} {s['val']:>5} {s['test']:>5} {s['groups']:>7}{flag}")
    print(f"\nSeed {a.seed}. Output: {a.dest}\\manifest.csv")


if __name__ == "__main__":
    main()
