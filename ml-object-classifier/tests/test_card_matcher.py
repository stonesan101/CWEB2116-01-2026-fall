"""Story #47: train the card-recognition model (embedding + nearest reference) on the #17 dataset.

Runs on CPU with a tiny generated dataset (4 cards), pretrained: false and no network.
"""
import csv
import json
import logging
import re
from pathlib import Path

import numpy as np
import pytest
from PIL import Image, ImageDraw, ImageEnhance

torch = pytest.importorskip("torch")

ROOT = Path(__file__).resolve().parents[1]
CARDS = {"tst-001": "Alpha", "tst-002": "Beta", "tst-003": "Gamma", "tst-004": "Delta"}
PALETTE = {"tst-001": ((200, 40, 40), (250, 230, 60)), "tst-002": ((30, 90, 200), (240, 240, 240)),
           "tst-003": ((40, 160, 70), (20, 20, 20)), "tst-004": ((150, 60, 170), (250, 150, 30))}


def card_image(card_id, variant=0):
    """A distinct pattern per card; variants are slightly shifted and brightened."""
    bg, fg = PALETTE[card_id]
    im = Image.new("RGB", (120, 168), bg)
    d = ImageDraw.Draw(im)
    k = int(card_id[-1])
    for i in range(0, 168, 12 * k):
        d.rectangle((0, i, 120, i + 5 * k), fill=fg)
    d.ellipse((10 * k, 20, 10 * k + 40, 60), fill=fg)
    if variant:
        im = im.rotate(3 * variant, fillcolor=bg)
        im = ImageEnhance.Brightness(im).enhance(1 + 0.05 * variant)
    return im


def write_csv(path, header, rows):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        w.writerows(rows)


@pytest.fixture
def data_root(tmp_path):
    """Layout produced by #17: manifest, reference, augmented, photos_clean and split CSVs."""
    root = tmp_path / "card-ref"
    train, val, test = [], [], []
    root.mkdir(parents=True)
    write_csv(root / "manifest.csv",
              ["card_id", "name", "set_id", "set_name", "number", "rarity", "source_url", "sha256", "width", "height"],
              [[cid, name, "tst", "Test", cid[-3:], "Common", "", "", 120, 168] for cid, name in CARDS.items()])
    for cid in CARDS:
        (root / "reference").mkdir(exist_ok=True)
        card_image(cid).save(root / "reference" / f"{cid}.png")
        train.append([f"reference/{cid}.png", cid])
        aug = root / "augmented" / cid
        aug.mkdir(parents=True)
        for k in range(3):
            card_image(cid, k + 1).save(aug / f"{cid}_aug{k:02d}.jpg", quality=95)
            train.append([f"augmented/{cid}/{cid}_aug{k:02d}.jpg", cid])
    for split, rows, variant in (("val", val, 4), ("test", test, 5)):
        for cid in CARDS:
            folder = root / "photos_clean" / split / cid
            folder.mkdir(parents=True)
            card_image(cid, variant).save(folder / "es_pixel7_001.jpg", quality=90)
            rows.append([f"photos_clean/{split}/{cid}/es_pixel7_001.jpg", cid])
    write_csv(root / "train.csv", ["path", "card_id"], train)
    write_csv(root / "val.csv", ["path", "card_id"], val)
    write_csv(root / "test.csv", ["path", "card_id"], test)
    return root


@pytest.fixture
def cfg(data_root, tmp_path, monkeypatch):
    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "artifacts" / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "artifacts" / "results"))
    return {
        "model_version": "card-matcher-test",
        "dataset_version": "tcgdex-ref-test",
        "data_root": data_root,
        "architecture": "resnet18",
        "pretrained": False,
        "image_size": 64,
        "batch_size": 8,
        "seed": 42,
        "threshold": None,
        "threshold_percentile": 5,
        "fine_tune_epochs": 0,
        "export_onnx": True,
        "device": "cpu",  # GPU arithmetic isn't bit-identical from run to run
    }


@pytest.fixture
def trained(cfg):
    from train_matcher import train

    return train(cfg)


def model_dir(tmp_path, version="card-matcher-test"):
    return tmp_path / "artifacts" / "models" / version


def results_file(tmp_path, version="card-matcher-test"):
    return tmp_path / "artifacts" / "results" / version / "training_results.json"


