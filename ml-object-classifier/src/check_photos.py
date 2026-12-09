"""Check, clean and split the real phone photos of cards (Story #17).

  python src/check_photos.py --config config/dataset.yaml

Expected layout under data_root:
  photos/<card_id>/<initials>_<phone>_<nnn>.jpg   e.g. photos/sv03.5-025/es_pixel7_001.jpg

1. Check: every folder must be a card id from manifest.csv and every file must
   follow the naming pattern. Any problem stops the run (exit 1), nothing written.
2. Clean: apply EXIF orientation, drop ALL metadata (EXIF/GPS), RGB JPEG q92,
   longest side <= 1024 px. Corrupt, duplicate (SHA-256) and too-small
   (shorter side < 224 px) photos are rejected and listed in photos_report.csv.
3. Split by card into val and test with a fixed seed, so no card is in both. Each set is split
   on its own, so photos of a new set don't move the cards of another one (#73).
   Real photos are only for measuring the model, never for training, except those of the cards
   in photos.train_cards (#73): all their photos go to train, and none to val or test.
     photos_clean/val/<card_id>/...   photos_clean/test/<card_id>/...   photos_clean/train/<card_id>/...
     val.csv, test.csv, train_photos.csv (path, card_id) and splits.csv (card_id, split)
"""
import argparse
import csv
import hashlib
import random
import re
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageOps, UnidentifiedImageError

from build_reference_set import PROJECT_DIR, load_config

NAME_RE = re.compile(r"^[a-z]{2,4}_[a-z0-9]+_\d{3}\.(jpg|jpeg|png)$", re.IGNORECASE)


def _manifest_ids(root):
    with open(root / "manifest.csv", newline="", encoding="utf-8") as f:
        return {row["card_id"] for row in csv.DictReader(f)}


def _validate(photos_dir, known_ids):
    errors, files = [], []
    for folder in sorted(p for p in photos_dir.iterdir()):
        if not folder.is_dir():
            errors.append(f"{folder.name}: files must be inside a card id folder")
            continue
        if folder.name not in known_ids:
            errors.append(f"{folder.name}: card id not in manifest.csv")
        for p in sorted(x for x in folder.iterdir() if x.is_file()):
            if NAME_RE.match(p.name):
                files.append(p)
            else:
                errors.append(f"{folder.name}/{p.name}: name must look like <initials>_<phone>_<nnn>.jpg")
    if not files and not errors:
        errors.append(f"no photos found in {photos_dir}")
    return errors, files


MIN_PHOTOS_PER_CARD = 3  # the target in docs/DATASET.md; reported, not enforced


def _set_of(card_id):
    return card_id.rsplit("-", 1)[0]


def _split(card_ids, val_ratio, seed):
    splits = {}
    for set_id in sorted({_set_of(c) for c in card_ids}):
        splits.update(_split_one_set([c for c in card_ids if _set_of(c) == set_id], val_ratio, seed))
    return splits


def _split_one_set(card_ids, val_ratio, seed):
    ids = sorted(card_ids)
    random.Random(seed).shuffle(ids)
    n_val = round(len(ids) * val_ratio)
    if len(ids) >= 2:
        n_val = min(max(n_val, 1), len(ids) - 1)
    return {cid: ("val" if i < n_val else "test") for i, cid in enumerate(ids)}


def _by_set(kept_by_card):
    """Per set: cards, photos, people and phones (from the file names), and cards still short of photos."""
    report = {}
    for set_id in sorted({_set_of(c) for c in kept_by_card}):
        cards = {c: items for c, items in kept_by_card.items() if _set_of(c) == set_id}
        people, phones = zip(*(p.stem.lower().split("_")[:2] for items in cards.values() for p, _, _ in items))
        report[set_id] = {"cards": len(cards), "photos": sum(len(v) for v in cards.values()),
                          "people": len(set(people)), "phones": len(set(phones)),
                          "cards_under_3_photos": sorted(c for c, v in cards.items()
                                                         if len(v) < MIN_PHOTOS_PER_CARD)}
    return report


