"""Story #77: a released model under a new version with cropping switched on (card-matcher-v0.4.1)."""
import json
from pathlib import Path

import pytest

from test_card_crop import small_photo, train_run  # noqa: F401
from test_multi_set import data_root  # noqa: F401

pytest.importorskip("torch")
ROOT = Path(__file__).resolve().parents[1]


def snapshot(folder):
    return {p.name: p.read_bytes() for p in folder.iterdir()}


def copy(tmp_path, source="m", version="m-crop", *extra):
    from copy_model import main

    return main(["--source", source, "--version", version, "--crop", *extra])


def test_copy_changes_only_the_version_and_the_crop(train_run, tmp_path):  # noqa: F811
    old, _ = train_run(crop=False)
    before = snapshot(old)
    assert copy(tmp_path) == 0

    new = tmp_path / "models" / "m-crop"
    assert snapshot(old) == before, "the source stays untouched"
    changed = {n for n, b in snapshot(new).items() if before[n] != b}
    assert snapshot(new).keys() == before.keys() and changed == {"matcher.json"}
    meta, was = (json.loads((d / "matcher.json").read_text(encoding="utf-8")) for d in (new, old))
    assert meta == {**was, "model_version": "m-crop", "crop": True, "copied_from": "m"}
    results = json.loads((tmp_path / "results" / "m-crop" / "training_results.json").read_text(encoding="utf-8"))
    assert results == {"model_version": "m-crop", "copied_from": "m", "crop": True, "threshold": meta["threshold"]}


def test_copy_answers_like_the_source_with_crop_forced_on(train_run, data_root, tmp_path):  # noqa: F811
    from evaluate_matcher import evaluate_model

    old, _ = train_run(crop=False)
    copy(tmp_path)
    forced = evaluate_model(old, data_root / "stress.csv", crop=True)
    copied = evaluate_model(tmp_path / "models" / "m-crop", data_root / "stress.csv")
    assert {**forced, "model_version": "m-crop"} == copied


def test_service_loads_the_copy_and_uses_the_crop(train_run, data_root, tmp_path):  # noqa: F811
    from serve_matcher import MatcherService, load_model_dir

    train_run(crop=False)
    copy(tmp_path)
    service = MatcherService(load_model_dir(tmp_path / "models" / "m-crop"))
    assert service.predictor.crop is True
    assert service.health()["modelVersion"] == "m-crop"
    photo = small_photo(data_root, "me01-003").read_bytes()
    assert service.handle("POST", "/identify", photo, "image/jpeg")[0] == 200


@pytest.mark.parametrize("source, version", [("nope", "x"), ("m", "m"), ("m", "../x"), ("../m", "x")])
def test_bad_names_are_refused_and_write_nothing(train_run, tmp_path, capsys, source, version):  # noqa: F811
    train_run(crop=False)
    before = sorted(p.name for p in (tmp_path / "models").iterdir())
    assert copy(tmp_path, source, version) == 1
    assert "Traceback" not in capsys.readouterr().err
    assert sorted(p.name for p in (tmp_path / "models").iterdir()) == before


def test_existing_version_is_refused(train_run, tmp_path):  # noqa: F811
    train_run(crop=False)
    assert copy(tmp_path) == 0
    before = snapshot(tmp_path / "models" / "m-crop")
    assert copy(tmp_path) == 1
    assert snapshot(tmp_path / "models" / "m-crop") == before


def test_demo_instructions_use_v041():
    text = (ROOT.parent / "README.md").read_text(encoding="utf-8")
    assert r"C:\ml-artifacts\models\card-matcher-v0.4.1" in text
    assert "card-matcher-v0.4.0" not in text
    assert "card-matcher-v0.4.1" in (ROOT / "README.md").read_text(encoding="utf-8")