# 1. Reads train/val/test.csv; labels are card ids, names from the manifest

def test_reads_split_csvs_with_card_ids_and_names(data_root):
    from card_matcher import load_dataset

    ds = load_dataset(data_root)

    assert len(ds.splits["train"]) == 16
    assert len(ds.splits["val"]) == 4 and len(ds.splits["test"]) == 4
    path, card_id = ds.splits["train"][0]
    assert path == data_root / "reference" / "tst-001.png"
    assert card_id == "tst-001"
    assert ds.names == CARDS
    assert ds.eval_source == "real_photos"


# 2. Bad data stops the run before any training

def test_missing_train_csv_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    (data_root / "train.csv").unlink()
    with pytest.raises(DatasetError, match="train.csv"):
        load_dataset(data_root)


def test_empty_train_csv_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    write_csv(data_root / "train.csv", ["path", "card_id"], [])
    with pytest.raises(DatasetError, match="train.csv has no rows"):
        load_dataset(data_root)


def test_missing_image_path_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    (data_root / "reference" / "tst-002.png").unlink()
    with pytest.raises(DatasetError, match="reference/tst-002.png"):
        load_dataset(data_root)


def test_unknown_card_id_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    with open(data_root / "val.csv", "a", newline="", encoding="utf-8") as f:
        f.write("photos_clean/val/tst-001/es_pixel7_001.jpg,tst-999\n")
    with pytest.raises(DatasetError, match="tst-999"):
        load_dataset(data_root)


def test_bad_data_creates_no_model(cfg, data_root, tmp_path):
    from card_matcher import DatasetError
    from train_matcher import train

    (data_root / "train.csv").unlink()
    with pytest.raises(DatasetError):
        train(cfg)
    assert not model_dir(tmp_path).exists()


# 3. Held-out augmented fallback when val/test are empty

def test_empty_val_and_test_fall_back_to_held_out_variants(data_root):
    from card_matcher import load_dataset

    write_csv(data_root / "val.csv", ["path", "card_id"], [])
    (data_root / "test.csv").unlink()

    ds = load_dataset(data_root)

    assert ds.eval_source == "synthetic"
    val = {(p.name, c) for p, c in ds.splits["val"]}
    test = {(p.name, c) for p, c in ds.splits["test"]}
    assert val == {(f"{c}_aug02.jpg", c) for c in CARDS}
    assert test == {(f"{c}_aug01.jpg", c) for c in CARDS}
    train_names = {p.name for p, _ in ds.splits["train"]}
    assert not train_names & {n for n, _ in val | test}
    assert {f"{c}.png" for c in CARDS} <= train_names


def test_real_photos_used_when_present(trained):
    assert trained["eval_source"] == "real_photos"


# 4. L2-normalised embedding index saved with labels

def test_index_embeddings_are_l2_normalised_and_match_labels(trained, tmp_path):
    out = model_dir(tmp_path)
    index = np.load(out / "index.npy")
    labels = json.loads((out / "labels.json").read_text(encoding="utf-8"))

    assert index.shape[0] == len(labels["card_ids"]) == 16
    assert np.allclose(np.linalg.norm(index, axis=1), 1.0, atol=1e-5)
    assert labels["names"] == CARDS


# 5. Top 5 predictions with names and scores; unknown below the threshold

def test_predict_returns_top5_with_names_and_scores(trained, tmp_path, data_root):
    from card_matcher import CardPredictor

    predictor = CardPredictor.load(model_dir(tmp_path))
    predictor.threshold = 0.0  # random-init weights in tests: check the shape, not the confidence
    result = predictor.predict(data_root / "photos_clean" / "test" / "tst-003" / "es_pixel7_001.jpg")

    assert len(result["top"]) == 4  # only 4 cards exist; top 5 caps at the card count
    assert [set(t) for t in result["top"]] == [{"card_id", "name", "score"}] * 4
    scores = [t["score"] for t in result["top"]]
    assert scores == sorted(scores, reverse=True)
    assert len({t["card_id"] for t in result["top"]}) == 4
    assert result["card_id"] == result["top"][0]["card_id"]
    assert result["top"][0]["name"] == CARDS[result["card_id"]]


def test_low_score_returns_unknown(trained, tmp_path, data_root):
    from card_matcher import CardPredictor

    predictor = CardPredictor.load(model_dir(tmp_path))
    predictor.threshold = 1.01  # nothing can reach this

    result = predictor.predict(data_root / "reference" / "tst-001.png")

    assert result["card_id"] == "unknown"
    assert result["top"]  # candidates are still returned


