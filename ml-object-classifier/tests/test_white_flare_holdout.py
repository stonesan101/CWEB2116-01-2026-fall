"""Story #84: White Flare (sv10.5w) in the database, but only some of its cards trained on.

The matcher keeps every card's images in its index. `trained_subset` picks which cards of one set the backbone
is fine-tuned on; the rest are never seen in training, and the results report them separately.
"""
import csv
import json
from pathlib import Path

import pytest
import yaml

from test_multi_set import _pattern

ROOT = Path(__file__).resolve().parents[1]
WF = "sv10.5w"
WF_RARITY = {f"{WF}-{n:03d}": r for n, r in zip(range(1, 11), ["Common"] * 6 + ["Uncommon"] * 2 + ["Double rare"] * 2)}
OTHER = ["sv03.5-001", "sv03.5-002", "sv03.5-003"]
ALL_IDS = sorted(OTHER + list(WF_RARITY))


@pytest.fixture
def wf_root(tmp_path):
    """A built dataset: 3 cards of 151 and 10 White Flare cards (6 Common, 2 Uncommon, 2 Double rare)."""
    root = tmp_path / "card-ref"
    splits = {"train": [], "val": [], "test": [], "stress": []}

    def add(split, rel, card_id, image):
        (root / rel).parent.mkdir(parents=True, exist_ok=True)
        image.save(root / rel)
        splits[split].append([rel, card_id])

    for i, cid in enumerate(ALL_IDS):
        add("train", f"reference/{cid}.png", cid, _pattern(i))
        add("train", f"augmented/{cid}/{cid}_aug00.jpg", cid, _pattern(i, 1))
        add("train", f"augmented/{cid}/{cid}_aug01.jpg", cid, _pattern(i, 2))
        add("stress", f"stress/{cid}/{cid}_stress00.jpg", cid, _pattern(i, 3))
    add("val", f"photos_clean/val/{WF}-001/es_pixel7_001.jpg", f"{WF}-001", _pattern(ALL_IDS.index(f"{WF}-001"), 4))
    add("test", "photos_clean/test/sv03.5-002/es_pixel7_001.jpg", "sv03.5-002", _pattern(1, 4))
    for split, rows in splits.items():
        with open(root / f"{split}.csv", "w", newline="", encoding="utf-8") as f:
            csv.writer(f).writerows([["path", "card_id"], *rows])
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id", "rarity"])
        for cid in ALL_IDS:
            w.writerow([cid, f"Card {cid}", cid.rsplit("-", 1)[0], WF_RARITY.get(cid, "Common")])
    return root


@pytest.fixture
def run(wf_root, tmp_path, monkeypatch):
    """Train on wf_root; returns (model folder, results, the rows fine_tune was given or None)."""
    pytest.importorskip("torch")
    import train_matcher

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    seen = {}
    real = train_matcher.fine_tune

    def spy(model, rows, *args, **kwargs):
        seen["rows"] = list(rows)
        return real(model, rows, *args, **kwargs)

    monkeypatch.setattr(train_matcher, "fine_tune", spy)

    def go(version="wf", **cfg):
        seen.clear()
        results = train_matcher.train({"model_version": version, "data_root": wf_root, "pretrained": False,
                                       "image_size": 64, "batch_size": 8, "fine_tune_epochs": 0,
                                       "export_onnx": False, "device": "cpu", **cfg})
        return tmp_path / "models" / version, results, seen.get("rows")

    return go


def subset(fraction=0.5, **extra):
    return {"trained_subset": {"set": WF, "fraction": fraction, "seed": 84, **extra}}


