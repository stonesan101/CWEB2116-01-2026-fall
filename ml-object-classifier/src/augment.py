"""Make phone-like copies of each reference card image (Stories #17 and #49).

  python src/augment.py --config config/dataset.yaml

TCGdex images are clean flat scans. `augment.profile` in the config picks the generator:
  phone-v1  (#17) the card on a random background with perspective tilt, rotation (up to
            15 degrees), brightness, contrast and color shifts, glare and blur.
  phone-v2  (#49) phone-v1's effects, plus at random: the card cut off by the frame edge,
            motion blur, sensor noise, a soft shadow, a warm or cool color cast, screen
            moire (photos of a monitor), a low-resolution resample and lower JPEG quality.
Each variant is saved as JPEG:
  augmented/<card_id>/<card_id>_augNN.jpg
and train.csv (path, card_id) listing every reference and augmented image:
the training split, and augment.json (profile, variants_per_card, seed).
Real phone photos are val/test only (check_photos.py); the #49 stress set
(make_stress_set.py) is never trained on either.

The output depends only on the seed and the card id, so re-running with the
same seed writes byte-identical files.
"""
import argparse
import csv
import json
import math
import shutil
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

from build_reference_set import PROJECT_DIR, load_config

CANVAS = (480, 640)  # portrait phone frame
MAX_ROTATION = 15
PROFILES = ("phone-v1", "phone-v2")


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


# ---------------------------------------------------------------------------
# phone-v2 effects (Story #49). Each takes an RGB image and a numpy Generator and
# returns a new RGB image of the same size; strength arguments default to a random draw.

def add_noise(img, rng, sigma=None):
    """Camera sensor noise: per-pixel Gaussian noise, mostly in brightness."""
    sigma = rng.uniform(4, 12) if sigma is None else sigma
    a = np.asarray(img, dtype=np.float32)
    luma = rng.normal(0, sigma, size=a.shape[:2] + (1,))
    chroma = rng.normal(0, sigma * 0.35, size=a.shape)
    return Image.fromarray(np.clip(a + luma + chroma, 0, 255).astype(np.uint8), "RGB")


def add_shadow(img, rng, strength=None):
    """A soft shadow (a hand or the phone) darkening the image toward one side."""
    strength = rng.uniform(0.3, 0.6) if strength is None else strength
    w, h = img.size
    angle = rng.uniform(0, 2 * math.pi)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    t = (xx / w - 0.5) * math.cos(angle) + (yy / h - 0.5) * math.sin(angle)
    t = (t - t.min()) / max(float(t.max() - t.min()), 1e-6)       # 0 (lit) .. 1 (shadow)
    edge = rng.uniform(0.2, 0.6)                                    # where the shadow starts
    t = np.clip((t - edge) / (1 - edge) * 2, 0, 1)
    factor = 1 - strength * t[..., None]
    a = np.asarray(img, dtype=np.float32) * factor
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")


