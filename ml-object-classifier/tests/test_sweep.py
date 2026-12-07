"""Story #77 criteria 6 to 10: the parameter runs, chosen without the test photos."""
import json
from pathlib import Path

import pytest
import yaml

from test_card_crop import add_train_photo, train_run  # noqa: F401
from test_multi_set import data_root  # noqa: F401

torch = pytest.importorskip("torch")
ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture
def sweep(data_root, tmp_path, monkeypatch):  # noqa: F811
    from sweep_matcher import run_sweep

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    base = {"model_version": "card-matcher-v9.9.9", "data_root": data_root, "pretrained": False, "image_size": 64,
            "batch_size": 8, "fine_tune_epochs": 1, "export_onnx": False, "device": "cpu", "crop": True}

    def run(runs):
        return run_sweep(base, {"name": "t", "runs": runs})

    return run


# 6. Runs and records val and stress; never reads the test photos

def test_sweep_trains_every_run_and_records_it(sweep, tmp_path):
    table = sweep({"base": {}, "slow": {"learning_rate": 0.00005}})

    assert [r["run"] for r in table] == ["base", "slow"]
    saved = json.loads((tmp_path / "results" / "sweep-t" / "sweep.json").read_text(encoding="utf-8"))
    assert saved["runs"] == table
    for key in ("settings", "val_right", "val_accepted", "val_wrong_accepted", "val_margin", "stress_accepted",
                "stress_wrong_accepted", "stress_own_card_removed_accepted", "threshold", "training_seconds", "device"):
        assert all(key in r for r in table), key
    assert table[1]["settings"] == {"learning_rate": 0.00005}


def test_sweep_never_opens_a_test_photo(sweep, monkeypatch):
    import card_matcher

    opened = []
    real = card_matcher.open_views

    def spy(path, *a, **k):
        opened.append(str(path))
        return real(path, *a, **k)

    monkeypatch.setattr(card_matcher, "open_views", spy)
    table = sweep({"base": {}})
    assert any("val" in p for p in opened)
    assert not any("photos_clean" in p and "test" in Path(p).parts for p in opened)
    assert not any(key.startswith("test") for r in table for key in r)


def test_skip_test_leaves_no_test_numbers(train_run):  # noqa: F811
    _, results = train_run(skip_test=True)
    assert not any(k.startswith("test_") for k in results)


def test_finished_runs_are_not_trained_again(sweep, monkeypatch):
    import sweep_matcher

    first = sweep({"base": {}})
    monkeypatch.setattr(sweep_matcher, "train", lambda *a, **k: pytest.fail("trained again"))
    assert sweep({"base": {}}) == first


def test_changed_settings_under_the_same_name_are_refused(sweep):
    from sweep_matcher import SweepError

    sweep({"base": {}})
    with pytest.raises(SweepError, match="base"):
        sweep({"base": {"learning_rate": 0.1}})


@pytest.mark.parametrize("runs", [{}, {"x": {"no_such_setting": 1}}, {"x": {"train_photo_cards": ["me01-001"]}},
                                  {"../x": {}}])
def test_bad_runs_stop_before_any_training(sweep, runs, tmp_path):
    from sweep_matcher import SweepError

    with pytest.raises(SweepError):
        sweep(runs)
    assert not (tmp_path / "models").exists()


def test_new_settings_belong_to_the_checkpoint(data_root, tmp_path):  # noqa: F811
    from card_matcher import load_dataset
    from train_matcher import _open_checkpoint

    ds = load_dataset(data_root)
    base = {"data_root": data_root, "fine_tune_epochs": 2}
    first = _open_checkpoint(base, ds, tmp_path / "c", False).fingerprint
    for change in ({"crop": True}, {"crop_scale_min": 0.3}, {"photo_weight": 5}):
        assert _open_checkpoint({**base, **change}, ds, tmp_path / "c", False).fingerprint != first, change


def test_fine_tune_uses_the_crop_range_and_photo_weight(data_root, monkeypatch):  # noqa: F811
    import card_matcher

    seen = {}
    real = card_matcher.transforms.RandomResizedCrop
    monkeypatch.setattr(card_matcher.transforms, "RandomResizedCrop",
                        lambda size, scale, ratio: seen.setdefault("scale", scale) and None or real(size, scale=scale, ratio=ratio))
    photo = add_train_photo(data_root)
    rows = [(data_root / "reference" / "me01-003.png", "me01-003"), (photo, "me01-003"),
            (data_root / "reference" / "me01-001.png", "me01-001")]
    model = card_matcher.build_backbone("resnet18", pretrained=False)
    counted = []
    monkeypatch.setattr(card_matcher, "_open_rgb", lambda p, _real=card_matcher._open_rgb: counted.append(str(p)) or _real(p))
    card_matcher.fine_tune(model, rows, 1, 64, 4, crop_scale_min=0.3, photo_weight=5)
    assert seen["scale"] == (0.3, 1.0)
    assert sum("photos_clean" in p for p in counted) == 5
    assert sum("reference" in p for p in counted) == 2


