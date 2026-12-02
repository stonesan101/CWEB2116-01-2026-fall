"""Story #79: bigger networks, a smaller fingerprint (embed_dim) and more epochs."""
import json
from pathlib import Path

import numpy as np
import pytest
import yaml

from test_card_crop import small_photo, train_run  # noqa: F401
from test_multi_set import data_root  # noqa: F401
from test_sweep import sweep  # noqa: F401

torch = pytest.importorskip("torch")
ROOT = Path(__file__).resolve().parents[1]


# 1. The projection layer and the fingerprint size

@pytest.mark.parametrize("arch, dim, width", [("resnet18", None, 512), ("resnet18", 128, 128), ("resnet34", 256, 256)])
def test_fingerprint_has_the_chosen_size(arch, dim, width):
    from card_matcher import build_backbone

    model = build_backbone(arch, pretrained=False, embed_dim=dim)
    assert model.eval()(torch.zeros(2, 3, 64, 64)).shape == (2, width)


def test_without_embed_dim_the_model_is_as_before():
    from card_matcher import build_backbone

    plain = build_backbone("resnet18", pretrained=False)
    assert isinstance(plain.fc, torch.nn.Identity)
    assert not any(k.startswith("fc.") for k in plain.state_dict())


def test_projection_is_recorded_and_the_model_loads(train_run, data_root, tmp_path):  # noqa: F811
    from card_matcher import CardPredictor

    folder, results = train_run("p", embed_dim=32)
    meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
    assert meta["embed_dim"] == 32 and results["embed_dim"] == 32
    predictor = CardPredictor.load(folder)
    assert predictor.index.embeddings.shape[1] == 32
    out = predictor.predict(small_photo(data_root, "me01-003"))
    assert len(out["top"]) == 5


def test_old_models_without_embed_dim_still_load(train_run):  # noqa: F811
    from card_matcher import CardPredictor

    folder, _ = train_run("old")
    meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
    meta.pop("embed_dim", None)
    (folder / "matcher.json").write_text(json.dumps(meta), encoding="utf-8")
    assert CardPredictor.load(folder).index.embeddings.shape[1] == 512


def test_service_answers_with_a_projected_model(train_run, data_root):  # noqa: F811
    from serve_matcher import MatcherService, load_model_dir

    folder, _ = train_run("svc", embed_dim=16, crop=True)
    status, body = MatcherService(load_model_dir(folder)).handle(
        "POST", "/identify", small_photo(data_root, "me01-003").read_bytes(), "image/jpeg")
    assert status == 200 and body["cardId"].startswith(("me01", "sv03.5"))


def test_onnx_export_has_the_fingerprint_size(train_run):  # noqa: F811
    onnx = pytest.importorskip("onnx")
    folder, _ = train_run("onnx", embed_dim=24, export_onnx=True)
    graph = onnx.load(str(folder / "backbone.onnx")).graph
    assert graph.output[0].type.tensor_type.shape.dim[1].dim_value == 24


# 2. Bad settings stop first; the checkpoint knows the network

@pytest.mark.parametrize("cfg", [{"embed_dim": 0}, {"embed_dim": -8}, {"embed_dim": "small"}, {"embed_dim": True},
                                 {"architecture": "resnet9"}, {"architecture": "vgg16"}])
def test_bad_network_settings_stop_before_training(train_run, tmp_path, cfg):  # noqa: F811
    from card_matcher import DatasetError

    with pytest.raises(DatasetError):
        train_run("bad", **cfg)
    assert not (tmp_path / "models").exists()


def test_network_belongs_to_the_checkpoint(data_root, tmp_path):  # noqa: F811
    from card_matcher import load_dataset
    from train_matcher import _open_checkpoint

    ds = load_dataset(data_root)
    base = {"data_root": data_root, "fine_tune_epochs": 2}
    first = _open_checkpoint(base, ds, tmp_path / "c", False).fingerprint
    for change in ({"architecture": "resnet34"}, {"embed_dim": 128}):
        assert _open_checkpoint({**base, **change}, ds, tmp_path / "c", False).fingerprint != first


# 3. The sweep takes the new settings and a shared base