def motion_blur(img, rng, length=None):
    """Camera shake: average the image along a short line at a random angle."""
    length = int(rng.integers(5, 12)) if length is None else length
    angle = rng.uniform(0, math.pi)
    a = np.asarray(img, dtype=np.float32)
    pad = length
    padded = np.pad(a, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
    h, w = a.shape[:2]
    out = np.zeros_like(a)
    for i in range(length):
        r = i - (length - 1) / 2
        dx, dy = int(round(r * math.cos(angle))), int(round(r * math.sin(angle)))
        out += padded[pad + dy:pad + dy + h, pad + dx:pad + dx + w]
    return Image.fromarray(np.clip(out / length, 0, 255).astype(np.uint8), "RGB")


def color_cast(img, rng, strength=None):
    """White balance off: a warm (red/yellow) or cool (blue) cast."""
    strength = rng.uniform(0.06, 0.15) if strength is None else strength
    sign = 1 if rng.random() < 0.5 else -1
    gains = np.array([1 + sign * strength, 1 + sign * strength * 0.3, 1 - sign * strength], dtype=np.float32)
    a = np.asarray(img, dtype=np.float32) * gains
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")


def moire(img, rng, strength=None):
    """Screen moire: the stripes a camera picks up from a monitor's pixel grid."""
    strength = rng.uniform(4, 10) if strength is None else strength
    w, h = img.size
    period = rng.uniform(3, 9)
    angle = rng.uniform(0, math.pi)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    phase = rng.uniform(0, 2 * math.pi)
    wave = np.sin(2 * math.pi * (xx * math.cos(angle) + yy * math.sin(angle)) / period + phase)
    a = np.asarray(img, dtype=np.float32) + strength * wave[..., None]
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")


def cut_off_position(card_size, rng, max_cut=0.2):
    """Top-left (x, y) for the card on the canvas so 5%..max_cut of it is outside the frame."""
    w, h = card_size
    cut = rng.uniform(0.05, max_cut * 0.95)
    if rng.random() < 0.5:   # cut on the left or right
        hidden = math.ceil(cut * w)
        x = -hidden if rng.random() < 0.5 else CANVAS[0] - w + hidden
        y = int(rng.integers(0, max(1, CANVAS[1] - h + 1)))
    else:                    # cut at the top or bottom
        hidden = math.ceil(cut * h)
        y = -hidden if rng.random() < 0.5 else CANVAS[1] - h + hidden
        x = int(rng.integers(0, max(1, CANVAS[0] - w + 1)))
    return x, y


def _background_v2(rng):
    frame = _background(rng)
    if rng.random() < 0.5:   # uneven room light across the table
        frame = add_shadow(frame, rng, rng.uniform(0.1, 0.4))
    return frame


def _variant_v2(card, rng, intensity=1.0):
    """phone-v2: phone-v1's geometry and lighting, plus the #49 effects. intensity > 1 is harder."""
    k = intensity
    card = card.convert("RGBA")
    scale = CANVAS[1] * rng.uniform(0.5, 0.85) / card.height
    w, h = round(card.width * scale), round(card.height * scale)
    card = card.resize((w, h), Image.LANCZOS)

    j = 0.15 * k
    dst = [(rng.uniform(0, j) * w, rng.uniform(0, j) * h),
           (w - rng.uniform(0, j) * w, rng.uniform(0, j) * h),
           (w - rng.uniform(0, j) * w, h - rng.uniform(0, j) * h),
           (rng.uniform(0, j) * w, h - rng.uniform(0, j) * h)]
    src = [(0, 0), (w, 0), (w, h), (0, h)]
    card = card.transform((w, h), Image.PERSPECTIVE, _perspective_coeffs(src, dst), Image.BICUBIC)
    card = card.rotate(rng.uniform(-20, 20) * min(k, 1.5), Image.BICUBIC, expand=True)

    frame = _background_v2(rng)
    if rng.random() < 0.35 * k:
        x, y = cut_off_position(card.size, rng, max_cut=min(0.2 * k, 0.35))
    else:
        x = int(rng.integers(0, max(1, CANVAS[0] - card.width)))
        y = int(rng.integers(0, max(1, CANVAS[1] - card.height)))
    frame.paste(card, (x, y), card)

    frame = ImageEnhance.Brightness(frame).enhance(rng.uniform(0.6, 1.3))
    frame = ImageEnhance.Contrast(frame).enhance(rng.uniform(0.7, 1.25))
    frame = ImageEnhance.Color(frame).enhance(rng.uniform(0.65, 1.3))
    if rng.random() < 0.6 * k:
        frame = color_cast(frame, rng)
    if rng.random() < 0.5 * k:
        frame = add_shadow(frame, rng)

    if rng.random() < 0.6:  # glare: a soft white ellipse
        glare = Image.new("L", CANVAS, 0)
        cx, cy = rng.uniform(0, CANVAS[0]), rng.uniform(0, CANVAS[1])
        rx, ry = rng.uniform(40, 160), rng.uniform(30, 120)
        ImageDraw.Draw(glare).ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=int(rng.integers(80, 200)))
        glare = glare.filter(ImageFilter.GaussianBlur(40))
        frame = Image.composite(Image.new("RGB", CANVAS, (255, 255, 255)), frame, glare)

    if rng.random() < 0.3 * k:
        frame = moire(frame, rng)
    if rng.random() < 0.35 * k:
        frame = motion_blur(frame, rng)
    else:
        radius = rng.uniform(0, 2.0)
        if radius > 0.3:
            frame = frame.filter(ImageFilter.GaussianBlur(radius))
    if rng.random() < 0.3 * k:  # a low-resolution camera or digital zoom
        f = rng.uniform(0.35, 0.7)
        small = frame.resize((max(1, round(CANVAS[0] * f)), max(1, round(CANVAS[1] * f))), Image.BILINEAR)
        frame = small.resize(CANVAS, Image.BILINEAR)
    if rng.random() < 0.7 * k:
        frame = add_noise(frame, rng)
    return frame, int(rng.integers(55, 93))


