"""Story #73 criteria 12 to 15: training on the real photos of a few listed cards.

Every other real photo stays evaluation-only (the #49 rule). Tiny generated data, no network.
"""
import csv
import json

import pytest
import yaml

from conftest import ROOT
from test_multi_set import BOTH_IDS, _pattern, add_photo, data_root, photo_root, read_csv  # noqa: F401

TRAIN_CARD = "me01-003"


@pytest.fixture
def photos(photo_root):  # noqa: F811
    for i in range(1, 9):
        for name in ("es_phone1_001.jpg", "am_phone2_001.jpg"):
            add_photo(photo_root, f"me01-{i:03d}", name)
    for i in range(1, 5):
        add_photo(photo_root, f"sv03.5-{i:03d}", "es_phone1_001.jpg")
    return photo_root


def snapshot(root):
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob("*") if p.is_file()}


# 12. check_photos puts a listed card's photos in train only

FIVE = ["me01-031", "me01-033", "me01-043", "me01-048", "me01-064"]


def test_no_training_cards_are_listed_for_v070():
    """#78: v0.7.0 trains like v0.4.0, without real photos (v0.5.0 and v0.6.0 used FIVE)."""
    cfg = yaml.safe_load((ROOT / "config" / "dataset.yaml").read_text(encoding="utf-8"))
    assert cfg["photos"]["train_cards"] == []


def test_both_configs_list_the_same_training_cards():
    cfg = yaml.safe_load((ROOT / "config" / "dataset.yaml").read_text(encoding="utf-8"))
    training = yaml.safe_load((ROOT / "config" / "training.yaml").read_text(encoding="utf-8"))
    assert cfg["photos"]["train_cards"] == training["card_matcher"]["train_photo_cards"]


def test_all_photos_of_a_listed_card_go_to_train_only(photos):
    from check_photos import check_photos

    result = check_photos(photos, train_cards=[TRAIN_CARD])

    assert result["errors"] == [] and result["splits"][TRAIN_CARD] == "train"
    train = read_csv(photos / "train_photos.csv")
    assert [r["card_id"] for r in train] == [TRAIN_CARD] * 2
    assert all(r["path"].startswith(f"photos_clean/train/{TRAIN_CARD}/") for r in train)
    assert all((photos / r["path"]).is_file() for r in train)
    held = {r["card_id"] for s in ("val", "test") for r in read_csv(photos / f"{s}.csv")}
    assert TRAIN_CARD not in held and len(held) == 11


def test_listing_a_card_moves_no_other_card(photos):
    from check_photos import check_photos

    before = check_photos(photos)["splits"]
    for card in ("me01-003", "me01-006"):
        after = check_photos(photos, train_cards=[card])["splits"]
        assert {c: s for c, s in after.items() if c != card} == {c: s for c, s in before.items() if c != card}


def test_removing_the_list_clears_the_training_photos(photos):
    from check_photos import check_photos

    check_photos(photos, train_cards=[TRAIN_CARD])
    check_photos(photos)

    assert read_csv(photos / "train_photos.csv") == []
    assert not list((photos / "photos_clean").glob("train/*/*.jpg"))


@pytest.mark.parametrize("bad", ["me01-999", "me01-010"])  # not in the manifest; no photos
def test_bad_training_card_stops_before_anything_is_written(photos, bad):
    from check_photos import check_photos

    check_photos(photos)
    before = snapshot(photos)

    assert bad in check_photos(photos, train_cards=[bad])["errors"][0]
    assert snapshot(photos) == before


def test_training_card_with_only_rejected_photos_stops(photos):
    from check_photos import check_photos

    (photos / "photos" / "me01-010").mkdir()
    (photos / "photos" / "me01-010" / "es_phone1_001.jpg").write_bytes(b"not an image")
    check_photos(photos)
    before = snapshot(photos)

    assert "me01-010" in check_photos(photos, train_cards=["me01-010"])["errors"][0]
    assert snapshot(photos) == before