# 6. Same image gives the same prediction

def test_same_image_same_prediction(trained, tmp_path, data_root):
    from card_matcher import CardPredictor

    image = data_root / "photos_clean" / "val" / "tst-002" / "es_pixel7_001.jpg"
    first = CardPredictor.load(model_dir(tmp_path)).predict(image)
    second = CardPredictor.load(model_dir(tmp_path)).predict(image)

    assert first == second


# 7. Top-1/top-5 on val, threshold picked on val, test scored once

def test_evaluate_top1_top5():
    from card_matcher import CardIndex, evaluate

    index = CardIndex(np.eye(3, dtype=np.float32), ["a", "b", "c"], {"a": "A", "b": "B", "c": "C"})
    queries = np.array([[1, 0, 0], [0, 0.9, 0.1], [0.8, 0.6, 0]], dtype=np.float32)
    queries /= np.linalg.norm(queries, axis=1, keepdims=True)

    metrics = evaluate(index, queries, ["a", "b", "b"], k=2)

    assert metrics["top1"] == pytest.approx(2 / 3)
    assert metrics["top5"] == pytest.approx(1.0)
    assert metrics["misses"] == [{"card_id": "b", "predicted": "a"}]
    assert len(metrics["correct_scores"]) == 2
    # best score of any wrong card, per query
    assert metrics["wrong_scores"] == pytest.approx([0.0, 0.1104, 0.8], abs=1e-3)


def test_threshold_sits_in_the_gap_between_right_and_wrong_scores():
    from card_matcher import pick_threshold

    # Real photos score lower than synthetic ones: a percentile of correct scores alone
    # sits at the very bottom of a tiny val set and rejects good matches.
    assert pick_threshold([0.92, 0.95, 0.97], [0.80, 0.84], 5) == (pytest.approx(0.88), "validation margin")


def test_threshold_falls_back_to_percentile_when_scores_overlap():
    from card_matcher import pick_threshold

    threshold, source = pick_threshold([0.7, 0.9], [0.8], 5)
    assert threshold == pytest.approx(0.71)
    assert source == "validation p5"
    assert pick_threshold([], [0.5], 5) == (0.0, "validation p5")


def test_threshold_picked_from_val_and_test_scored_once(cfg, monkeypatch):
    import card_matcher
    import train_matcher

    calls = []
    real = card_matcher.evaluate

    def spy(index, queries, labels, k=5):
        calls.append(len(labels))
        return real(index, queries, labels, k)

    monkeypatch.setattr(train_matcher, "evaluate", spy)
    results = train_matcher.train(cfg)

    assert calls == [4, 4]  # val once, then test once
    assert 0 < results["threshold"] <= 1
    assert results["threshold_source"] in {"validation margin", "validation p5"}


# Optional fine-tuning (Expected Behavior): train the backbone on the augmented images first

def test_fine_tune_changes_backbone_and_is_recorded(cfg, tmp_path):
    from train_matcher import train

    plain = train({**cfg, "model_version": "plain"})
    tuned = train({**cfg, "model_version": "tuned", "fine_tune_epochs": 2})

    assert plain["fine_tune_epochs"] == 0 and plain["fine_tune_history"] == []
    assert tuned["fine_tune_epochs"] == 2
    assert [set(h) for h in tuned["fine_tune_history"]] == [{"epoch", "loss", "accuracy"}] * 2
    assert tuned["model_sha256"] != plain["model_sha256"]
    assert not (model_dir(tmp_path, "tuned") / "head.pt").exists()  # only the backbone is shipped


def test_fine_tune_is_reproducible(cfg):
    from train_matcher import train

    first = train({**cfg, "model_version": "a", "fine_tune_epochs": 1})
    second = train({**cfg, "model_version": "b", "fine_tune_epochs": 1})

    assert first["fine_tune_history"] == second["fine_tune_history"]


# 8. training_results.json fields

