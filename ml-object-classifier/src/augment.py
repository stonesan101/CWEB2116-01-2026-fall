"""Make phone-like copies of each reference card image (Story #17).

  python src/augment.py --config config/dataset.yaml

TCGdex images are clean flat scans. Each variant puts the card on a random
background with perspective tilt, rotation (up to 15 degrees), brightness,
contrast and color shifts, glare and blur, then saves it as JPEG:
  augmented/<card_id>/<card_id>_augNN.jpg
and train.csv (path, card_id) listing every reference and augmented image:
the training split. Real phone photos are val/test only (check_photos.py).

The output depends only on the seed and the card id, so re-running with the
same seed writes byte-identical files.
"""
import argparse
import csv
import shutil
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

from build_reference_set import PROJECT_DIR, load_config

CANVAS = (480, 640)  # portrait phone frame
MAX_ROTATION = 15


def _perspective_coeffs(src, dst):
    """Coefficients for Image.transform(PERSPECTIVE) mapping dst corners back to src."""
    a = []
    for (x, y), (u, v) in zip(dst, src):
        a.append([x, y, 1, 0, 0, 0, -u * x, -u * y])
        a.append([0, 0, 0, x, y, 1, -v * x, -v * y])
    b = [c for point in src for c in point]
    return np.linalg.solve(np.array(a, dtype=np.float64), np.array(b, dtype=np.float64)).tolist()


def _background(rng):
    base = rng.integers(20, 236, size=3)
    noise = rng.normal(0, 12, size=(CANVAS[1] // 8, CANVAS[0] // 8, 1))
    tile = np.clip(base + noise, 0, 255).astype(np.uint8)
    return Image.fromarray(tile, "RGB").resize(CANVAS, Image.BILINEAR)


def _variant(card, rng):
    card = card.convert("RGBA")
    # Scale the card to fill 55-80% of the frame height.
    scale = CANVAS[1] * rng.uniform(0.55, 0.8) / card.height
    w, h = round(card.width * scale), round(card.height * scale)
    card = card.resize((w, h), Image.LANCZOS)

    # Perspective tilt: move each corner by up to 12% of the card size.
    j = 0.12
    dst = [(rng.uniform(0, j) * w, rng.uniform(0, j) * h),
           (w - rng.uniform(0, j) * w, rng.uniform(0, j) * h),
           (w - rng.uniform(0, j) * w, h - rng.uniform(0, j) * h),
           (rng.uniform(0, j) * w, h - rng.uniform(0, j) * h)]
    src = [(0, 0), (w, 0), (w, h), (0, h)]
    card = card.transform((w, h), Image.PERSPECTIVE, _perspective_coeffs(src, dst), Image.BICUBIC)
    card = card.rotate(rng.uniform(-MAX_ROTATION, MAX_ROTATION), Image.BICUBIC, expand=True)

    frame = _background(rng)
    x = int(rng.integers(0, max(1, CANVAS[0] - card.width)))
    y = int(rng.integers(0, max(1, CANVAS[1] - card.height)))
    frame.paste(card, (x, y), card)

    frame = ImageEnhance.Brightness(frame).enhance(rng.uniform(0.65, 1.3))
    frame = ImageEnhance.Contrast(frame).enhance(rng.uniform(0.75, 1.25))
    frame = ImageEnhance.Color(frame).enhance(rng.uniform(0.7, 1.3))

    if rng.random() < 0.6:  # glare: a soft white ellipse
        glare = Image.new("L", CANVAS, 0)
        cx, cy = rng.uniform(0, CANVAS[0]), rng.uniform(0, CANVAS[1])
        rx, ry = rng.uniform(40, 160), rng.uniform(30, 120)
        ImageDraw.Draw(glare).ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=int(rng.integers(80, 200)))
        glare = glare.filter(ImageFilter.GaussianBlur(40))
        frame = Image.composite(Image.new("RGB", CANVAS, (255, 255, 255)), frame, glare)

    radius = rng.uniform(0, 2.0)
    if radius > 0.3:
        frame = frame.filter(ImageFilter.GaussianBlur(radius))
    return frame, int(rng.integers(70, 95))


def augment(data_root, variants, seed):
    root = Path(data_root)
    with open(root / "manifest.csv", newline="", encoding="utf-8") as f:
        card_ids = [row["card_id"] for row in csv.DictReader(f)]

    out_root = root / "augmented"
    written, missing, train = 0, [], []
    for card_id in card_ids:
        src = root / "reference" / f"{card_id}.png"
        out_dir = out_root / card_id
        if out_dir.exists():
            shutil.rmtree(out_dir)
        if not src.exists():
            missing.append(card_id)
            continue
        rng = np.random.default_rng([seed, zlib.crc32(card_id.encode())])
        out_dir.mkdir(parents=True)
        train.append([f"reference/{card_id}.png", card_id])
        with Image.open(src) as card:
            card.load()
            for k in range(variants):
                image, quality = _variant(card, rng)
                name = f"{card_id}_aug{k:02d}.jpg"
                image.save(out_dir / name, "JPEG", quality=quality)
                train.append([f"augmented/{card_id}/{name}", card_id])
                written += 1

    # Training split: reference + augmented images. Real photos go to val/test only.
    with open(root / "train.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["path", "card_id"])
        w.writerows(train)
    return {"written": written, "missing": missing}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "dataset.yaml")
    ap.add_argument("--data-root", type=Path, help="overrides data_root from the config")
    a = ap.parse_args(argv)

    cfg = load_config(a.config, a.data_root)
    aug = cfg.get("augment", {})
    result = augment(cfg["data_root"], aug.get("variants_per_card", 5), aug.get("seed", 42))
    print(f"Wrote {result['written']} augmented images to {cfg['data_root'] / 'augmented'}")
    if result["missing"]:
        print(f"Missing reference images (run build_reference_set.py first): {', '.join(result['missing'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