def test_cli_reads_the_training_cards_from_the_config(photos, tmp_path, capsys):
    from check_photos import main

    cfg = tmp_path / "dataset.yaml"
    cfg.write_text(yaml.safe_dump({"data_root": str(photos), "photos": {"train_cards": [TRAIN_CARD]}}),
                   encoding="utf-8")
    assert main(["--config", str(cfg)]) == 0
    assert "Cards in train: 1" in capsys.readouterr().out


# 13. Only listed cards' photos can be trained on

def add_train_photo(root, card_id=TRAIN_CARD, rel=None, variant=4):
    rel = rel or f"photos_clean/train/{card_id}/es_phone1_{variant:03d}.jpg"
    (root / rel).parent.mkdir(parents=True, exist_ok=True)
    _pattern(BOTH_IDS.index(card_id), variant).save(root / rel)
    path = root / "train_photos.csv"
    rows = [[r["path"], r["card_id"]] for r in read_csv(path)] if path.exists() else []
    with open(path, "w", newline="", encoding="utf-8") as f:
        csv.writer(f).writerows([["path", "card_id"], *rows, [rel, card_id]])
    return rel


def load(root, cards):
    pytest.importorskip("torch")
    from card_matcher import load_dataset

    return load_dataset(root, train_photo_cards=cards)


def blocked(root, cards, match):
    pytest.importorskip("torch")
    from card_matcher import DatasetError

    with pytest.raises(DatasetError, match=match):
        load(root, cards)


def test_listed_cards_photos_are_added_to_train(data_root):  # noqa: F811
    before = len(load(data_root, []).splits["train"])
    rel = add_train_photo(data_root)

    train = load(data_root, [TRAIN_CARD]).splits["train"]

    assert len(train) == before + 1
    assert (data_root / rel, TRAIN_CARD) in train


def test_photo_of_a_card_not_listed_is_blocked(data_root):  # noqa: F811
    add_train_photo(data_root)
    blocked(data_root, [], TRAIN_CARD)
    blocked(data_root, ["me01-001"], TRAIN_CARD)


def test_listed_card_without_training_photos_is_an_error(data_root):  # noqa: F811
    blocked(data_root, [TRAIN_CARD], TRAIN_CARD)
    add_train_photo(data_root)
    blocked(data_root, [TRAIN_CARD, "me01-188"], "me01-188")


@pytest.mark.parametrize("rel", ["photos/me01-003/es_phone1_001.jpg",
                                 "photos_clean/val/me01-003/es_phone1_001.jpg",
                                 "photos_clean/train/me01-001/es_phone1_001.jpg",
                                 "photos_clean/train/me01-003/../../test/me01-003/es_phone1_001.jpg",
                                 "stress/me01-003/me01-003_stress00.jpg"])
def test_only_the_listed_cards_own_train_folder_is_accepted(data_root, rel):  # noqa: F811
    add_train_photo(data_root, rel=rel)
    blocked(data_root, [TRAIN_CARD], "train_photos.csv")


def test_train_csv_itself_still_takes_no_photo_of_a_listed_card(data_root):  # noqa: F811
    rel = add_train_photo(data_root)
    with open(data_root / "train.csv", "a", newline="", encoding="utf-8") as f:
        csv.writer(f).writerow([rel, TRAIN_CARD])
    blocked(data_root, [TRAIN_CARD], "train.csv.*photos_clean")


def test_card_in_both_train_photos_and_val_or_test_is_blocked(data_root):  # noqa: F811
    for card, split in (("sv03.5-001", "val"), ("sv03.5-002", "test")):
        add_train_photo(data_root, card_id=card)
        blocked(data_root, [card], f"{card}.*{split}.csv")
        (data_root / "train_photos.csv").unlink()


def test_blocked_photos_create_no_model(data_root, train_run, tmp_path):  # noqa: F811
    from card_matcher import DatasetError

    add_train_photo(data_root)
    with pytest.raises(DatasetError):
        train_run([])
    assert not (tmp_path / "models").exists()


