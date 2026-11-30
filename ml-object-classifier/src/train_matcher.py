"""Build and evaluate the card matcher on the #17 card dataset (Story #47).

Usage: python src/train_matcher.py --config config/training.yaml [--overwrite]

Reads the `card_matcher:` section of the config. Steps:
  1. Load and check manifest.csv + train/val/test.csv (stops before any work on bad data).
  2. Optionally fine-tune the backbone on the training images (fine_tune_epochs), then
     embed every training image and save the reference index.
  3. Validation: top-1/top-5 accuracy, and the "unknown" threshold from correct matches.
  4. Test: scored once with the chosen model and threshold.
  4b. Stress (#49): if stress.csv exists, every card's synthetic stress images are scored
      per card (weak cards, confusions), after test and with the same threshold.
  5. Save backbone.pt, index.npy, labels.json, matcher.json (+ backbone.onnx) under
     MODEL_ARTIFACT_DIR/<version> and training_results.json under RESULTS_DIR/<version>.
"""
import argparse
import hashlib
import json
import logging
import os
import random
import shutil
import stat
import sys
import time
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import torch
import yaml

sys.path.insert(0, str(Path(__file__).parent))
from card_matcher import (CardIndex, DatasetError, build_backbone, embed, evaluate,  # noqa: E402
                          fine_tune, load_dataset, per_card_report, per_set_report, pick_threshold,
                          set_of)

PROJECT_DIR = Path(__file__).resolve().parents[1]
log = logging.getLogger("train_matcher")


class VersionExists(Exception):
    """The configured model version was already trained."""


def _set_seed(seed):
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)


def _secure_dir(path):
    path.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path, stat.S_IRWXU)  # owner-only (0700)
    except OSError:
        pass


def _secure_files(folder):
    for p in folder.iterdir():
        try:
            os.chmod(p, stat.S_IRUSR | stat.S_IWUSR)  # 0600
        except OSError:
            pass


def _sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _peak_memory_mb():
    """Highest memory use of this process so far, in MB (None if the OS doesn't say)."""
    try:
        if os.name == "nt":
            import ctypes
            from ctypes import wintypes

            class Counters(ctypes.Structure):  # PROCESS_MEMORY_COUNTERS
                _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD)] + [
                    (name, ctypes.c_size_t) for name in (
                        "PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage", "QuotaPagedPoolUsage",
                        "QuotaPeakNonPagedPoolUsage", "QuotaNonPagedPoolUsage", "PagefileUsage",
                        "PeakPagefileUsage")]

            counters = Counters(cb=ctypes.sizeof(Counters))
            kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
            kernel32.GetCurrentProcess.restype = wintypes.HANDLE
            kernel32.K32GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD]
            if not kernel32.K32GetProcessMemoryInfo(kernel32.GetCurrentProcess(), ctypes.byref(counters),
                                                    counters.cb):
                return None
            return round(counters.PeakWorkingSetSize / 2**20)
        import resource
        peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        return round(peak / (2**20 if sys.platform == "darwin" else 2**10))
    except (ImportError, OSError, AttributeError):
        return None


def _eval_source_by_set(ds):
    """real_photos for sets with a cleaned real photo in val or test, otherwise synthetic (#73)."""
    real = {set_of(c) for split in ("val", "test") for p, c in ds.splits[split] if "photos_clean" in p.parts}
    return {s: "real_photos" if s in real else "synthetic" for s in sorted({set_of(c) for c in ds.names})}


def _export_onnx(model, image_size, path):
    try:
        dummy = torch.zeros(1, 3, image_size, image_size)
        torch.onnx.export(model, (dummy,), str(path), input_names=["image"], output_names=["embedding"],
                          dynamic_shapes=({0: torch.export.Dim("batch")},))
        return path.name
    except Exception as e:  # ONNX is optional; the PyTorch model is still saved
        log.warning("ONNX export failed (%s); continuing without it", type(e).__name__)
        return None