def test_results_json_fields(trained, tmp_path):
    saved = json.loads(results_file(tmp_path).read_text(encoding="utf-8"))

    for key in ("model_version", "dataset_version", "manifest_sha256", "eval_source", "card_count",
                "image_counts", "val_top1", "val_top5", "test_top1", "test_top5", "threshold",
                "test_misses", "training_seconds", "model_sha256", "timestamp"):
        assert key in saved, key
    assert saved["model_version"] == "card-matcher-test"
    assert saved["card_count"] == 4
    assert saved["image_counts"] == {"train": 16, "val": 4, "test": 4}
    assert saved == trained


# 9. Version from config; no overwrite without --overwrite

def test_refuses_overwrite_without_flag(trained, cfg):
    from train_matcher import VersionExists, train

    with pytest.raises(VersionExists, match="card-matcher-test"):
        train(cfg)


def test_overwrite_flag_replaces(trained, cfg, tmp_path):
    from train_matcher import main

    cfg_file = tmp_path / "training.yaml"
    import yaml
    cfg_file.write_text(yaml.safe_dump({"card_matcher": {**cfg, "data_root": str(cfg["data_root"])}}), encoding="utf-8")

    assert main(["--config", str(cfg_file)]) == 1
    assert main(["--config", str(cfg_file), "--overwrite"]) == 0


# 10. Artifacts under MODEL_ARTIFACT_DIR / RESULTS_DIR with SHA-256; weights_only load

def test_artifacts_under_env_dirs_with_sha256(trained, tmp_path):
    import hashlib

    out = model_dir(tmp_path)
    assert {"backbone.pt", "index.npy", "labels.json", "matcher.json"} <= {p.name for p in out.iterdir()}
    assert trained["model_sha256"] == hashlib.sha256((out / "backbone.pt").read_bytes()).hexdigest()
    assert results_file(tmp_path).exists()


def test_model_loads_weights_only(trained, tmp_path, monkeypatch):
    import card_matcher

    seen = []
    real = torch.load

    def spy(*args, **kwargs):
        seen.append(kwargs.get("weights_only"))
        return real(*args, **kwargs)

    monkeypatch.setattr(card_matcher.torch, "load", spy)
    card_matcher.CardPredictor.load(model_dir(tmp_path))

    assert seen == [True]


# 11. ONNX export next to index.npy and labels.json

def test_onnx_exported_next_to_index(trained, tmp_path):
    pytest.importorskip("onnx")
    out = model_dir(tmp_path)
    assert (out / "backbone.onnx").exists()
    meta = json.loads((out / "matcher.json").read_text(encoding="utf-8"))
    assert meta["image_size"] == 64
    assert meta["onnx"] == "backbone.onnx"


# 12. No credentials; logs have no absolute paths

def test_no_credentials_in_matcher_code_or_config():
    pattern = re.compile(r"(api[_-]?key|secret|password|token)\s*[:=]\s*['\"][^'\"]+", re.IGNORECASE)
    files = [ROOT / "src" / "card_matcher.py", ROOT / "src" / "train_matcher.py",
             ROOT / "src" / "predict_card.py", ROOT / "config" / "training.yaml"]
    for f in files:
        assert not pattern.search(f.read_text(encoding="utf-8")), f.name


def test_logs_have_no_absolute_paths(cfg, tmp_path, caplog):
    from train_matcher import train

    with caplog.at_level(logging.INFO):
        train(cfg)

    assert caplog.text
    assert str(tmp_path) not in caplog.text


# ---------------------------------------------------------------------------
# Story #49: stress set, training-data guard and per-card scoring

def add_stress(root, variants=(6, 7)):
    rows = []
    for cid in CARDS:
        folder = root / "stress" / cid
        folder.mkdir(parents=True, exist_ok=True)
        for n, v in enumerate(variants):
            card_image(cid, v).save(folder / f"{cid}_stress{n:02d}.jpg", quality=90)
            rows.append([f"stress/{cid}/{cid}_stress{n:02d}.jpg", cid])
    write_csv(root / "stress.csv", ["path", "card_id"], rows)
    return rows


def append_train(root, rel, card_id):
    with open(root / "train.csv", "a", newline="", encoding="utf-8") as f:
        f.write(f"{rel},{card_id}\n")


# 49.6 Stress images and real photos are never trained on

@pytest.mark.parametrize("rel", ["photos_clean/val/tst-001/es_pixel7_001.jpg",
                                 "photos/tst-001/es_pixel7_001.jpg",
                                 "stress/tst-001/tst-001_stress00.jpg"])
