"""Story #77: the fresh photos (data/card-ref/fresh, fresh.csv) judge finished models and nothing else."""
import csv
from pathlib import Path

import pytest

from test_card_crop import train_run  # noqa: F401
from test_multi_set import BOTH_IDS, _pattern, data_root  # noqa: F401
from test_photo_training import add_train_photo

pytest.importorskip("torch")
ROOT = Path(__file__).resolve().parents[1]
CARD = "me01-003"


def add_fresh(root):
    rel = f"fresh/{CARD}/xx_phone3_001.jpg"
    (root / rel).parent.mkdir(parents=True, exist_ok=True)
    _pattern(BOTH_IDS.index(CARD), 5).save(root / rel)
    with open(root / "fresh.csv", "w", newline="", encoding="utf-8") as f:
        csv.writer(f).writerows([["path", "card_id"], [rel, CARD]])
    return rel


def test_fresh_photo_in_train_csv_is_blocked(data_root):  # noqa: F811
    from card_matcher import DatasetError, load_dataset

    rel = add_fresh(data_root)
    with open(data_root / "train.csv", "a", newline="", encoding="utf-8") as f:
        csv.writer(f).writerow([rel, CARD])
    with pytest.raises(DatasetError, match="fresh"):
        load_dataset(data_root)


@pytest.mark.parametrize("split", ["val", "test"])
def test_fresh_photo_in_val_or_test_is_blocked(data_root, split):  # noqa: F811
    from card_matcher import DatasetError, load_dataset

    rel = add_fresh(data_root)
    with open(data_root / f"{split}.csv", "a", newline="", encoding="utf-8") as f:
        csv.writer(f).writerow([rel, CARD])
    with pytest.raises(DatasetError, match=f"{split}.csv.*fresh"):
        load_dataset(data_root)


def test_training_is_the_same_with_and_without_fresh_photos(data_root, train_run):  # noqa: F811
    _, without = train_run("a", crop=True)
    add_fresh(data_root)
    _, with_fresh = train_run("b", crop=True)
    for key in ("index_sha256", "threshold", "image_counts", "val_by_set"):
        assert without[key] == with_fresh[key], key


def test_fresh_photos_of_a_training_card_are_refused(data_root, train_run):  # noqa: F811
    from card_matcher import DatasetError
    from evaluate_matcher import evaluate_model

    add_fresh(data_root)
    plain, _ = train_run("plain")
    assert evaluate_model(plain, data_root / "fresh.csv")["images"] == 1
    add_train_photo(data_root)
    trained, _ = train_run("trained", train_photo_cards=[CARD])
    with pytest.raises(DatasetError, match=CARD):
        evaluate_model(trained, data_root / "fresh.csv")


def test_rules_are_written_down():
    text = (ROOT / "docs" / "FRESH_CHECK.md").read_text(encoding="utf-8")
    for word in ("0.863", "before any photo was scored", "v0.4.1", "v0.5.0", "v0.6.0"):
        assert word in text