def train(cfg, overwrite=False):
    start = time.time()
    version = cfg["model_version"]
    model_dir = Path(os.environ.get("MODEL_ARTIFACT_DIR") or PROJECT_DIR / "models") / version
    results_dir = Path(os.environ.get("RESULTS_DIR") or PROJECT_DIR / "results") / version
    if (model_dir.exists() or results_dir.exists()) and not overwrite:
        raise VersionExists(f"{version} already exists; bump model_version in the config or pass --overwrite")

    train_photo_cards = sorted(set(cfg.get("train_photo_cards") or []))
    ds = load_dataset(cfg["data_root"], train_photo_cards)
    counts = {split: len(rows) for split, rows in ds.splits.items()}
    if ds.train_photos:
        counts["train_photos"] = ds.train_photos  # included in "train"
    if ds.stress:
        counts["stress"] = len(ds.stress)
    log.info("Dataset: %d cards, %d train / %d val / %d test images (eval: %s)",
             len(ds.names), counts["train"], counts["val"], counts["test"], ds.eval_source)

    _set_seed(cfg.get("seed", 42))
    size, batch = cfg.get("image_size", 224), cfg.get("batch_size", 32)
    model = build_backbone(cfg.get("architecture", "resnet18"), cfg.get("pretrained", True))
    epochs = int(cfg.get("fine_tune_epochs", 0))
    history = fine_tune(model, ds.splits["train"], epochs, size, batch,
                        cfg.get("learning_rate", 1e-4), cfg.get("seed", 42))

    def embed_split(split):
        rows = ds.splits[split]
        return embed(model, [p for p, _ in rows], size, batch), [c for _, c in rows]

    train_emb, train_labels = embed_split("train")
    index = CardIndex(train_emb, train_labels, {c: ds.names[c] for c in sorted(set(train_labels))})
    log.info("Indexed %d training images", len(train_labels))

    val_emb, val_labels = embed_split("val")
    val = evaluate(index, val_emb, val_labels)
    if cfg.get("threshold") is not None:
        threshold, threshold_source = float(cfg["threshold"]), "config"
    else:
        threshold, threshold_source = pick_threshold(val["correct_scores"], val["wrong_scores"],
                                                     cfg.get("threshold_percentile", 5))
    log.info("Validation: top-1 %.4f, top-5 %.4f, threshold %.4f (%s)",
             val["top1"], val["top5"], threshold, threshold_source)

    test_emb, test_labels = embed_split("test")
    test = evaluate(index, test_emb, test_labels)
    unknown = sum(s < threshold for s in test["correct_scores"])
    log.info("Test: top-1 %.4f, top-5 %.4f, %d correct matches below the threshold",
             test["top1"], test["top5"], unknown)

    stress = {}
    if ds.stress:
        stress_emb = embed(model, [p for p, _ in ds.stress], size, batch)
        stress = per_card_report(index, stress_emb, [c for _, c in ds.stress], threshold, "stress")
        log.info("Stress: top-1 %.4f, top-5 %.4f, %d weak cards", stress["stress_top1"],
                 stress["stress_top5"], len(stress["stress_weak_cards"]))

    for folder in (model_dir, results_dir):
        if folder.exists():
            shutil.rmtree(folder)
        _secure_dir(folder)
    torch.save(model.state_dict(), model_dir / "backbone.pt")
    index.save(model_dir)
    onnx_name = _export_onnx(model, size, model_dir / "backbone.onnx") if cfg.get("export_onnx", True) else None
    meta = {"model_version": version, "architecture": cfg.get("architecture", "resnet18"), "image_size": size,
            "threshold": threshold, "train_photo_cards": train_photo_cards, "embedding": "L2-normalised, cosine similarity", "onnx": onnx_name,
            "mean": [0.485, 0.456, 0.406], "std": [0.229, 0.224, 0.225]}
    (model_dir / "matcher.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    _secure_files(model_dir)

    results = {
        "model_version": version,
        "dataset_version": cfg.get("dataset_version", ""),
        "manifest_sha256": ds.manifest_sha256,
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "eval_source": ds.eval_source,
        "architecture": meta["architecture"],
        "pretrained": bool(cfg.get("pretrained", True)),
        "image_size": size,
        "seed": cfg.get("seed", 42),
        "augment_profile": ds.augment.get("profile"),
        "variants_per_card": ds.augment.get("variants_per_card"),
        "fine_tune_epochs": epochs,
        "fine_tune_history": history,
        "card_count": len(ds.names),
        "card_counts_by_set": dict(sorted(Counter(map(set_of, ds.names)).items())),
        "eval_source_by_set": _eval_source_by_set(ds),
        "image_counts": counts,
        "train_photo_cards": train_photo_cards,
        "val_top1": round(val["top1"], 4),
        "val_top5": round(val["top5"], 4),
        "test_top1": round(test["top1"], 4),
        "test_top5": round(test["top5"], 4),
        "val_by_set": per_set_report(val, val_labels, threshold),
        "test_by_set": per_set_report(test, test_labels, threshold),
        "threshold": round(threshold, 6),
        "threshold_source": threshold_source,
        "test_misses": test["misses"],
        "test_correct_but_unknown": unknown,
        **stress,
        "training_seconds": round(time.time() - start, 1),
        "peak_memory_mb": _peak_memory_mb(),
        "model_sha256": _sha256(model_dir / "backbone.pt"),
        "index_sha256": _sha256(model_dir / "index.npy"),
    }
    (results_dir / "training_results.json").write_text(json.dumps(results, indent=2), encoding="utf-8")
    _secure_files(results_dir)
    log.info("Saved %s (model sha256 %s)", version, results["model_sha256"][:16])
    return results


def load_config(path):
    with open(path, encoding="utf-8") as f:
        cfg = yaml.safe_load(f)["card_matcher"]
    root = Path(cfg["data_root"])
    cfg["data_root"] = root if root.is_absolute() else PROJECT_DIR / root
    return cfg


def main(argv=None):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", type=Path, default=PROJECT_DIR / "config" / "training.yaml")
    ap.add_argument("--overwrite", action="store_true", help="replace an existing model version")
    a = ap.parse_args(argv)
    try:
        results = train(load_config(a.config), overwrite=a.overwrite)
    except (DatasetError, VersionExists) as e:
        log.error("%s", e)
        return 1
    print(json.dumps({k: v for k, v in results.items() if k != "test_misses"}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