def check_photos(data_root, val_ratio=0.5, seed=42, min_side=224, max_side=1024, train_cards=()):
    root = Path(data_root)
    photos_dir = root / "photos"
    if not photos_dir.is_dir():
        return {"errors": [f"no photos found in {photos_dir}"], "kept": 0, "rejected": 0, "splits": {}}
    known_ids = _manifest_ids(root)
    errors, files = _validate(photos_dir, known_ids)
    errors += [f"train_cards: {c} is not in manifest.csv" for c in train_cards if c not in known_ids]
    if errors:
        return {"errors": errors, "kept": 0, "rejected": 0, "splits": {}}

    rows, seen, kept_by_card = [], {}, {}
    for p in files:
        card_id, rel = p.parent.name, f"{p.parent.name}/{p.name}"
        try:
            with Image.open(p) as im:
                im.verify()
            with Image.open(p) as im:
                im = ImageOps.exif_transpose(im).convert("RGB")  # orientation before metadata is dropped
        except (UnidentifiedImageError, OSError, SyntaxError, ValueError):
            rows.append([rel, card_id, "rejected", "not an image or corrupt"])
            continue
        digest = hashlib.sha256(p.read_bytes()).hexdigest()
        if digest in seen:
            rows.append([rel, card_id, "rejected", f"exact duplicate of {seen[digest]}"])
            continue
        seen[digest] = rel
        w, h = im.size
        if min(w, h) < min_side:
            rows.append([rel, card_id, "rejected", f"too small ({w}x{h}, shorter side < {min_side})"])
            continue
        if max(w, h) > max_side:
            s = max_side / max(w, h)
            im = im.resize((round(w * s), round(h * s)), Image.LANCZOS)
        kept_by_card.setdefault(card_id, []).append((p, im, rel))

    errors = [f"train_cards: {c} has no usable photo" for c in train_cards if c not in kept_by_card]
    if errors:
        return {"errors": errors, "kept": 0, "rejected": 0, "splits": {}}

    out_root = root / "photos_clean"
    if out_root.exists():
        shutil.rmtree(out_root)
    # Split first, then move the training cards out, so listing a card moves no other card.
    splits = {**_split(kept_by_card, val_ratio, seed), **{c: "train" for c in train_cards}}
    split_rows = {"val": [], "test": [], "train": []}
    for card_id, items in sorted(kept_by_card.items()):
        for p, im, rel in items:
            split = splits[card_id]
            out = out_root / split / card_id / (p.stem + ".jpg")
            out.parent.mkdir(parents=True, exist_ok=True)
            im.save(out, "JPEG", quality=92)  # a new image: no EXIF, GPS or ICC carried over
            rows.append([rel, card_id, "kept", split])
            split_rows[split].append([out.relative_to(root).as_posix(), card_id])
    for split, items in split_rows.items():
        name = "train_photos" if split == "train" else split  # train.csv belongs to augment.py
        with open(root / f"{name}.csv", "w", newline="", encoding="utf-8") as f:
            w = csv.writer(f, lineterminator="\n")
            w.writerow(["path", "card_id"])
            w.writerows(items)
    for split in ("val", "test"):
        (out_root / split).mkdir(parents=True, exist_ok=True)

    rows.sort(key=lambda r: r[0])
    with open(root / "photos_report.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["file", "card_id", "status", "reason"])
        w.writerows(rows)
    with open(root / "splits.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["card_id", "split"])
        w.writerows(sorted(splits.items()))

    kept = sum(len(v) for v in kept_by_card.values())
    return {"errors": [], "kept": kept, "rejected": len(rows) - kept, "splits": splits,
            "by_set": _by_set(kept_by_card)}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "dataset.yaml")
    ap.add_argument("--data-root", type=Path, help="overrides data_root from the config")
    a = ap.parse_args(argv)

    cfg = load_config(a.config, a.data_root)
    opts = cfg.get("photos", {})
    result = check_photos(cfg["data_root"], opts.get("val_ratio", 0.5), opts.get("seed", 42),
                          opts.get("min_side", 224), opts.get("max_side", 1024),
                          opts.get("train_cards") or [])
    if result["errors"]:
        print("Photo check failed; nothing was written:", file=sys.stderr)
        for e in result["errors"]:
            print(f"  {e}", file=sys.stderr)
        return 1
    counts = {s: sum(1 for v in result["splits"].values() if v == s) for s in ("val", "test", "train")}
    print(f"Kept {result['kept']} photos, rejected {result['rejected']} (see photos_report.csv)")
    print(f"Cards in val: {counts['val']}, in test: {counts['test']} (see splits.csv)")
    if counts["train"]:
        print(f"Cards in train: {counts['train']} (train_photos.csv)")
    for set_id, s in result["by_set"].items():
        print(f"{set_id}: {s['cards']} cards, {s['photos']} photos, {s['people']} people, {s['phones']} phones")
        if s["cards_under_3_photos"]:
            print(f"  fewer than {MIN_PHOTOS_PER_CARD} photos: {', '.join(s['cards_under_3_photos'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
