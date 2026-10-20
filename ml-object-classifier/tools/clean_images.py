"""Clean raw photos: apply orientation, strip ALL metadata (EXIF/GPS), reject bad images.

Input : --source C:\\ml-data\\raw   (one folder per class)       -> never modified
Output: --dest   C:\\ml-data\\clean (same class folders, new RGB JPEGs, no metadata)
Report: --report CSV with file, class, status (kept/rejected/flagged), reason

Rules per image:
  1. Not an image / corrupt / .heic          -> rejected
  2. Exact duplicate (same SHA-256)          -> rejected
  3. Shorter side < --min-side (224 px)      -> rejected
  4. Blurry (variance of Laplacian < --blur-threshold) -> flagged (still written, review by hand)
  5. Kept images: exif_transpose FIRST, convert to RGB, longest side <= 1024, JPEG q92, no metadata

Usage:
  python tools\\clean_images.py --source C:\\ml-data\\raw --dest C:\\ml-data\\clean --report C:\\ml-data\\clean_report.csv
"""
import argparse
import csv
import hashlib
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError

EXTS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}


def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def laplacian_variance(img: Image.Image) -> float:
    g = np.asarray(img.convert("L"), dtype=np.float64)
    if g.shape[0] < 3 or g.shape[1] < 3:
        return 0.0
    lap = (-4 * g[1:-1, 1:-1] + g[:-2, 1:-1] + g[2:, 1:-1] + g[1:-1, :-2] + g[1:-1, 2:])
    return float(lap.var())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", required=True, type=Path)
    ap.add_argument("--dest", required=True, type=Path)
    ap.add_argument("--report", required=True, type=Path)
    ap.add_argument("--min-side", type=int, default=224)
    ap.add_argument("--max-side", type=int, default=1024)
    ap.add_argument("--blur-threshold", type=float, default=60.0)
    a = ap.parse_args()

    if not a.source.is_dir():
        sys.exit(f"source not found: {a.source}")
    if a.dest.exists():
        sys.exit(f"{a.dest} already exists. Use a new --dest or delete the old clean folder first.")
    classes = sorted(d for d in a.source.iterdir() if d.is_dir())
    if not classes:
        sys.exit("no class folders in source")

    rows, seen = [], {}
    summary = {}
    for cdir in classes:
        c = cdir.name
        summary[c] = {"kept": 0, "rejected": 0, "flagged": 0}
        for p in sorted(x for x in cdir.rglob("*") if x.is_file()):
            rel = f"{c}/{p.name}"

            def add(status, reason):
                rows.append([rel, c, status, reason])
                summary[c]["rejected" if status == "rejected" else status] += 1

            if p.suffix.lower() not in EXTS:
                add("rejected", f"unsupported file type {p.suffix.lower() or '(none)'}")
                continue
            try:
                with Image.open(p) as im:
                    im.verify()
                with Image.open(p) as im:
                    im = ImageOps.exif_transpose(im)  # orientation BEFORE metadata is dropped
                    im = im.convert("RGB")
            except (UnidentifiedImageError, OSError, SyntaxError, ValueError):
                add("rejected", "not an image or corrupt")
                continue
            digest = sha256(p)
            if digest in seen:
                add("rejected", f"exact duplicate of {seen[digest]}")
                continue
            seen[digest] = rel
            w, h = im.size
            if min(w, h) < a.min_side:
                add("rejected", f"too small ({w}x{h}, shorter side < {a.min_side})")
                continue
            score = laplacian_variance(im)
            if max(w, h) > a.max_side:
                scale = a.max_side / max(w, h)
                im = im.resize((round(w * scale), round(h * scale)), Image.LANCZOS)
            out = a.dest / c / (p.stem + ".jpg")
            out.parent.mkdir(parents=True, exist_ok=True)
            im.save(out, "JPEG", quality=92)  # new image: no exif/gps/icc passed through
            if score < a.blur_threshold:
                add("flagged", f"blurry (laplacian variance {score:.1f} < {a.blur_threshold})")
            else:
                add("kept", f"sharpness {score:.1f}")

    a.report.parent.mkdir(parents=True, exist_ok=True)
    with open(a.report, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["file", "class", "status", "reason"])
        w.writerows(rows)

    print(f"{'class':32} {'kept':>6} {'flagged':>8} {'rejected':>9}")
    for c, s in summary.items():
        print(f"{c:32} {s['kept']:>6} {s['flagged']:>8} {s['rejected']:>9}")
    print(f"\nReport: {a.report}\nFlagged photos were still written to {a.dest} - review them by hand.")


if __name__ == "__main__":
    main()