def test_sweep_accepts_network_settings_and_records_time(sweep):  # noqa: F811
    table = sweep({"r34": {"architecture": "resnet34", "fine_tune_epochs": 1}, "p64": {"embed_dim": 64}})
    assert [r["settings"] for r in table] == [{"architecture": "resnet34", "fine_tune_epochs": 1}, {"embed_dim": 64}]
    assert all(r["training_seconds"] > 0 and r["device"] == "cpu" for r in table)


def test_sweep_base_settings_apply_to_every_run(data_root, tmp_path, monkeypatch):  # noqa: F811
    from sweep_matcher import run_sweep

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    cfg = {"model_version": "x", "data_root": tmp_path / "nowhere", "pretrained": False, "image_size": 64,
           "batch_size": 8, "fine_tune_epochs": 0, "export_onnx": False, "device": "cpu"}
    table = run_sweep(cfg, {"name": "b", "base": {"data_root": str(data_root), "embed_dim": 32}, "runs": {"a": {}}})
    meta = json.loads((tmp_path / "models" / "sweep-b-a" / "matcher.json").read_text(encoding="utf-8"))
    assert meta["embed_dim"] == 32 and table[0]["run"] == "a"


def test_sweep_base_refuses_unknown_settings(sweep):  # noqa: F811
    from sweep_matcher import SweepError, check_base

    with pytest.raises(SweepError, match="model_version"):
        check_base({"model_version": "v9"})


# 4. and 5. The real sweep

def test_story79_sweep_has_one_change_per_run():
    cfg = yaml.safe_load((ROOT / "config" / "sweep79.yaml").read_text(encoding="utf-8"))
    from sweep_matcher import check_base, check_runs

    check_runs(cfg["runs"])
    check_base(cfg["base"])
    assert cfg["base"]["data_root"].endswith("card-ref-v04")
    assert cfg["base"]["crop"] is False and cfg["base"]["learning_rate"] == 0.0001
    assert cfg["runs"] == {
        "base": {}, "epochs-12": {"fine_tune_epochs": 12}, "epochs-16": {"fine_tune_epochs": 16},
        "epochs-20": {"fine_tune_epochs": 20}, "resnet34": {"architecture": "resnet34"},
        "resnet50": {"architecture": "resnet50"}, "fp-256": {"embed_dim": 256}, "fp-128": {"embed_dim": 128},
        "resnet50-fp-256": {"architecture": "resnet50", "embed_dim": 256}}


def test_v04_training_list_is_v040s(tmp_path):
    """The v0.4.0 data root is the current one with only the first 20 copies of each card."""
    from sweep_matcher import v04_rows

    rows = [["path", "card_id"], ["reference/a.png", "a"], ["augmented/a/a_aug19.jpg", "a"],
            ["augmented/a/a_aug20.jpg", "a"], ["augmented/a/a_aug59.jpg", "a"]]
    assert v04_rows(rows, 20) == rows[:3]


# 6. to 8.

def test_readme_has_the_story79_report():
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "Story #79" in text and "optimistic" in text.split("Story #79", 1)[1][:4000]


# 6. Scored like v0.4.1: cropping when matching, at a fixed cut-off, whatever the run trained with

def test_sweep_scores_with_crop_and_a_fixed_cut_off(data_root, tmp_path, monkeypatch):  # noqa: F811
    import sweep_matcher

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    seen = []
    real = sweep_matcher._scores

    def spy(predictor, rows, batch):
        seen.append((predictor.crop, predictor.threshold))
        return real(predictor, rows, batch)

    monkeypatch.setattr(sweep_matcher, "_scores", spy)
    cfg = {"model_version": "x", "data_root": data_root, "pretrained": False, "image_size": 64, "batch_size": 8,
           "fine_tune_epochs": 0, "export_onnx": False, "device": "cpu", "crop": False}
    table = sweep_matcher.run_sweep(cfg, {"name": "s", "score_crop": True, "score_threshold": 0.863, "runs": {"a": {}}})
    assert seen and all(s == (True, 0.863) for s in seen)
    assert table[0]["score_threshold"] == 0.863 and table[0]["score_crop"] is True
    meta = json.loads((tmp_path / "models" / "sweep-s-a" / "matcher.json").read_text(encoding="utf-8"))
    assert meta["crop"] is False, "training stays without cropping"


def test_story79_sweep_scores_like_v041():
    cfg = yaml.safe_load((ROOT / "config" / "sweep79.yaml").read_text(encoding="utf-8"))
    assert cfg["score_crop"] is True and cfg["score_threshold"] == 0.863
