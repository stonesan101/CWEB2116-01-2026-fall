"""Generate a small synthetic image dataset for proving the training pipeline.

This is a PLACEHOLDER dataset (simple shapes). It exists so the pipeline can be
built and tested before the team's real scanned-object dataset is available.
Replace it by putting real images in data/train/<class>/ and data/val/<class>/.

Usage:
    python scripts/generate_sample_dataset.py --out data --train 300 --val 75
"""

import argparse
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

CLASSES = ["circle", "square", "triangle", "star"]
SIZE = 128


def random_color(rng: random.Random) -> tuple[int, int, int]:
    return tuple(rng.randint(0, 255) for _ in range(3))


def contrasting_color(rng: random.Random, bg: tuple[int, int, int]) -> tuple[int, int, int]:
    # Keep drawing until the shape is clearly visible against the background.
    while True:
        c = random_color(rng)
        if sum(abs(a - b) for a, b in zip(c, bg)) > 200:
            return c


def polygon_points(cx, cy, radius, sides, rotation, inner_ratio=None):
    points = []
    steps = sides * 2 if inner_ratio else sides
    for i in range(steps):
        r = radius * inner_ratio if inner_ratio and i % 2 else radius
        angle = rotation + 2 * math.pi * i / steps
        points.append((cx + r * math.cos(angle), cy + r * math.sin(angle)))
    return points


def draw_shape(label: str, rng: random.Random) -> Image.Image:
    bg = random_color(rng)
    img = Image.new("RGB", (SIZE, SIZE), bg)
    draw = ImageDraw.Draw(img)
    fg = contrasting_color(rng, bg)

    radius = rng.uniform(22, 44)
    cx = rng.uniform(radius + 4, SIZE - radius - 4)
    cy = rng.uniform(radius + 4, SIZE - radius - 4)
    rotation = rng.uniform(0, 2 * math.pi)

    if label == "circle":
        draw.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=fg)
    elif label == "square":
        draw.polygon(polygon_points(cx, cy, radius, 4, rotation), fill=fg)
    elif label == "triangle":
        draw.polygon(polygon_points(cx, cy, radius, 3, rotation), fill=fg)
    elif label == "star":
        draw.polygon(polygon_points(cx, cy, radius, 5, rotation, inner_ratio=0.45), fill=fg)
    else:
        raise ValueError(f"Unknown class: {label}")

    # A little blur and pixel noise so images look less "perfect", like camera scans.
    img = img.filter(ImageFilter.GaussianBlur(rng.uniform(0, 1.2)))
    pixels = img.load()
    for _ in range(SIZE * SIZE // 20):
        x, y = rng.randrange(SIZE), rng.randrange(SIZE)
        pixels[x, y] = random_color(rng)
    return img


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", default="data", help="output folder (default: data)")
    parser.add_argument("--train", type=int, default=300, help="training images per class")
    parser.add_argument("--val", type=int, default=75, help="validation images per class")
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()

    rng = random.Random(args.seed)
    out = Path(args.out)
    for split, count in (("train", args.train), ("val", args.val)):
        for label in CLASSES:
            folder = out / split / label
            folder.mkdir(parents=True, exist_ok=True)
            for i in range(count):
                draw_shape(label, rng).save(folder / f"{label}_{i:04d}.jpg", quality=90)
        print(f"{split}: {count} images x {len(CLASSES)} classes")
    print(f"Dataset written to {out.resolve()}")


if __name__ == "__main__":
    main()