def test_train_csv_with_photo_or_stress_path_errors(data_root, rel):
    from card_matcher import DatasetError, load_dataset

    add_stress(data_root)
    src = data_root / "photos_clean" / "val" / "tst-001" / "es_pixel7_001.jpg"
    (data_root / rel).parent.mkdir(parents=True, exist_ok=True)
    if not (data_root / rel).exists():
        (data_root / rel).write_bytes(src.read_bytes())
    append_train(data_root, rel, "tst-001")

    with pytest.raises(DatasetError, match="train.csv.*" + re.escape(rel.split("/")[0])):
        load_dataset(data_root)


def test_train_path_also_in_val_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    # Same file listed in train and val, even though it isn't under photos/.
    write_csv(data_root / "val.csv", ["path", "card_id"],
              [["augmented/tst-001/tst-001_aug00.jpg", "tst-001"]])

    with pytest.raises(DatasetError, match="also in val.csv"):
        load_dataset(data_root)


def test_leaked_training_data_creates_no_model(cfg, data_root, tmp_path):
    from card_matcher import DatasetError
    from train_matcher import train

    add_stress(data_root)
    append_train(data_root, "stress/tst-002/tst-002_stress00.jpg", "tst-002")

    with pytest.raises(DatasetError):
        train(cfg)
    assert not model_dir(tmp_path).exists()


def test_stress_csv_is_loaded_but_not_counted_without_it(data_root):
    from card_matcher import load_dataset

    assert load_dataset(data_root).stress == []
    add_stress(data_root)
    ds = load_dataset(data_root)
    assert len(ds.stress) == 8
    assert {c for _, c in ds.stress} == set(CARDS)


def test_stress_csv_with_unknown_card_errors(data_root):
    from card_matcher import DatasetError, load_dataset

    add_stress(data_root)
    with open(data_root / "stress.csv", "a", newline="", encoding="utf-8") as f:
        f.write("stress/tst-001/tst-001_stress00.jpg,tst-999\n")
    with pytest.raises(DatasetError, match="stress.csv.*tst-999"):
        load_dataset(data_root)


# 49.7 Stress set scored after test, per card

def test_stress_scored_after_test(cfg, data_root, monkeypatch):
    import card_matcher
    import train_matcher

    add_stress(data_root)
    order = []
    real = card_matcher.evaluate

    def spy(index, queries, labels, k=5):
        order.append(len(labels))
        return real(index, queries, labels, k)

    monkeypatch.setattr(train_matcher, "evaluate", spy)
    monkeypatch.setattr(card_matcher, "evaluate", spy)
    results = train_matcher.train(cfg)

    assert order == [4, 4, 8]  # val, test, then stress
    assert results["image_counts"]["stress"] == 8


def test_stress_results_fields(cfg, data_root, tmp_path):
    from train_matcher import train

    add_stress(data_root)
    results = train(cfg)
    saved = json.loads(results_file(tmp_path).read_text(encoding="utf-8"))

    assert saved == results
    for key in ("stress_top1", "stress_top5", "stress_unknown_rate", "stress_weak_cards", "stress_confusions"):
        assert key in results, key
    assert 0 <= results["stress_top1"] <= results["stress_top5"] <= 1
    assert 0 <= results["stress_unknown_rate"] <= 1
    for weak in results["stress_weak_cards"]:
        assert set(weak) == {"card_id", "name", "accuracy", "images"}
        assert weak["accuracy"] < 1 and weak["name"] == CARDS[weak["card_id"]]


def test_no_stress_fields_without_stress_csv(trained):
    assert not any(k.startswith("stress_") for k in trained)
    assert "stress" not in trained["image_counts"]


def test_per_card_report_finds_weak_cards_and_confusions():
    from card_matcher import CardIndex, per_card_report

    # 3 cards on orthogonal axes; queries for B lean toward C.
    index = CardIndex(np.eye(3, dtype=np.float32), ["A", "B", "C"], {"A": "Alpha", "B": "Beta", "C": "Gamma"})
    q = np.array([[1, 0, 0], [1, 0, 0], [0, 0.6, 0.8], [0, 0.6, 0.8], [0, 0.9, 0.1], [0, 0, 1]],
                 dtype=np.float32)
    q /= np.linalg.norm(q, axis=1, keepdims=True)
    labels = ["A", "A", "B", "B", "B", "C"]

    report = per_card_report(index, q, labels, threshold=0.95, prefix="stress")

    assert report["stress_top1"] == round(4 / 6, 4)
    assert report["stress_top5"] == 1.0
    assert report["stress_weak_cards"] == [{"card_id": "B", "name": "Beta", "accuracy": round(1 / 3, 4),
                                           "images": 3}]
    assert report["stress_confusions"][0] == {"card_id": "B", "predicted": "C", "count": 2}
    # Correct top-1 matches below 0.95: the B query at 0.9/0.1 normalised (~0.994) is above, so 0.
    assert report["stress_unknown_rate"] == 0.0


