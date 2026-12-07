"""Story #73: the Mega Evolution set (me01, "MEG") next to Scarlet & Violet 151 (sv03.5).

Tiny recorded TCGdex responses and hand-made embeddings; no network, no real images.
The numbers in the section comments are the story's acceptance criteria.
"""
import csv
import json
import socket
from pathlib import Path

import numpy as np
import pytest
import yaml
from PIL import Image

from conftest import BASE, CARD_IDS, FakeTransport, card_png, fixture_bytes, image_url, tcgdex_routes

ROOT = Path(__file__).resolve().parents[1]
MEG_IDS = ["me01-001", "me01-003", "me01-188"]
BOTH = ("sv03.5", "me01")
BOTH_IDS = sorted(CARD_IDS + MEG_IDS)


def both_routes():
    routes = tcgdex_routes()
    routes[f"{BASE}/sets/me01"] = [(200, fixture_bytes("set_me01.json"))]
    for i, cid in enumerate(MEG_IDS):
        routes[f"{BASE}/cards/{cid}"] = [(200, fixture_bytes(f"card_{cid}.json"))]
        routes[image_url(cid)] = [(200, card_png((30 + 60 * i, 90, 200)))]
    return routes


@pytest.fixture
def run_build(make_client, tmp_path):
    from build_reference_set import build

    def run(routes, sets=BOTH):
        transport = routes if callable(routes) else FakeTransport(routes)
        cfg = {"dataset_version": "tcgdex-ref-test", "sets": list(sets), "data_root": tmp_path / "data"}
        return build(cfg, make_client(transport))

    return run


def offline(url, timeout):
    raise socket.timeout("no network")


def read_csv(path):
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def config(name):
    return yaml.safe_load((ROOT / "config" / name).read_text(encoding="utf-8"))


# 1. Both sets in the dataset, counted per set

def test_dataset_config_lists_both_sets():
    cfg = config("dataset.yaml")
    assert cfg["sets"] == ["sv03.5", "me01", "sv10.5w"]  # #84 added White Flare
    assert cfg["dataset_version"] == "tcgdex-ref-v3"


def test_build_pulls_every_card_of_both_sets(run_build, tmp_path):
    run_build(both_routes())

    rows = read_csv(tmp_path / "data" / "manifest.csv")
    assert [r["card_id"] for r in rows] == BOTH_IDS
    assert {r["set_id"] for r in rows} == set(BOTH)
    assert all((tmp_path / "data" / "reference" / f"{c}.png").is_file() for c in BOTH_IDS)


def test_summary_counts_cards_images_and_skipped_per_set(run_build, tmp_path):
    routes = both_routes()
    routes[image_url("me01-003")] = [(404, b"")]

    run_build(routes)

    summary = json.loads((tmp_path / "data" / "summary.json").read_text(encoding="utf-8"))
    assert summary["sets"] == {"sv03.5": 3, "me01": 3}
    assert summary["images"] == {"sv03.5": 3, "me01": 2}
    assert summary["skipped"] == {"sv03.5": 0, "me01": 1}


def write_config(tmp_path, sets):
    path = tmp_path / "dataset.yaml"
    path.write_text(yaml.safe_dump({"dataset_version": "tcgdex-ref-test", "sets": list(sets),
                                    "data_root": str(tmp_path / "data"), "api": {"max_retries": 0}}),
                    encoding="utf-8")
    return path


@pytest.fixture
def run_cli(tmp_path, monkeypatch):
    import build_reference_set
    from card_api import CardApiClient

    def run(transport, sets=BOTH):
        def client(**kw):
            return CardApiClient(base_url=BASE, transport=transport, sleep=lambda s: None, **kw)

        monkeypatch.setattr(build_reference_set, "CardApiClient", client)
        return build_reference_set.main(["--config", str(write_config(tmp_path, sets))])

    return run


# 2. Errors: skipped cards, unknown set, TCGdex down, offline from cache

def test_skipped_cards_are_printed_with_the_reason(run_cli, capsys):
    routes = both_routes()
    card = json.loads(fixture_bytes("card_me01-003.json"))
    del card["image"]
    routes[f"{BASE}/cards/me01-003"] = [(200, json.dumps(card).encode())]

    assert run_cli(FakeTransport(routes)) == 0
    out = capsys.readouterr().out
    assert "me01-003: no image in API" in out