def manifest_rows(root):
    with open(root / "manifest.csv", newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


# 1. White Flare is in the dataset, and every card is in the index

def test_dataset_config_lists_white_flare_with_the_other_sets():
    sets = yaml.safe_load((ROOT / "config" / "dataset.yaml").read_text(encoding="utf-8"))["sets"]
    assert WF in sets and "sv03.5" in sets and "me01" in sets


def test_every_card_is_in_the_index_whether_or_not_it_was_trained_on(run):
    folder, results, _ = run(**subset(0.2))
    labels = json.loads((folder / "labels.json").read_text(encoding="utf-8"))
    assert sorted(set(labels["card_ids"])) == ALL_IDS
    assert sorted(labels["names"]) == ALL_IDS
    assert set(results["trained_subset"]["untrained_cards"]) <= set(labels["card_ids"])


# 2. Picking the cards to train on

def test_pick_is_seeded_and_spread_across_rarities(wf_root):
    from holdout import pick_trained_cards

    rows = manifest_rows(wf_root)
    picked = pick_trained_cards(rows, WF, 0.5, seed=84)
    assert picked == pick_trained_cards(rows, WF, 0.5, seed=84)
    assert len(picked) == 5 and all(c.startswith(WF) for c in picked)
    by_rarity = {r: sum(WF_RARITY[c] == r for c in picked) for r in ("Common", "Uncommon", "Double rare")}
    assert by_rarity == {"Common": 3, "Uncommon": 1, "Double rare": 1}
    others = {tuple(pick_trained_cards(rows, WF, 0.5, seed=s)) for s in range(10)}
    assert len(others) > 1  # the seed matters


def test_a_small_fraction_still_takes_at_least_the_rounded_number(wf_root):
    from holdout import pick_trained_cards

    assert len(pick_trained_cards(manifest_rows(wf_root), WF, 0.2, seed=1)) == 2


@pytest.mark.parametrize("fraction, count", [(0, 0), (0.0, 0), (1, 10), (1.0, 10)])
def test_fraction_zero_trains_none_and_one_trains_all(wf_root, fraction, count):
    from holdout import pick_trained_cards

    picked = pick_trained_cards(manifest_rows(wf_root), WF, fraction, seed=84)
    assert len(picked) == count


def test_keep_out_cards_are_never_picked(wf_root):
    from holdout import pick_trained_cards

    keep_out = [f"{WF}-001", f"{WF}-009"]  # e.g. cards E photographs
    for seed in range(25):
        picked = pick_trained_cards(manifest_rows(wf_root), WF, 0.8, seed=seed, keep_out=keep_out)
        assert len(picked) == 8 and not set(keep_out) & set(picked)


def test_cards_without_a_rarity_still_work(wf_root):
    from holdout import pick_trained_cards

    rows = [{**r, "rarity": ""} for r in manifest_rows(wf_root)]
    assert len(pick_trained_cards(rows, WF, 0.3, seed=84)) == 3


def test_never_trained_cards_appear_in_no_training_image(run):
    _, results, rows = run(**subset(0.5))
    untrained = set(results["trained_subset"]["untrained_cards"])
    trained = set(results["trained_subset"]["trained_cards"])
    assert len(untrained) == 5 and len(trained) == 5 and not untrained & trained
    trained_on = {c for _, c in rows}
    assert not untrained & trained_on
    assert trained <= trained_on and set(OTHER) <= trained_on  # other sets are trained on as before


def test_without_the_setting_training_is_as_before(run):
    _, results, rows = run()
    assert {c for _, c in rows} == set(ALL_IDS)
    assert results["trained_subset"] is None


def test_keep_out_cards_are_never_trained_on_in_a_run(run):
    _, results, rows = run(**subset(0.8, keep_out=[f"{WF}-001"]))
    assert f"{WF}-001" in results["trained_subset"]["untrained_cards"]
    assert f"{WF}-001" not in {c for _, c in rows}


@pytest.mark.parametrize("bad", [
    {"set": WF, "fraction": -0.1}, {"set": WF, "fraction": 1.5}, {"set": WF, "fraction": "half"},
    {"set": WF, "fraction": True}, {"set": WF}, {"fraction": 0.2}, {"set": "xx99", "fraction": 0.2},
    {"set": WF, "fraction": 0.2, "keep_out": ["sv10.5w-999"]},
    {"set": WF, "fraction": 0.2, "keep_out": ["sv03.5-001"]},  # not in the subset's set
    {"set": WF, "fraction": 1, "keep_out": [f"{WF}-001"]},     # can't train on all and keep one out
    {"set": WF, "fraction": 0.2, "seed": "x"}, {"set": WF, "fraction": 0.2, "colour": "red"},
    "sv10.5w", [WF],
])
def test_bad_settings_stop_before_any_training(run, tmp_path, bad):
    from card_matcher import DatasetError

    with pytest.raises(DatasetError):
        run("bad", trained_subset=bad)
    assert not (tmp_path / "models" / "bad").exists()


def test_the_subset_is_part_of_the_checkpoint_fingerprint(wf_root, tmp_path):
    pytest.importorskip("torch")
    from card_matcher import load_dataset
    from train_matcher import _open_checkpoint

    ds = load_dataset(wf_root)
    base = {"data_root": wf_root, "fine_tune_epochs": 2}
    a = _open_checkpoint({**base, **subset(0.2)}, ds, tmp_path / "ck", False)
    b = _open_checkpoint({**base, **subset(0.5)}, ds, tmp_path / "ck", False)
    c = _open_checkpoint(base, ds, tmp_path / "ck", False)
    assert a.fingerprint != b.fingerprint != c.fingerprint != a.fingerprint


# 3. The held-out list is saved with the model

def test_held_out_list_is_saved_with_the_model_and_results(run):
    from card_matcher import CardPredictor

    folder, results, _ = run(**subset(0.5, keep_out=[f"{WF}-002"]))
    meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
    saved = meta["trained_subset"]
    assert saved == results["trained_subset"]
    assert saved["set"] == WF and saved["fraction"] == 0.5 and saved["seed"] == 84
    assert saved["keep_out"] == [f"{WF}-002"]
    assert sorted(saved["trained_cards"] + saved["untrained_cards"]) == sorted(WF_RARITY)
    assert saved["untrained_cards"] == sorted(saved["untrained_cards"])
    CardPredictor.load(folder)  # still loads


def test_models_without_the_setting_still_load(run):
    from card_matcher import CardPredictor

    folder, _, _ = run()
    meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
    meta.pop("trained_subset", None)
    (folder / "matcher.json").write_text(json.dumps(meta), encoding="utf-8")
    CardPredictor.load(folder)


# 4. Results for trained and never-trained cards separately

def test_results_report_trained_and_never_trained_cards_separately(run):
    _, results, _ = run(**subset(0.5), threshold=0.0)
    report = results["stress_by_training"]
    assert set(report) == {"trained", "never_trained"}
    assert report["trained"]["images"] == 5 and report["never_trained"]["images"] == 5
    for group in report.values():
        for key in ("top1", "top5", "unknown_rate", "wrong_accepted_rate"):
            assert 0 <= group[key] <= 1
    assert results["stress_by_set"]["sv03.5"]["images"] == 3  # the other sets are reported as before
    assert "val_by_training" in results and "test_by_training" in results


def test_by_training_report_counts_right_and_wrong(wf_root):
    pytest.importorskip("torch")
    from holdout import by_training_report

    untrained = {f"{WF}-002"}
    metrics = {"top1_ranked": [(f"{WF}-001", 0.9), (f"{WF}-003", 0.95), ("sv03.5-001", 0.9), (f"{WF}-002", 0.5)],
               "topk_hits": [True, False, True, True]}
    labels = [f"{WF}-001", f"{WF}-002", "sv03.5-001", f"{WF}-002"]
    report = by_training_report(metrics, labels, 0.8, WF, untrained)
    assert report["trained"] == {"images": 1, "top1": 1.0, "top5": 1.0, "unknown_rate": 0.0,
                                 "wrong_accepted_rate": 0.0}
    assert report["never_trained"] == {"images": 2, "top1": 0.5, "top5": 0.5, "unknown_rate": 0.5,
                                       "wrong_accepted_rate": 0.5}


def test_without_the_setting_there_is_no_split(run):
    _, results, _ = run()
    assert results["stress_by_training"] is None


def test_sweep_varies_the_subset_and_scores_the_groups(wf_root, tmp_path, monkeypatch):
    pytest.importorskip("torch")
    from sweep_matcher import run_sweep

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    base = {"data_root": wf_root, "pretrained": False, "image_size": 64, "batch_size": 8, "fine_tune_epochs": 1,
            "export_onnx": False, "device": "cpu"}
    runs = {f"wf-{n}": {"trained_subset": {"set": WF, "fraction": f, "seed": 84}} for n, f in ((0, 0), (50, 0.5))}
    table = run_sweep(base, {"name": "wf", "score_crop": True, "score_threshold": 0.863, "runs": runs})
    assert [r["run"] for r in table] == ["wf-0", "wf-50"]
    for row in table:
        groups = row["stress_by_training"]
        assert groups["trained"]["images"] + groups["never_trained"]["images"] == 10
        for key in ("images", "right", "accepted", "wrong_accepted"):
            assert key in groups["never_trained"]
    assert table[0]["stress_by_training"]["trained"]["images"] == 0
    assert table[1]["stress_by_training"]["never_trained"]["images"] == 5


# 5. The three runs

def test_sweep84_compares_none_a_fifth_and_all_of_white_flare():
    sweep = yaml.safe_load((ROOT / "config" / "sweep84.yaml").read_text(encoding="utf-8"))
    assert sweep["score_crop"] is True and sweep["score_threshold"] == 0.863
    fractions = {name: s["trained_subset"]["fraction"] for name, s in sweep["runs"].items()}
    assert sorted(fractions.values()) == [0, 0.2, 1]
    subsets = [s["trained_subset"] for s in sweep["runs"].values()]
    assert {s["set"] for s in subsets} == {WF} and len({s["seed"] for s in subsets}) == 1