def test_per_card_report_counts_unknowns():
    from card_matcher import CardIndex, per_card_report

    index = CardIndex(np.eye(2, dtype=np.float32), ["A", "B"], {"A": "Alpha", "B": "Beta"})
    q = np.array([[0.8, 0.6], [1, 0]], dtype=np.float32)

    report = per_card_report(index, q, ["A", "A"], threshold=0.9, prefix="test")

    assert report["test_top1"] == 1.0
    assert report["test_unknown_rate"] == 0.5  # 0.8 < 0.9: the app would say "unknown"


# 49.4 Augment profile recorded in the results

def test_results_record_augment_profile(cfg, data_root):
    from train_matcher import train

    (data_root / "augment.json").write_text(
        json.dumps({"profile": "phone-v2", "variants_per_card": 20, "seed": 42}), encoding="utf-8")

    results = train(cfg)

    assert results["augment_profile"] == "phone-v2"
    assert results["variants_per_card"] == 20


def test_results_without_augment_json_say_unknown_profile(trained):
    assert trained["augment_profile"] is None
    assert trained["variants_per_card"] is None


# 49.8 Score an existing model on any split without retraining

def test_evaluate_matcher_matches_training_stress_numbers(cfg, data_root, tmp_path):
    from evaluate_matcher import evaluate_model
    from train_matcher import train

    add_stress(data_root)
    results = train(cfg)

    scored = evaluate_model(model_dir(tmp_path), data_root / "stress.csv")

    for key in ("stress_top1", "stress_top5", "stress_unknown_rate", "stress_weak_cards", "stress_confusions"):
        assert scored[key] == results[key], key
    assert scored["model_version"] == "card-matcher-test"
    assert scored["images"] == 8


def test_evaluate_matcher_cli_prints_json(trained, data_root, tmp_path, capsys):
    from evaluate_matcher import main

    assert main(["--model-dir", str(model_dir(tmp_path)), "--csv", str(data_root / "test.csv")]) == 0

    out = json.loads(capsys.readouterr().out)
    assert out["test_top1"] == trained["test_top1"]
    assert str(tmp_path) not in json.dumps(out)


def test_evaluate_matcher_errors_cleanly(trained, data_root, tmp_path, capsys):
    from evaluate_matcher import main

    assert main(["--model-dir", str(tmp_path / "nope"), "--csv", str(data_root / "test.csv")]) == 1
    assert main(["--model-dir", str(model_dir(tmp_path)), "--csv", str(data_root / "missing.csv")]) == 1
    write_csv(data_root / "bad.csv", ["path", "card_id"], [["stress/x.jpg", "tst-001"]])
    assert main(["--model-dir", str(model_dir(tmp_path)), "--csv", str(data_root / "bad.csv")]) == 1


def test_evaluate_matcher_output_survives_a_windows_console(trained, data_root, tmp_path, capsys):
    """Card names like Nidoran♀ must not crash a cp1252 console (found on the first real run)."""
    from evaluate_matcher import main

    labels_file = model_dir(tmp_path) / "labels.json"
    labels = json.loads(labels_file.read_text(encoding="utf-8"))
    labels["names"] = {c: n + " ♀" for c, n in labels["names"].items()}
    labels_file.write_text(json.dumps(labels, ensure_ascii=False), encoding="utf-8")
    write_csv(data_root / "few.csv", ["path", "card_id"],
              [["reference/tst-001.png", "tst-002"]])  # a miss, so a name is printed

    assert main(["--model-dir", str(model_dir(tmp_path)), "--csv", str(data_root / "few.csv")]) == 0

    out = capsys.readouterr().out
    out.encode("cp1252")
    assert json.loads(out)["few_weak_cards"][0]["name"] == "Beta ♀"