def test_unknown_set_names_the_set_and_the_config(run_cli, capsys, tmp_path):
    assert run_cli(FakeTransport(both_routes()), sets=("sv03.5", "zzz")) == 1
    err = capsys.readouterr().err
    assert "zzz" in err and "sets:" in err
    assert "Traceback" not in err
    assert not (tmp_path / "data" / "manifest.csv").exists()


def test_unreachable_api_leaves_the_existing_manifest_alone(run_cli, capsys, tmp_path):
    assert run_cli(FakeTransport(tcgdex_routes()), sets=("sv03.5",)) == 0
    before = (tmp_path / "data" / "manifest.csv").read_bytes()

    assert run_cli(offline) == 1
    assert "me01" in capsys.readouterr().err
    assert (tmp_path / "data" / "manifest.csv").read_bytes() == before


def test_set_whose_every_image_fails_stops_the_build(run_cli, capsys, tmp_path):
    """E.g. the API answers but the image host is down: don't quietly drop the whole set."""
    assert run_cli(FakeTransport(tcgdex_routes()), sets=("sv03.5",)) == 0
    before = (tmp_path / "data" / "manifest.csv").read_bytes()
    routes = both_routes()
    for cid in MEG_IDS:
        routes[image_url(cid)] = [socket.timeout("no network")]

    assert run_cli(FakeTransport(routes)) == 1
    assert "me01" in capsys.readouterr().err
    assert (tmp_path / "data" / "manifest.csv").read_bytes() == before


def test_cached_build_works_offline_with_the_same_manifest(run_build, tmp_path):
    run_build(both_routes())
    before = (tmp_path / "data" / "manifest.csv").read_bytes()

    run_build(offline)

    assert (tmp_path / "data" / "manifest.csv").read_bytes() == before


# 3. Versions, and an index with the cards of both sets

def test_training_config_versions_bumped():
    cfg = config("training.yaml")["card_matcher"]
    assert cfg["model_version"] == "card-matcher-v0.7.0"
    assert cfg["dataset_version"] == "tcgdex-ref-v3"


def _pattern(i, variant=0):
    """A distinct image per card: a color with a block in its own place."""
    im = Image.new("RGB", (96, 132), ((i * 47 + 40) % 256, (i * 91 + 20) % 256, (i * 29 + 90) % 256))
    x, y = (i % 3) * 30, (i // 3) * 60
    im.paste((255 - i * 30, 250 - variant * 4, i * 40), (x, y, x + 30, y + 60))
    return im


@pytest.fixture
def data_root(tmp_path):
    """A built dataset with 3 cards of each set; only sv03.5 has real photos."""
    root = tmp_path / "card-ref"
    splits = {"train": [], "val": [], "test": [], "stress": []}

    def add(split, rel, card_id, image):
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        image.save(path)
        splits[split].append([rel, card_id])

    for i, cid in enumerate(BOTH_IDS):
        add("train", f"reference/{cid}.png", cid, _pattern(i))
        add("train", f"augmented/{cid}/{cid}_aug00.jpg", cid, _pattern(i, 1))
        add("stress", f"stress/{cid}/{cid}_stress00.jpg", cid, _pattern(i, 2))
    add("val", "photos_clean/val/sv03.5-001/es_pixel7_001.jpg", "sv03.5-001", _pattern(3, 3))
    add("test", "photos_clean/test/sv03.5-002/es_pixel7_001.jpg", "sv03.5-002", _pattern(4, 3))
    for split, rows in splits.items():
        with open(root / f"{split}.csv", "w", newline="", encoding="utf-8") as f:
            csv.writer(f).writerows([["path", "card_id"], *rows])
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id"])
        for cid in BOTH_IDS:
            w.writerow([cid, "Bulbasaur" if cid.endswith("-001") else f"Card {cid}", cid.rsplit("-", 1)[0]])
    return root


@pytest.fixture
def trained(data_root, tmp_path, monkeypatch):
    pytest.importorskip("torch")
    from train_matcher import train

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))
    return train({"model_version": "card-matcher-test", "dataset_version": "tcgdex-ref-test",
                  "data_root": data_root, "pretrained": False, "image_size": 64, "batch_size": 8,
                  "fine_tune_epochs": 0, "export_onnx": False})


def test_index_labels_and_health_cover_both_sets(trained, tmp_path):
    from serve_matcher import MatcherService, load_model_dir

    folder = tmp_path / "models" / "card-matcher-test"
    labels = json.loads((folder / "labels.json").read_text(encoding="utf-8"))
    assert sorted(set(labels["card_ids"])) == BOTH_IDS
    assert sorted(labels["names"]) == BOTH_IDS
    assert MatcherService(load_model_dir(folder)).health()["cards"] == len(BOTH_IDS)