# 7. Chosen on val and stress only

def row(run, accepted, wrong=0, margin=0.1, stress=100, stress_wrong=0, removed=0):
    return {"run": run, "val_accepted": accepted, "val_wrong_accepted": wrong, "val_margin": margin,
            "stress_accepted": stress, "stress_wrong_accepted": stress_wrong,
            "stress_own_card_removed_accepted": removed}


def test_most_accepted_wins_and_wrong_cards_disqualify():
    from sweep_matcher import choose

    runs = [row("a", 30), row("b", 33), row("c", 35, wrong=1), row("d", 35, stress_wrong=1), row("e", 34, removed=1)]
    assert choose(runs)["run"] == "b"


def test_ties_go_to_stress_then_the_margin():
    from sweep_matcher import choose

    assert choose([row("a", 35), row("b", 35, stress=101)])["run"] == "b"
    assert choose([row("a", 35), row("b", 35, margin=0.2)])["run"] == "b"


def test_nothing_is_chosen_when_every_run_accepts_wrong_cards():
    from sweep_matcher import choose

    assert choose([row("a", 35, wrong=1)]) is None


def test_limit_for_unindexed_cards_is_what_the_baseline_accepts():
    """Criterion 7: no more than v0.4.0, which accepts 1 of 1,975 itself."""
    from sweep_matcher import choose

    runs = [row("a", 35, removed=1), row("b", 35, stress=200, removed=2)]
    assert choose(runs) is None
    assert choose(runs, removed_limit=1)["run"] == "a"
    assert choose([row("a", 35, wrong=1)], removed_limit=1) is None


def test_promote_keeps_the_exact_model_under_its_new_version(sweep, tmp_path):
    from sweep_matcher import SweepError, promote

    sweep({"base": {}})
    promote("t", "base", "card-matcher-v9.9.9")

    old, new = tmp_path / "models" / "sweep-t-base", tmp_path / "models" / "card-matcher-v9.9.9"
    for name in ("backbone.pt", "index.npy", "labels.json"):
        assert (new / name).read_bytes() == (old / name).read_bytes()
    meta = json.loads((new / "matcher.json").read_text(encoding="utf-8"))
    assert meta["model_version"] == "card-matcher-v9.9.9" and meta["crop"] is True
    results = json.loads((tmp_path / "results" / "card-matcher-v9.9.9" / "training_results.json").read_text(encoding="utf-8"))
    assert results["model_version"] == "card-matcher-v9.9.9" and results["promoted_from"] == "sweep-t-base"
    with pytest.raises(SweepError, match="v9.9.9"):
        promote("t", "base", "card-matcher-v9.9.9")
    with pytest.raises(SweepError, match="nope"):
        promote("t", "nope", "card-matcher-v9.9.8")


# 8. to 10.

def test_sweep_config_is_small_and_valid():
    cfg = yaml.safe_load((ROOT / "config" / "sweep.yaml").read_text(encoding="utf-8"))
    assert 4 <= len(cfg["runs"]) <= 8
    from sweep_matcher import check_runs

    check_runs(cfg["runs"])


def test_sweep_settings_are_not_in_the_v070_config():
    """#78 trains v0.7.0 with v0.4.0's settings; v0.6.0 came from the sweep (crop on)."""
    cfg = yaml.safe_load((ROOT / "config" / "training.yaml").read_text(encoding="utf-8"))["card_matcher"]
    assert cfg["model_version"] == "card-matcher-v0.8.0"  # #84: v0.8.0 keeps v0.4.0's settings
    assert cfg["crop"] is False


def test_readme_has_the_runs_and_the_v060_report():
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "Completion report: card-matcher-v0.6.0" in text
    assert "already used" in text  # the test photos were used before, for v0.4.0 vs v0.5.0
    for run in yaml.safe_load((ROOT / "config" / "sweep.yaml").read_text(encoding="utf-8"))["runs"]:
        assert f"| {run} " in text, run