def generate(card, rng, profile, intensity=1.0):
    """(image, JPEG quality) for one copy of `card` with the given profile."""
    if profile == "phone-v1":
        return _variant(card, rng)
    if profile == "phone-v2":
        return _variant_v2(card, rng, intensity)
    raise ValueError(f"unknown augment profile {profile!r}; use one of {', '.join(PROFILES)}")


def check_profile(profile):
    if profile not in PROFILES:
        raise ValueError(f"unknown augment profile {profile!r}; use one of {', '.join(PROFILES)}")


def read_card_ids(root):
    with open(Path(root) / "manifest.csv", newline="", encoding="utf-8") as f:
        return [row["card_id"] for row in csv.DictReader(f)]


def _copies_per_card(root, variants, extra_variants, extra_sets=None):
    """{card_id: number of copies}; extra_variants gives more copies per rarity (#78), only to the cards
    of extra_sets when it is given (set 151 uses the same rarity names)."""
    with open(Path(root) / "manifest.csv", newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    sets = {row.get("set_id") or row["card_id"].rsplit("-", 1)[0] for row in rows}
    for s in extra_sets or ():
        if s not in sets:
            raise ValueError(f"extra_variants_sets: no card in manifest.csv is in set {s!r}")
    rarity = {row["card_id"]: row.get("rarity", "") for row in rows
              if extra_sets is None or (row.get("set_id") or row["card_id"].rsplit("-", 1)[0]) in extra_sets}
    all_rarities = {row.get("rarity", "") for row in rows}
    for name, count in (extra_variants or {}).items():
        if name not in all_rarities:
            raise ValueError(f"extra_variants: no card in manifest.csv has rarity {name!r}")
        if isinstance(count, bool) or not isinstance(count, int):
            raise ValueError(f"extra_variants: {name!r} needs a whole number of copies, not {count!r}")
        if count < variants:
            raise ValueError(f"extra_variants: {name!r} must get at least variants_per_card ({variants}) copies")
    return {row["card_id"]: (extra_variants or {}).get(rarity.get(row["card_id"]), variants) for row in rows}


def augment(data_root, variants, seed, profile="phone-v1", extra_variants=None, extra_sets=None):
    check_profile(profile)
    root = Path(data_root)
    card_ids = read_card_ids(root)
    copies = _copies_per_card(root, variants, extra_variants, extra_sets)  # checked before anything is written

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
            # The same stream as before: a card's first `variants` copies don't change (#78).
            for k in range(copies[card_id]):
                image, quality = generate(card, rng, profile)
                name = f"{card_id}_aug{k:02d}.jpg"
                image.save(out_dir / name, "JPEG", quality=quality)
                train.append([f"augmented/{card_id}/{name}", card_id])
                written += 1

    made = [c for c in card_ids if c not in missing]
    extra_cards = sum(copies[c] > variants for c in made)
    extra_images = sum(copies[c] - variants for c in made)
    # Training split: reference + augmented images. Real photos go to val/test only.
    with open(root / "train.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["path", "card_id"])
        w.writerows(train)
    info = {"profile": profile, "variants_per_card": variants, "seed": seed}
    if extra_variants:  # #78; without it augment.json stays as before
        info |= {"extra_variants": dict(extra_variants), "extra_variants_sets": extra_sets,
                 "extra_cards": extra_cards, "extra_images": extra_images}
    (root / "augment.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    return {"written": written, "missing": missing, "extra_cards": extra_cards, "extra_images": extra_images}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "dataset.yaml")
    ap.add_argument("--data-root", type=Path, help="overrides data_root from the config")
    a = ap.parse_args(argv)

    cfg = load_config(a.config, a.data_root)
    aug = cfg.get("augment", {})
    profile = aug.get("profile", "phone-v1")
    try:
        result = augment(cfg["data_root"], aug.get("variants_per_card", 5), aug.get("seed", 42), profile,
                         aug.get("extra_variants"), aug.get("extra_variants_sets"))
    except ValueError as e:
        print(e, file=sys.stderr)
        return 1
    print(f"Wrote {result['written']} {profile} images to {cfg['data_root'].name}/augmented")
    if result["extra_cards"]:
        print(f"extra_variants: {result['extra_images']} extra images for {result['extra_cards']} cards")
    if result["missing"]:
        print(f"Missing reference images (run build_reference_set.py first): {', '.join(result['missing'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