def test_results_count_cards_per_set(trained):
    assert trained["card_count"] == 6
    assert trained["card_counts_by_set"] == {"me01": 3, "sv03.5": 3}


# 4. Accuracy per set

def test_set_of_card_id():
    pytest.importorskip("torch")
    from card_matcher import set_of

    assert set_of("sv03.5-025") == "sv03.5"
    assert set_of("me01-188") == "me01"
    assert set_of("me02.5-001") == "me02.5"


SET_FIELDS = {"images", "top1", "top5", "unknown_rate", "wrong_accepted_rate"}


def _report(queries, labels, threshold):
    """A report over 4 cards on orthogonal axes: A-1 and A-2 in set A, B-1 and B-2 in set B."""
    pytest.importorskip("torch")
    from card_matcher import CardIndex, per_card_report

    names = {"A-1": "Bulbasaur", "A-2": "Ivysaur", "B-1": "Bulbasaur", "B-2": "Mega Venusaur ex"}
    q = np.array(queries, dtype=np.float32)
    q /= np.linalg.norm(q, axis=1, keepdims=True)
    return per_card_report(CardIndex(np.eye(4, dtype=np.float32), list(names), names), q, labels,
                           threshold, "stress")


MIXED = ([[1, 0, 0, 0],       # A-1, right
          [0, .8, .6, 0],     # A-2, right but below 0.9: unknown
          [1, 0, .1, 0],      # B-1, taken for A-1 with a high score: accepted, other set
          [.7, 0, .6, .3],    # B-1, taken for A-1 below 0.9: rejected, other set
          [0, 0, 1, .1],      # B-2, taken for B-1, accepted, same set
          [0, 0, 0, 1]],      # B-2, right
         ["A-1", "A-2", "B-1", "B-1", "B-2", "B-2"])


def test_report_has_accuracy_per_set():
    r = _report(*MIXED, threshold=0.9)

    assert r["stress_by_set"]["A"] == {"images": 2, "top1": 1.0, "top5": 1.0,
                                       "unknown_rate": 0.5, "wrong_accepted_rate": 0.0}
    assert r["stress_by_set"]["B"] == {"images": 4, "top1": 0.25, "top5": 1.0,
                                       "unknown_rate": 0.0, "wrong_accepted_rate": 0.5}


def test_training_results_have_stress_val_and_test_per_set(trained):
    assert set(trained["stress_by_set"]) == set(BOTH)
    for split in ("stress", "val", "test"):
        for numbers in trained[f"{split}_by_set"].values():
            assert set(numbers) == SET_FIELDS
    assert set(trained["val_by_set"]) == {"sv03.5"}, "no me01 photos in this dataset"


def test_evaluate_matcher_reports_the_same_per_set_numbers(trained, data_root, tmp_path):
    from evaluate_matcher import evaluate_model

    scored = evaluate_model(tmp_path / "models" / "card-matcher-test", data_root / "stress.csv")
    assert scored["stress_by_set"] == trained["stress_by_set"]
    assert scored["stress_cross_set_confusions"] == trained["stress_cross_set_confusions"]


# 5. Confusions between the two sets

def test_report_lists_cross_set_confusions_and_rates():
    r = _report(*MIXED, threshold=0.9)

    assert r["stress_cross_set_rate"] == round(2 / 6, 4)
    assert r["stress_cross_set_accepted_rate"] == round(1 / 6, 4)
    assert r["stress_cross_set_confusions"] == [
        {"card_id": "B-1", "name": "Bulbasaur", "predicted": "A-1", "predicted_name": "Bulbasaur",
         "count": 2, "accepted": 1}]


def test_every_cross_set_pair_is_listed_not_just_the_top_ten():
    pytest.importorskip("torch")
    from card_matcher import CardIndex, per_card_report

    ids = [f"A-{i}" for i in range(12)] + [f"B-{i}" for i in range(12)]
    queries = np.eye(24, dtype=np.float32)[:12]  # each looks exactly like its A card
    r = per_card_report(CardIndex(np.eye(24, dtype=np.float32), ids, {}), queries, ids[12:], 0.5, "stress")
    assert len(r["stress_cross_set_confusions"]) == 12


