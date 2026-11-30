"""Train the matcher with several settings and compare the runs (Story #77).

  python src/sweep_matcher.py --config config/training.yaml --sweep config/sweep.yaml

Every run starts from the card_matcher: section of the training config with the run's settings on
top. Runs are scored on val and the stress set only; the test photos are never read, so they can
still judge the one run that is chosen. Finished runs are skipped when the script is run again and
an interrupted one continues after its last pass (#74). The table is saved as
<RESULTS_DIR>/sweep-<name>/sweep.json.
"""
import argparse
import json
import logging
import os
import re
import sys
from pathlib import Path

import numpy as np
import yaml

sys.path.insert(0, str(Path(__file__).parent))
from card_matcher import (CardPredictor, DatasetError, DeviceError, embed,  # noqa: E402
                          load_dataset, pick_device)
from checkpoint import CheckpointError  # noqa: E402
from train_matcher import PROJECT_DIR, load_config, train  # noqa: E402

# Anything else (the data, the training cards, the seed) must be the same in every run.
TUNABLE = {"fine_tune_epochs", "learning_rate", "crop", "crop_scale_min", "photo_weight", "image_size",
           "threshold_percentile", "batch_size"}
log = logging.getLogger("sweep_matcher")


class SweepError(Exception):
    """The list of runs is unusable; nothing was trained."""


def check_runs(runs):
    if not runs:
        raise SweepError("the sweep has no runs")
    for name, settings in runs.items():
        if not re.fullmatch(r"[a-z0-9-]+", str(name)):
            raise SweepError(f"run name {name!r}: use only a-z, 0-9 and -")
        unknown = set(settings or {}) - TUNABLE
        if unknown:
            raise SweepError(f"run {name}: {', '.join(sorted(unknown))} can't be changed in a sweep")


def _scores(predictor, rows, batch_size):
    """Per photo: (right?, best score, the right card's score minus the best wrong card's, best wrong score)."""
    queries = embed(predictor.model, [p for p, _ in rows], predictor.image_size, batch_size, predictor.crop)
    out = []
    for (_, label), ranked in zip(rows, predictor.index.search(queries, len(predictor.index.cards))):
        own = next(s for c, s in ranked if c == label)
        wrong = next(s for c, s in ranked if c != label)
        out.append((ranked[0][0] == label, ranked[0][1], own - wrong, wrong))
    return out


def _measure(cfg, model_dir):
    ds = load_dataset(cfg["data_root"], cfg.get("train_photo_cards") or [])
    predictor = CardPredictor.load(model_dir)
    predictor.model.to(pick_device(cfg.get("device") or "auto"))
    t, batch, numbers = predictor.threshold, cfg.get("batch_size", 32), {}
    for split, rows in (("val", ds.splits["val"]), ("stress", ds.stress)):
        s = _scores(predictor, rows, batch)
        numbers |= {f"{split}_images": len(s),
                    f"{split}_right": sum(right for right, _, _, _ in s),
                    f"{split}_accepted": sum(right and best >= t for right, best, _, _ in s),
                    f"{split}_wrong_accepted": sum(not right and best >= t for right, best, _, _ in s),
                    f"{split}_margin": round(float(np.mean([m for _, _, m, _ in s])), 4) if s else None,
                    # As if the photo's own card were not in the index: another card would be accepted.
                    f"{split}_own_card_removed_accepted": sum(wrong >= t for _, _, _, wrong in s)}
    return numbers


def run_sweep(base, sweep):
    check_runs(sweep.get("runs"))
    results_root = Path(os.environ.get("RESULTS_DIR") or PROJECT_DIR / "results")
    models_root = Path(os.environ.get("MODEL_ARTIFACT_DIR") or PROJECT_DIR / "models")
    out = results_root / f"sweep-{sweep['name']}" / "sweep.json"
    done = {}
    if out.exists():
        done = {r["run"]: r for r in json.loads(out.read_text(encoding="utf-8"))["runs"]}
    for name, settings in sweep["runs"].items():
        if name in done and done[name]["settings"] != (settings or {}):
            raise SweepError(f"run {name} was already done with other settings; give the new one another name")
    table = []
    for name, settings in sweep["runs"].items():
        if name not in done:
            log.info("=== run %s: %s", name, settings or "the settings in the config")
            version = f"sweep-{sweep['name']}-{name}"
            cfg = {**base, **(settings or {}), "model_version": version, "skip_test": True, "export_onnx": False}
            results = train(cfg, overwrite=True)
            done[name] = {"run": name, "settings": settings or {}, "threshold": results["threshold"],
                          "threshold_source": results["threshold_source"], "device": results["device"],
                          "training_seconds": results["training_seconds"],
                          "last_epoch": (results["fine_tune_history"] or [None])[-1],
                          **_measure(cfg, models_root / version)}
        table.append(done[name])
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps({"runs": [done[n] for n in sweep["runs"] if n in done]}, indent=2), encoding="utf-8")
    return table


def choose(table):
    """The run with most right-and-accepted tuning photos, then stress images, then the widest margin.
    A run that accepts any wrong card (val, stress, or with the photo's own card removed) is out."""
    fit = [r for r in table if not (r["val_wrong_accepted"] or r["stress_wrong_accepted"]
                                    or r["stress_own_card_removed_accepted"])]
    return max(fit, key=lambda r: (r["val_accepted"], r["stress_accepted"], r["val_margin"]), default=None)


def main(argv=None):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "training.yaml")
    ap.add_argument("--sweep", type=Path, default=PROJECT_DIR / "config" / "sweep.yaml")
    a = ap.parse_args(argv)
    try:
        table = run_sweep(load_config(a.config), yaml.safe_load(a.sweep.read_text(encoding="utf-8")))
    except (SweepError, DatasetError, DeviceError, CheckpointError) as e:
        log.error("%s", e)
        return 1
    chosen = choose(table)
    print(json.dumps({"runs": table, "chosen": chosen and chosen["run"]}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
