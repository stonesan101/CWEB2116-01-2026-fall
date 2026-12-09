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
import shutil
import sys
from pathlib import Path

import numpy as np
import yaml

sys.path.insert(0, str(Path(__file__).parent))
from card_matcher import (CardPredictor, DatasetError, DeviceError, embed,  # noqa: E402
                          load_dataset, pick_device, set_of)
from checkpoint import CheckpointError  # noqa: E402
from train_matcher import PROJECT_DIR, load_config, train  # noqa: E402

# Anything else (the data, the photo training cards, the seed) must be the same in every run. trained_subset (#84)
# is the one way to change which cards are trained on.
TUNABLE = {"trained_subset", "fine_tune_epochs", "learning_rate", "crop", "crop_scale_min", "photo_weight", "image_size",
           "threshold_percentile", "batch_size", "architecture", "embed_dim"}
BASE_ONLY = {"data_root"}  # may be set for all runs in the sweep's base:, not per run (#79)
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


def check_base(base):
    unknown = set(base or {}) - TUNABLE - BASE_ONLY
    if unknown:
        raise SweepError(f"base: {', '.join(sorted(unknown))} can't be set in a sweep")


def v04_rows(rows, variants):
    """train.csv rows with at most `variants` augmented copies per card (#79: v0.4.0's training list from
    #78's data, whose first 20 copies are byte-identical)."""
    return [r for r in rows if not (m := re.search(r"_aug(\d+)\.\w+$", r[0])) or int(m.group(1)) < variants]


def _scores(predictor, rows, batch_size):
    """Per photo: (right?, best score, the right card's score minus the best wrong card's, best wrong score)."""
    queries = embed(predictor.model, [p for p, _ in rows], predictor.image_size, batch_size, predictor.crop)
    out = []
    for (_, label), ranked in zip(rows, predictor.index.search(queries, len(predictor.index.cards))):
        own = next(s for c, s in ranked if c == label)
        wrong = next(s for c, s in ranked if c != label)
        out.append((ranked[0][0] == label, ranked[0][1], own - wrong, wrong))
    return out


def _measure(cfg, model_dir, score_crop=None, score_threshold=None):
    ds = load_dataset(cfg["data_root"], cfg.get("train_photo_cards") or [])
    predictor = CardPredictor.load(model_dir)
    predictor.model.to(pick_device(cfg.get("device") or "auto"))
    if score_crop is not None:  # e.g. score like v0.4.1, cropping when matching, whatever the run trained with
        predictor.crop = score_crop
    if score_threshold is not None:
        predictor.threshold = score_threshold
    t, batch, numbers = predictor.threshold, cfg.get("batch_size", 32), {}
    scored = {}
    for split, rows in (("val", ds.splits["val"]), ("stress", ds.stress)):
        s = _scores(predictor, rows, batch)
        scored[split] = s
        numbers |= {f"{split}_images": len(s),
                    f"{split}_right": sum(right for right, _, _, _ in s),
                    f"{split}_accepted": sum(right and best >= t for right, best, _, _ in s),
                    f"{split}_wrong_accepted": sum(not right and best >= t for right, best, _, _ in s),
                    f"{split}_margin": round(float(np.mean([m for _, _, m, _ in s])), 4) if s else None,
                    # As if the photo's own card were not in the index: another card would be accepted.
                    f"{split}_own_card_removed_accepted": sum(wrong >= t for _, _, _, wrong in s)}
    subset = json.loads((Path(model_dir) / "matcher.json").read_text(encoding="utf-8")).get("trained_subset")
    if subset:  # #84: the stress numbers again for the subset's set, trained and never-trained cards apart
        untrained = set(subset["untrained_cards"])
        groups = {g: {"images": 0, "right": 0, "accepted": 0, "wrong_accepted": 0} for g in ("trained", "never_trained")}
        for (_, label), (right, best, _, _) in zip(ds.stress, scored["stress"]):
            if set_of(label) != subset["set"]:
                continue
            g = groups["never_trained" if label in untrained else "trained"]
            g["images"] += 1
            g["right"] += right
            g["accepted"] += right and best >= t
            g["wrong_accepted"] += not right and best >= t
        numbers["stress_by_training"] = groups
    return numbers


def run_sweep(base, sweep):
    check_runs(sweep.get("runs"))
    check_base(sweep.get("base"))
    base = {**base, **(sweep.get("base") or {})}
    if "data_root" in (sweep.get("base") or {}):
        root = Path(sweep["base"]["data_root"])
        base["data_root"] = root if root.is_absolute() else PROJECT_DIR / root
    score_crop, score_threshold = sweep.get("score_crop"), sweep.get("score_threshold")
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
                          "score_crop": score_crop, "score_threshold": score_threshold,
                          **_measure(cfg, models_root / version, score_crop, score_threshold)}
        table.append(done[name])
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps({"runs": [done[n] for n in sweep["runs"] if n in done]}, indent=2), encoding="utf-8")
    return table


def choose(table, removed_limit=0):
    """The run with most right-and-accepted tuning photos, then stress images, then the widest margin.
    A run that accepts any wrong card is out, and so is one that accepts more than removed_limit images
    with their own card taken out of the index (what the current model accepts; 1 for v0.4.0)."""
    fit = [r for r in table if not (r["val_wrong_accepted"] or r["stress_wrong_accepted"]
                                    or r["stress_own_card_removed_accepted"] > removed_limit)]
    return max(fit, key=lambda r: (r["val_accepted"], r["stress_accepted"], r["val_margin"]), default=None)


def promote(sweep_name, run, version):
    """Give a run's model, exactly as it was scored, its own version (retraining would give another model)."""
    results_root = Path(os.environ.get("RESULTS_DIR") or PROJECT_DIR / "results")
    models_root = Path(os.environ.get("MODEL_ARTIFACT_DIR") or PROJECT_DIR / "models")
    source = f"sweep-{sweep_name}-{run}"
    if not (models_root / source / "matcher.json").is_file():
        raise SweepError(f"run {run} of sweep {sweep_name} has no model")
    if (models_root / version).exists() or (results_root / version).exists():
        raise SweepError(f"{version} already exists")
    shutil.copytree(models_root / source, models_root / version)
    meta_file = models_root / version / "matcher.json"
    meta = json.loads(meta_file.read_text(encoding="utf-8")) | {"model_version": version}
    meta_file.write_text(json.dumps(meta, indent=2), encoding="utf-8")
    results = json.loads((results_root / source / "training_results.json").read_text(encoding="utf-8"))
    (results_root / version).mkdir(parents=True)
    (results_root / version / "training_results.json").write_text(
        json.dumps(results | {"model_version": version, "promoted_from": source}, indent=2), encoding="utf-8")


def main(argv=None):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "training.yaml")
    ap.add_argument("--sweep", type=Path, default=PROJECT_DIR / "config" / "sweep.yaml")
    ap.add_argument("--promote", nargs=2, metavar=("RUN", "VERSION"),
                    help="give a finished run's model its own version instead of training")
    a = ap.parse_args(argv)
    try:
        sweep = yaml.safe_load(a.sweep.read_text(encoding="utf-8"))
        if a.promote:
            promote(sweep["name"], *a.promote)
            return 0
        table = run_sweep(load_config(a.config), sweep)
    except (SweepError, DatasetError, DeviceError, CheckpointError) as e:
        log.error("%s", e)
        return 1
    chosen = choose(table, sweep.get("removed_limit", 0))
    print(json.dumps({"runs": table, "chosen": chosen and chosen["run"]}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
