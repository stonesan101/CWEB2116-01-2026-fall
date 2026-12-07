"""Story #78: more phone-like copies of chosen cards, by rarity (augment.extra_variants)."""
import csv
import hashlib
import json
from pathlib import Path

import pytest
import yaml
from PIL import Image

from conftest import CARD_IDS, COLORS

ROOT = Path(__file__).resolve().parents[1]
RARITY = {"sv03.5-001": "Common", "sv03.5-002": "Illustration rare", "sv03.5-003": "Ultra Rare"}


@pytest.fixture
def data_root(tmp_path):
    root = tmp_path / "data"
    (root / "reference").mkdir(parents=True)
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id", "set_name", "number", "rarity", "source_url", "sha256", "width", "height"])
        for cid in CARD_IDS:
            im = Image.new("RGB", (245, 342), COLORS[cid])
            im.paste((250, 220, 40), (20, 20, 225, 170))
            im.save(root / "reference" / f"{cid}.png")
            w.writerow([cid, cid, "sv03.5", "151", cid[-3:], RARITY[cid], "", "", 245, 342])
    return root


def files(root, card_id):
    return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((root / "augmented" / card_id).glob("*.jpg"))}


EXTRA = {"Illustration rare": 6, "Ultra Rare": 5}


# 1. Counts by rarity, checked before anything is written

def test_listed_rarities_get_their_own_count(data_root):
    from augment import augment

    result = augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)

    assert [len(files(data_root, c)) for c in CARD_IDS] == [3, 6, 5]
    assert result["written"] == 14


@pytest.mark.parametrize("extra, message", [({"Illustration rare": 2}, "at least"),
                                            ({"Secret rare": 9}, "Secret rare"),
                                            ({"Ultra Rare": "lots"}, "Ultra Rare"),
                                            ({"Ultra Rare": 5.5}, "Ultra Rare")])
def test_bad_counts_stop_before_anything_is_written(data_root, extra, message):
    from augment import augment

    with pytest.raises(ValueError, match=message):
        augment(data_root, 3, 42, "phone-v2", extra_variants=extra)
    assert not (data_root / "augmented").exists() and not (data_root / "train.csv").exists()


def test_cli_reads_extra_variants_from_the_config(data_root, tmp_path):
    from augment import main

    cfg = tmp_path / "dataset.yaml"
    cfg.write_text(yaml.safe_dump({"data_root": str(data_root), "augment": {
        "profile": "phone-v2", "variants_per_card": 3, "seed": 42, "extra_variants": EXTRA}}), encoding="utf-8")
    assert main(["--config", str(cfg)]) == 0
    assert [len(files(data_root, c)) for c in CARD_IDS] == [3, 6, 5]


def test_cli_reports_what_the_extra_copies_add(data_root, tmp_path, capsys):
    from augment import main

    cfg = tmp_path / "dataset.yaml"
    cfg.write_text(yaml.safe_dump({"data_root": str(data_root), "augment": {
        "profile": "phone-v2", "variants_per_card": 3, "seed": 42, "extra_variants": EXTRA}}), encoding="utf-8")
    main(["--config", str(cfg)])
    assert "5 extra images for 2 cards" in capsys.readouterr().out


def test_bad_config_fails_cleanly(data_root, tmp_path, capsys):
    from augment import main

    cfg = tmp_path / "dataset.yaml"
    cfg.write_text(yaml.safe_dump({"data_root": str(data_root), "augment": {
        "profile": "phone-v2", "variants_per_card": 3, "extra_variants": {"Nope": 9}}}), encoding="utf-8")
    assert main(["--config", str(cfg)]) == 1
    assert "Nope" in capsys.readouterr().err


# 2. Nothing else changes

def test_unlisted_cards_and_first_copies_are_unchanged(data_root):
    from augment import augment

    augment(data_root, 3, 42, "phone-v2")
    before = {c: files(data_root, c) for c in CARD_IDS}
    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)
    after = {c: files(data_root, c) for c in CARD_IDS}

    assert after["sv03.5-001"] == before["sv03.5-001"]
    for c in ("sv03.5-002", "sv03.5-003"):
        assert {k: v for k, v in after[c].items() if k in before[c]} == before[c]
        assert len(set(after[c].values())) == len(after[c]), "every extra copy is different"


def test_extra_copies_are_reproducible(data_root):
    from augment import augment

    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)
    first = {c: files(data_root, c) for c in CARD_IDS}
    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)
    assert {c: files(data_root, c) for c in CARD_IDS} == first