def test_no_cross_set_confusions_when_every_match_is_right():
    r = _report([[1, 0, 0, 0], [0, 0, 1, 0]], ["A-1", "B-1"], 0.9)
    assert r["stress_cross_set_rate"] == 0.0
    assert r["stress_cross_set_accepted_rate"] == 0.0
    assert r["stress_cross_set_confusions"] == []


def test_report_lists_same_name_cards_across_sets_with_accuracy():
    r = _report(*MIXED, threshold=0.9)
    assert r["stress_same_name_cards"] == [
        {"name": "Bulbasaur", "cards": [{"card_id": "A-1", "accuracy": 1.0},
                                        {"card_id": "B-1", "accuracy": 0.0}]}]


# 6. Real photos of both sets

@pytest.fixture
def photo_root(tmp_path):
    root = tmp_path / "photo-data"
    root.mkdir()
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name"])
        for prefix in BOTH:
            for i in range(1, 11):
                w.writerow([f"{prefix}-{i:03d}", "Card"])
    return root


def add_photo(root, card_id, name):
    """A phone photo; the color is unique to the card and file so none is a duplicate."""
    folder = root / "photos" / card_id
    folder.mkdir(parents=True, exist_ok=True)
    h = sum(ord(ch) * (i + 1) for i, ch in enumerate(card_id + name))
    Image.new("RGB", (480, 640), (h % 256, h // 256 % 256, int(card_id[-3:]) * 20)).save(folder / name)


def test_adding_new_set_photos_moves_no_151_card(photo_root):
    from check_photos import check_photos

    for i in range(1, 11):
        add_photo(photo_root, f"sv03.5-{i:03d}", "es_phone1_001.jpg")
    before = check_photos(photo_root)["splits"]
    for i in range(1, 8):
        add_photo(photo_root, f"me01-{i:03d}", "es_phone1_001.jpg")

    after = check_photos(photo_root)["splits"]

    assert {c: s for c, s in after.items() if c.startswith("sv03.5")} == before
    meg = [s for c, s in after.items() if c.startswith("me01")]
    assert len(meg) == 7 and {"val", "test"} == set(meg)


def test_photo_check_reports_each_set(photo_root, capsys, tmp_path):
    from check_photos import check_photos, main

    for name in ("es_pixel7_001.jpg", "es_pixel7_002.jpg", "sm_iphone12_001.jpg"):
        add_photo(photo_root, "me01-003", name)
    add_photo(photo_root, "me01-001", "es_pixel7_001.jpg")
    add_photo(photo_root, "sv03.5-001", "es_pixel7_001.jpg")

    by_set = check_photos(photo_root)["by_set"]

    assert by_set["me01"] == {"cards": 2, "photos": 4, "people": 2, "phones": 2,
                              "cards_under_3_photos": ["me01-001"]}
    assert by_set["sv03.5"]["photos"] == 1
    assert main(["--config", str(write_config(tmp_path, BOTH)), "--data-root", str(photo_root)]) == 0
    out = capsys.readouterr().out
    assert "me01: 2 cards, 4 photos, 2 people, 2 phones" in out
    assert "me01-001" in out


def test_photo_of_a_card_in_neither_set_fails(photo_root):
    from check_photos import check_photos

    add_photo(photo_root, "me01-999", "es_pixel7_001.jpg")
    assert "me01-999" in check_photos(photo_root)["errors"][0]


# 7. Each set says whether it was measured on real photos

def test_results_mark_each_set_real_or_synthetic(trained):
    assert trained["eval_source_by_set"] == {"me01": "synthetic", "sv03.5": "real_photos"}


def test_docs_say_the_new_set_is_synthetic_only():
    for path in (ROOT / "README.md", ROOT / "docs" / "DATASET.md"):
        text = path.read_text(encoding="utf-8")
        assert "me01" in text and "synthetic-only" in text, path.name


# 8. The photo task: layout and target in the dataset card

def test_dataset_card_asks_for_physical_photos_of_the_new_set():
    text = (ROOT / "docs" / "DATASET.md").read_text(encoding="utf-8")
    section = text.split("## Real phone photos", 1)[1].split("\n## ", 1)[0]
    assert "photos/me01-003/es_pixel7_001.jpg" in section
    assert "physical" in section and "MEG" in section


# 10. Time and memory of the run

def test_results_record_time_and_peak_memory(trained):
    assert trained["training_seconds"] > 0
    assert 10 < trained["peak_memory_mb"] < 1_000_000


def test_readme_has_the_completion_report():
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "Completion report: card-matcher-v0.4.0" in text
    assert "Peak memory" in text