# 14. What was trained on is recorded, and models are compared on the same held-out photos

@pytest.fixture
def train_run(data_root, tmp_path, monkeypatch):  # noqa: F811
    pytest.importorskip("torch")
    from train_matcher import train

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))

    def run(cards, version="photo-model"):
        return train({"model_version": version, "data_root": data_root, "pretrained": False,
                      "image_size": 64, "batch_size": 8, "fine_tune_epochs": 0, "export_onnx": False,
                      "train_photo_cards": cards})

    return run


def test_training_cards_are_recorded(data_root, train_run, tmp_path):  # noqa: F811
    add_train_photo(data_root)
    results = train_run([TRAIN_CARD])

    meta = json.loads((tmp_path / "models" / "photo-model" / "matcher.json").read_text(encoding="utf-8"))
    assert meta["train_photo_cards"] == results["train_photo_cards"] == [TRAIN_CARD]
    assert results["image_counts"]["train_photos"] == 1
    assert results["image_counts"]["train"] == 13  # 6 reference + 6 augmented + 1 photo


def test_a_run_without_training_photos_records_none(train_run):
    results = train_run([])
    assert results["train_photo_cards"] == []
    assert "train_photos" not in results["image_counts"]


@pytest.fixture
def two_models(data_root, train_run, tmp_path):  # noqa: F811
    train_run([], "old")
    add_train_photo(data_root)
    train_run([TRAIN_CARD], "new")
    return [tmp_path / "models" / "old", tmp_path / "models" / "new"]


def test_compare_scores_both_models_on_the_same_photos(data_root, two_models, capsys):  # noqa: F811
    from evaluate_matcher import evaluate_model, main

    test_csv = data_root / "test.csv"
    assert main(["--model-dir", str(two_models[0]), "--model-dir", str(two_models[1]),
                 "--csv", str(test_csv)]) == 0

    out = json.loads(capsys.readouterr().out)
    assert out["csv"] == "test.csv" and out["images"] == 1
    assert out["models"] == [evaluate_model(m, test_csv) for m in two_models]
    assert [m["model_version"] for m in out["models"]] == ["old", "new"]


def test_photos_of_a_trained_card_are_refused_for_every_model(data_root, two_models, capsys):  # noqa: F811
    from evaluate_matcher import main

    leaky = data_root / "leaky.csv"
    with open(leaky, "w", newline="", encoding="utf-8") as f:
        csv.writer(f).writerows([["path", "card_id"],
                                 [f"photos_clean/train/{TRAIN_CARD}/es_phone1_004.jpg", TRAIN_CARD]])

    assert main(["--model-dir", str(two_models[0]), "--model-dir", str(two_models[1]),
                 "--csv", str(leaky)]) == 1
    captured = capsys.readouterr()
    assert TRAIN_CARD in captured.err and captured.out == ""


def test_synthetic_stress_images_of_a_trained_card_can_still_be_scored(data_root, two_models):  # noqa: F811
    from evaluate_matcher import evaluate_model

    assert evaluate_model(two_models[1], data_root / "stress.csv")["images"] == 6


def test_models_made_before_this_story_can_be_compared(data_root, two_models):  # noqa: F811
    from evaluate_matcher import evaluate_model

    meta_file = two_models[0] / "matcher.json"
    meta = json.loads(meta_file.read_text(encoding="utf-8"))
    del meta["train_photo_cards"]
    meta_file.write_text(json.dumps(meta), encoding="utf-8")

    assert evaluate_model(two_models[0], data_root / "test.csv")["images"] == 1


# 15. The rule is written down

def test_docs_explain_the_training_photo_rule():
    text = (ROOT / "docs" / "DATASET.md").read_text(encoding="utf-8")
    for word in ("train_cards", "train_photo_cards", "train_photos.csv", "before training"):
        assert word in text, word
