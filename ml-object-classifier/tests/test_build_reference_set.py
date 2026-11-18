"""Story #17 criteria 6, 7, 8 and 13: building the reference set from TCGdex."""
import csv
import hashlib
import json
from datetime import datetime, timezone

import pytest
from PIL import Image

from conftest import BASE, CARD_IDS, FakeTransport, image_url, tcgdex_routes

MANIFEST_COLUMNS = ["card_id", "name", "set_id", "set_name", "number", "rarity",
                    "source_url", "sha256", "width", "height"]
NOW = datetime(2026, 11, 2, 12, 0, tzinfo=timezone.utc)


@pytest.fixture
def run_build(make_client, tmp_path):
    from build_reference_set import build

    def run(transport, sets=("sv03.5",)):
        cfg = {"dataset_version": "tcgdex-ref-test", "sets": list(sets), "data_root": tmp_path / "data"}
        return build(cfg, make_client(transport), now=NOW)

    return run


def read_csv(path):
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def image_downloads(transport):
    return [u for u in transport.urls() if u.endswith("/high.png")]


# 6. One PNG per card; images already present aren't downloaded again

def test_downloads_one_png_per_card(run_build, transport, tmp_path):
    run_build(transport)

    ref = tmp_path / "data" / "reference"
    assert sorted(p.name for p in ref.iterdir()) == [f"{c}.png" for c in CARD_IDS]
    for cid in CARD_IDS:
        with Image.open(ref / f"{cid}.png") as im:
            assert im.format == "PNG"


def test_rerun_skips_existing_images_without_downloading(run_build, transport):
    run_build(transport)
    again = FakeTransport(tcgdex_routes())

    run_build(again)

    assert image_downloads(again) == []


def test_corrupt_existing_image_is_downloaded_again(run_build, transport, tmp_path):
    run_build(transport)
    broken = tmp_path / "data" / "reference" / "sv03.5-002.png"
    broken.write_bytes(b"not a png")
    again = FakeTransport(tcgdex_routes())

    run_build(again)

    assert image_downloads(again) == [image_url("sv03.5-002")]
    with Image.open(broken) as im:
        im.verify()


# 7. Missing, failed or bad images go to skipped.csv, and the run finishes

def _routes_with(card_id, response):
    routes = tcgdex_routes()
    routes[image_url(card_id)] = [response]
    return routes


def test_card_without_image_is_logged_in_skipped(run_build, tmp_path):
    routes = tcgdex_routes()
    card = json.loads(routes[f"{BASE}/cards/sv03.5-003"][0][1])
    del card["image"]
    routes[f"{BASE}/cards/sv03.5-003"] = [(200, json.dumps(card).encode())]

    summary = run_build(FakeTransport(routes))

    skipped = read_csv(tmp_path / "data" / "skipped.csv")
    assert [(r["card_id"], r["reason"]) for r in skipped] == [("sv03.5-003", "no image in API")]
    assert summary["image_count"] == 2


def test_failed_download_is_logged_and_run_finishes(run_build, tmp_path):
    summary = run_build(FakeTransport(_routes_with("sv03.5-001", (500, b""))))

    skipped = read_csv(tmp_path / "data" / "skipped.csv")
    assert skipped[0]["card_id"] == "sv03.5-001"
    assert "download failed" in skipped[0]["reason"]
    assert [r["card_id"] for r in read_csv(tmp_path / "data" / "manifest.csv")] == CARD_IDS[1:]
    assert summary["skipped_count"] == 1


def test_bad_image_bytes_are_logged(run_build, tmp_path):
    run_build(FakeTransport(_routes_with("sv03.5-002", (200, b"<html>oops</html>"))))

    skipped = read_csv(tmp_path / "data" / "skipped.csv")
    assert [(r["card_id"], r["reason"]) for r in skipped] == [("sv03.5-002", "image could not be decoded")]
    assert not (tmp_path / "data" / "reference" / "sv03.5-002.png").exists()


# 8. manifest.csv columns, and the same manifest on a re-run

def test_manifest_columns_and_rows(run_build, transport, tmp_path):
    run_build(transport)

    path = tmp_path / "data" / "manifest.csv"
    with open(path, newline="", encoding="utf-8") as f:
        assert next(csv.reader(f)) == MANIFEST_COLUMNS
    rows = read_csv(path)
    assert [r["card_id"] for r in rows] == CARD_IDS
    first = rows[0]
    png = tmp_path / "data" / "reference" / "sv03.5-001.png"
    assert first["name"] == "Bulbasaur"
    assert first["set_name"] == "151"
    assert first["source_url"] == image_url("sv03.5-001")
    assert first["sha256"] == hashlib.sha256(png.read_bytes()).hexdigest()
    assert (first["width"], first["height"]) == ("245", "342")


def test_rerun_produces_identical_manifest(run_build, transport, tmp_path):
    run_build(transport)
    first = (tmp_path / "data" / "manifest.csv").read_bytes()

    run_build(FakeTransport(tcgdex_routes()))

    assert (tmp_path / "data" / "manifest.csv").read_bytes() == first


# 13. Summary for the dataset card

def test_summary_records_api_sets_counts_and_manifest_hash(run_build, transport, tmp_path):
    run_build(transport, sets=("sv03.5", "sv-empty"))

    summary = json.loads((tmp_path / "data" / "summary.json").read_text(encoding="utf-8"))
    manifest = (tmp_path / "data" / "manifest.csv").read_bytes()
    assert summary["api"] == BASE
    assert summary["pulled_at"] == "2026-11-02T12:00:00+00:00"
    assert summary["dataset_version"] == "tcgdex-ref-test"
    assert summary["sets"] == {"sv03.5": 3, "sv-empty": 0}
    assert summary["card_count"] == 3
    assert summary["image_count"] == 3
    assert summary["skipped_count"] == 0
    assert summary["manifest_sha256"] == hashlib.sha256(manifest).hexdigest()


def test_unknown_set_stops_the_build_with_clear_error(run_build, transport):
    from card_api import CardNotFound

    with pytest.raises(CardNotFound, match="zzz"):
        run_build(transport, sets=("zzz",))
