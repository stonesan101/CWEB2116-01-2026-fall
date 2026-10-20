"""Story #18 tests: the initial model training pipeline (src/train.py, dataset.py, validate.py).

Run (from the ml-object-classifier folder, venv active):  python -m pytest tests/test_story18_training.py -v
Works without pytest too:                                 python -m unittest tests.test_story18_training -v
Uses a tiny generated dataset (random colour images, 2 classes) and a non-pretrained ResNet18 on CPU,
so the whole file runs in about a minute and needs no downloads.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
import yaml
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
TRAIN = ROOT / "src" / "train.py"
DATASET = ROOT / "src" / "dataset.py"


def make_split(base, classes=("red", "blue"), n_train=8, n_val=4, size=64):
    """Two easy classes: reddish vs bluish noise images."""
    rng = np.random.default_rng(0)
    for split, n in (("train", n_train), ("val", n_val)):
        for ci, c in enumerate(classes):
            d = base / split / c
            d.mkdir(parents=True, exist_ok=True)
            for i in range(n):
                arr = rng.integers(0, 80, (size, size, 3), dtype=np.uint8)
                arr[:, :, 0 if ci == 0 else 2] += 150
                Image.fromarray(arr).save(d / f"{c}_{split}_{i}.png")


def write_config(path, base, version="object-classifier-test-v0.0.1", epochs=2):
    cfg = {
        "model_version": version,
        "dataset_version": "tiny-generated-v1",
        "data": {"train_dir": str(base / "train"), "val_dir": str(base / "val"),
                 "image_size": 64, "num_workers": 0, "check_dataset": True},
        "model": {"architecture": "resnet18", "pretrained": False},
        "training": {"epochs": epochs, "batch_size": 8, "learning_rate": 0.001,
                     "weight_decay": 0.0001, "seed": 42, "device": "cpu"},
        "output": {"models_dir": "models", "results_dir": "results", "export_onnx": False},
    }
    path.write_text(yaml.safe_dump(cfg))


def run_train(config, models, results, *extra):
    env = dict(os.environ, MODEL_ARTIFACT_DIR=str(models), RESULTS_DIR=str(results))
    return subprocess.run([sys.executable, str(TRAIN), "--config", str(config), *extra],
                          capture_output=True, text=True, env=env, cwd=ROOT)


class TrainedOnce(unittest.TestCase):
    """One real training run shared by the positive tests (keeps the suite fast)."""

    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        cls.tmp = Path(cls._tmp.name)
        make_split(cls.tmp / "data")
        cls.cfg = cls.tmp / "cfg.yaml"
        write_config(cls.cfg, cls.tmp / "data")
        cls.models, cls.results = cls.tmp / "models", cls.tmp / "results"
        cls.run1 = run_train(cls.cfg, cls.models, cls.results)
        cls.version = "object-classifier-test-v0.0.1"
        cls.res_path = cls.results / cls.version / "training_results.json"
        cls.model_path = cls.models / cls.version / "model.pt"

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    # T1  AC: training script works / model trains without error
    def test_T1_training_script_runs_without_error(self):
        self.assertEqual(self.run1.returncode, 0, self.run1.stderr[-2000:])
        self.assertNotIn("Traceback", self.run1.stderr)

    # T2  AC: validation runs
    def test_T2_validation_runs_every_epoch(self):
        res = json.loads(self.res_path.read_text())
        self.assertEqual(len(res["history"]), 2)
        for rec in res["history"]:
            self.assertIn("val_loss", rec)
            self.assertTrue(0.0 <= rec["val_accuracy"] <= 1.0)
        self.assertIn("per_class_report", res)
        self.assertEqual(len(res["confusion_matrix"]), 2)

    # T3  AC: accuracy recorded
    def test_T3_accuracy_and_loss_are_recorded(self):
        res = json.loads(self.res_path.read_text())
        for key in ("training_accuracy", "validation_accuracy", "training_loss", "validation_loss"):
            self.assertIsInstance(res[key], float, key)
        self.assertTrue(0.0 <= res["validation_accuracy"] <= 1.0)

    # T4  AC: model saved (and loads)
    def test_T4_model_is_saved_and_loads(self):
        import torch
        self.assertTrue(self.model_path.is_file())
        ckpt = torch.load(self.model_path, map_location="cpu", weights_only=True)
        self.assertEqual(ckpt["classes"], ["blue", "red"])
        self.assertIn("state_dict", ckpt)

    # T5  AC: model version assigned + results documented
    def test_T5_version_is_assigned_and_results_documented(self):
        res = json.loads(self.res_path.read_text())
        self.assertEqual(res["model_version"], self.version)
        self.assertEqual(res["dataset_version"], "tiny-generated-v1")
        for key in ("datetime_utc", "epochs", "batch_size", "learning_rate", "model_path", "dataset_content_hash"):
            self.assertIn(key, res)
        self.assertIn(self.version, str(self.model_path))

    # S1  security: artifact integrity - recorded SHA-256 matches the saved model
    def test_S1_recorded_sha256_matches_saved_model(self):
        res = json.loads(self.res_path.read_text())
        digest = hashlib.sha256(self.model_path.read_bytes()).hexdigest()
        self.assertEqual(res["model_sha256"], digest)

    # S3  security: the results file stores no dataset folder path and no image file names
    def test_S3_results_do_not_leak_image_paths(self):
        text = self.res_path.read_text()
        data_dir = json.dumps(str(self.tmp / "data"))[1:-1]  # as it would appear inside JSON
        self.assertNotIn(data_dir, text)
        self.assertNotIn(".png", text)

    # N1  negative: a model version is never silently overwritten
    def test_N1_existing_model_version_is_not_overwritten(self):
        before = self.model_path.read_bytes()
        r = run_train(self.cfg, self.models, self.results)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("already exists", r.stdout + r.stderr)
        self.assertEqual(before, self.model_path.read_bytes())


class FailureAndSecurityTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    # N2  negative: train and val must have the same class folders
    def test_N2_mismatched_class_folders_are_rejected(self):
        make_split(self.tmp / "data")
        (self.tmp / "data" / "val" / "blue").rename(self.tmp / "data" / "val" / "green")
        cfg = self.tmp / "cfg.yaml"
        write_config(cfg, self.tmp / "data", version="object-classifier-test-v0.0.2", epochs=1)
        r = run_train(cfg, self.tmp / "m", self.tmp / "r")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("must match", r.stdout + r.stderr)

    # N3  negative: a corrupt image is reported by the dataset check and training still works
    def test_N3_corrupt_image_is_reported_and_skipped(self):
        make_split(self.tmp / "data")
        bad = self.tmp / "data" / "train" / "red" / "broken.png"
        bad.write_bytes(b"this is not an image")
        cfg = self.tmp / "cfg.yaml"
        write_config(cfg, self.tmp / "data", version="object-classifier-test-v0.0.3", epochs=1)
        r = subprocess.run([sys.executable, str(DATASET), "--config", str(cfg)],
                           capture_output=True, text=True, cwd=ROOT)
        self.assertEqual(r.returncode, 0, r.stderr[-1500:])
        self.assertIn("red/broken.png", r.stdout)  # reported as corrupt, relative path only
        t = run_train(cfg, self.tmp / "m", self.tmp / "r")
        self.assertEqual(t.returncode, 0, t.stderr[-1500:])

    # N4  negative: fewer than 2 classes cannot be trained
    def test_N4_single_class_is_rejected(self):
        make_split(self.tmp / "data", classes=("only",))
        cfg = self.tmp / "cfg.yaml"
        write_config(cfg, self.tmp / "data", version="object-classifier-test-v0.0.4", epochs=1)
        r = run_train(cfg, self.tmp / "m", self.tmp / "r")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("at least 2 class", r.stdout + r.stderr)

    # S2  security: no credentials in training code or config; secrets are git-ignored
    def test_S2_no_credentials_in_code_and_secrets_are_gitignored(self):
        patterns = [r"(?i)password\s*=\s*['\"]", r"(?i)api[_-]?key\s*=\s*['\"]", r"(?i)secret\s*=\s*['\"]",
                    r"BEGIN (RSA|OPENSSH|PRIVATE) KEY", r"ghp_[A-Za-z0-9]{20,}", r"AKIA[0-9A-Z]{16}"]
        files = [*sorted((ROOT / "src").glob("*.py")), ROOT / "config" / "training.yaml"]
        for f in files:
            text = f.read_text(encoding="utf-8")
            for pat in patterns:
                self.assertIsNone(re.search(pat, text), f"{f.name} matches {pat}")
        ignore = (ROOT / ".gitignore").read_text()
        for entry in (".env", "*.pt", "*.onnx", "models/", "results/", "data/"):
            self.assertIn(entry, ignore)

    # S4  security: models are loaded with weights_only=True (no arbitrary pickle execution)
    def test_S4_models_are_loaded_with_weights_only(self):
        predict = (ROOT / "src" / "predict.py").read_text()
        self.assertIn("weights_only=True", predict)


if __name__ == "__main__":
    unittest.main()
