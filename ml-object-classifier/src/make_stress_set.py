"""Make the synthetic stress set: hard phone-v2 copies of every card, never trained on (Story #49).

  python src/make_stress_set.py --config config/dataset.yaml

Real photos only cover the cards someone photographed. The stress set gives every card in
manifest.csv a few phone-v2 copies with their own seed (`stress.seed`, which must differ from
`augment.seed`) and a higher `stress.intensity`, so train_matcher.py can score each card:
  stress/<card_id>/<card_id>_stressNN.jpg
  stress.csv (path, card_id)
Synthetic numbers are an estimate. E's real photos (val/test) stay the real-world check.
"""
import argparse
import csv
import shutil
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image

from augment import generate, read_card_ids
from build_reference_set import PROJECT_DIR, load_config

STRESS_STREAM = 49  # keeps the stress random stream apart from augment.py's, even for equal seeds


def make_stress_set(data_root, variants, seed, train_seed, intensity=1.25):
    if seed == train_seed:
        raise ValueError(f"stress seed {seed} equals the training seed; pick a different stress.seed")
    root = Path(data_root)
    out_root = root / "stress"
    if out_root.exists():
        shutil.rmtree(out_root)
    written, missing, rows = 0, [], []
    for card_id in read_card_ids(root):
        src = root / "reference" / f"{card_id}.png"
        if not src.exists():
            missing.append(card_id)
            continue
        rng = np.random.default_rng([seed, zlib.crc32(card_id.encode()), STRESS_STREAM])
        out_dir = out_root / card_id
        out_dir.mkdir(parents=True)
        with Image.open(src) as card:
            card.load()
            for k in range(variants):
                image, quality = generate(card, rng, "phone-v2", intensity)
                name = f"{card_id}_stress{k:02d}.jpg"
                image.save(out_dir / name, "JPEG", quality=quality)
                rows.append([f"stress/{card_id}/{name}", card_id])
                written += 1
    with open(root / "stress.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["path", "card_id"])
        w.writerows(rows)
    return {"written": written, "missing": missing}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "dataset.yaml")
    ap.add_argument("--data-root", type=Path, help="overrides data_root from the config")
    a = ap.parse_args(argv)

    cfg = load_config(a.config, a.data_root)
    stress = cfg.get("stress", {})
    try:
        result = make_stress_set(cfg["data_root"], stress.get("variants_per_card", 5), stress.get("seed", 1049),
                                 cfg.get("augment", {}).get("seed", 42), stress.get("intensity", 1.25))
    except ValueError as e:
        print(e, file=sys.stderr)
        return 1
    print(f"Wrote {result['written']} stress images to {cfg['data_root'].name}/stress")
    if result["missing"]:
        print(f"Missing reference images (run build_reference_set.py first): {', '.join(result['missing'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