def test_no_extra_variants_is_the_old_behavior(data_root):
    from augment import augment

    augment(data_root, 3, 42, "phone-v2")
    old = {c: files(data_root, c) for c in CARD_IDS}
    augment(data_root, 3, 42, "phone-v2", extra_variants={})
    assert {c: files(data_root, c) for c in CARD_IDS} == old


# 3. Recorded, and every copy is listed for training

def test_augment_json_records_the_extra_copies(data_root):
    from augment import augment

    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)
    info = json.loads((data_root / "augment.json").read_text(encoding="utf-8"))
    assert info["extra_variants"] == EXTRA
    assert info["extra_cards"] == 2 and info["extra_images"] == 5
    with open(data_root / "train.csv", newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    assert len(rows) == 3 + 14
    assert all((data_root / r["path"]).is_file() for r in rows)


def test_training_results_record_the_extra_copies(data_root, tmp_path, monkeypatch):
    pytest.importorskip("torch")
    from augment import augment
    from train_matcher import train

    augment(data_root, 2, 42, "phone-v2", extra_variants={"Ultra Rare": 4})
    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    results = train({"model_version": "x", "data_root": data_root, "pretrained": False, "image_size": 64,
                     "fine_tune_epochs": 0, "export_onnx": False, "device": "cpu"})
    assert results["extra_variants"] == {"Ultra Rare": 4}
    assert results["extra_images"] == 2


# 4. The stress set doesn't depend on the training copies

def test_stress_set_is_unchanged_by_extra_copies(data_root):
    from augment import augment
    from make_stress_set import make_stress_set

    augment(data_root, 3, 42, "phone-v2")
    make_stress_set(data_root, 2, 1049, 42)
    before = {p.name: p.read_bytes() for p in (data_root / "stress").rglob("*.jpg")}
    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA)
    make_stress_set(data_root, 2, 1049, 42)
    assert {p.name: p.read_bytes() for p in (data_root / "stress").rglob("*.jpg")} == before


# 5. and 6. The real configuration

SPECIAL = {"Double rare", "Illustration rare", "Ultra Rare", "Special illustration rare", "Mega Hyper Rare"}


def test_config_gives_the_special_rarities_60_copies():
    cfg = yaml.safe_load((ROOT / "config" / "dataset.yaml").read_text(encoding="utf-8"))["augment"]
    assert cfg["variants_per_card"] == 20
    assert cfg["extra_variants"] == {r: 60 for r in SPECIAL}


def test_training_config_is_v070_with_v040_settings():
    cfg = yaml.safe_load((ROOT / "config" / "training.yaml").read_text(encoding="utf-8"))["card_matcher"]
    assert cfg["model_version"] == "card-matcher-v0.8.0"  # #84 trains v0.8.0 with the same v0.4.0 settings
    assert cfg["crop"] is False and cfg["train_photo_cards"] == [] and cfg["fine_tune_epochs"] == 8
    assert cfg["learning_rate"] == 0.0001 and cfg["image_size"] == 224 and cfg["seed"] == 42
    assert cfg.get("crop_scale_min", 0.6) == 0.6 and cfg.get("photo_weight", 1) == 1


def test_readme_has_the_v070_report():
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "Completion report: card-matcher-v0.7.0" in text
    assert "synthetic" in text.split("Completion report: card-matcher-v0.7.0", 1)[1][:3000]


# 1b. Only the sets listed in extra_variants_sets (set 151 uses the same rarity names)

def test_extra_copies_only_for_the_listed_sets(data_root):
    from augment import augment

    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA, extra_sets=[])  # no set listed: no extras
    assert [len(files(data_root, c)) for c in CARD_IDS] == [3, 3, 3]
    augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA, extra_sets=["sv03.5"])
    assert [len(files(data_root, c)) for c in CARD_IDS] == [3, 6, 5]


def test_unknown_extra_set_is_refused(data_root):
    from augment import augment

    with pytest.raises(ValueError, match="zz99"):
        augment(data_root, 3, 42, "phone-v2", extra_variants=EXTRA, extra_sets=["zz99"])
    assert not (data_root / "augmented").exists()


def test_config_limits_the_extra_copies_to_mega_evolution():
    cfg = yaml.safe_load((ROOT / "config" / "dataset.yaml").read_text(encoding="utf-8"))["augment"]
    assert cfg["extra_variants_sets"] == ["me01"]
