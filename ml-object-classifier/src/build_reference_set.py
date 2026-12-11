"""Build the card reference set from TCGdex (Story #17).

  python src/build_reference_set.py --config config/dataset.yaml

For every card in the configured sets this writes, under data_root:
  reference/<card_id>.png   one official card image per card (label = file name)
  manifest.csv              card_id, name, set, number, rarity, source URL, SHA-256, size
  skipped.csv               cards without a usable image, with the reason (also printed)
  summary.json              API, date pulled, counts (per set) and manifest SHA-256 for docs/DATASET.md

Images already on disk that still decode are not downloaded again. Nothing
written here belongs in Git; data_root defaults to the git-ignored data/ folder.
"""
import argparse
import csv
import hashlib
import io
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

import yaml
from PIL import Image, UnidentifiedImageError

from card_api import CardApiClient, CardApiError, CardNotFound

PROJECT_DIR = Path(__file__).resolve().parents[1]
MANIFEST_COLUMNS = ["card_id", "name", "set_id", "set_name", "number", "rarity",
                    "source_url", "sha256", "width", "height"]


def load_config(path, data_root=None):
    """Read the dataset config; relative paths are relative to ml-object-classifier/."""
    with open(path, encoding="utf-8") as f:
        cfg = yaml.safe_load(f)
    root = Path(data_root or cfg["data_root"])
    cfg["data_root"] = root if root.is_absolute() else PROJECT_DIR / root
    return cfg


def _decode(data):
    """(PNG bytes, width, height) for image bytes, or None if they are not an image."""
    try:
        with Image.open(io.BytesIO(data)) as im:
            im.load()
            if im.format == "PNG":
                return data, im.width, im.height
            buf = io.BytesIO()
            im.convert("RGBA" if "A" in im.getbands() else "RGB").save(buf, "PNG")
            return buf.getvalue(), im.width, im.height
    except (UnidentifiedImageError, OSError, SyntaxError, ValueError):
        return None


def _write_csv(path, header, rows):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        w.writerows(rows)


def build(cfg, client, now=None):
    root = Path(cfg["data_root"])
    ref_dir = root / "reference"
    ref_dir.mkdir(parents=True, exist_ok=True)
    now = now or datetime.now(timezone.utc)

    manifest, skipped, per_set, images, skipped_per_set = [], [], {}, {}, {}
    for set_id in cfg["sets"]:
        try:
            cards = client.get_set_cards(set_id)
        except CardNotFound as e:
            raise CardNotFound(f"set {set_id}: {e}; check the ids under sets: in the dataset config") from e
        except CardApiError as e:
            raise CardApiError(f"set {set_id}: {e}") from e
        per_set[set_id] = len(cards)
        images_before, skipped_before, failed = len(manifest), len(skipped), 0
        for card in cards:
            if not card.image_url:
                skipped.append([card.id, "no image in API"])
                continue
            out = ref_dir / f"{card.id}.png"
            decoded = _decode(out.read_bytes()) if out.exists() else None
            if decoded is None:
                try:
                    decoded = _decode(client.download(card.image_url))
                except CardApiError as e:
                    skipped.append([card.id, f"download failed: {e}"])
                    failed += 1
                    continue
                if decoded is None:
                    skipped.append([card.id, "image could not be decoded"])
                    continue
                out.write_bytes(decoded[0])
            png, width, height = decoded
            manifest.append([card.id, card.name, card.set_id, card.set_name, card.number, card.rarity,
                             card.image_url, hashlib.sha256(png).hexdigest(), width, height])
        images[set_id] = len(manifest) - images_before
        skipped_per_set[set_id] = len(skipped) - skipped_before
        if failed and not images[set_id]:
            raise CardApiError(f"set {set_id}: every image download failed, is the image host reachable? "
                               f"({skipped[-1][1]})")

    manifest.sort(key=lambda r: r[0])
    skipped.sort(key=lambda r: r[0])
    _write_csv(root / "manifest.csv", MANIFEST_COLUMNS, manifest)
    _write_csv(root / "skipped.csv", ["card_id", "reason"], skipped)

    summary = {
        "dataset_version": cfg.get("dataset_version", ""),
        "api": client.base_url,
        "pulled_at": now.isoformat(),
        "sets": per_set,
        "images": images,
        "skipped": skipped_per_set,
        "card_count": sum(per_set.values()),
        "image_count": len(manifest),
        "skipped_count": len(skipped),
        "manifest_sha256": hashlib.sha256((root / "manifest.csv").read_bytes()).hexdigest(),
    }
    (root / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    return summary


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "dataset.yaml")
    ap.add_argument("--data-root", type=Path, help="overrides data_root from the config")
    a = ap.parse_args(argv)

    cfg = load_config(a.config, a.data_root)
    api = cfg.get("api", {})
    client = CardApiClient(cache_dir=cfg["data_root"] / ".cache",
                           timeout=api.get("timeout_seconds", 10.0),
                           max_retries=api.get("max_retries", 3))
    try:
        summary = build(cfg, client)
    except CardApiError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    print(json.dumps(summary, indent=2))
    with open(cfg["data_root"] / "skipped.csv", newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            print(f"Skipped {row['card_id']}: {row['reason']}")
    print(f"\nReference set written to {cfg['data_root']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
