"""Story #17 criteria 10 to 12: the real phone-photo test set."""
import csv

import pytest
from PIL import Image

from conftest import CARD_IDS

PHONE = (480, 640)


@pytest.fixture
def data_root(tmp_path):
    root = tmp_path / "data"
    root.mkdir()
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id", "set_name", "number", "rarity",
                    "source_url", "sha256", "width", "height"])
        for cid in CARD_IDS:
            w.writerow([cid, cid, "sv03.5", "151", cid[-3:], "Common", "", "", 245, 342])
    return root


def add_photo(root, card_id, name, color=(90, 90, 90), size=PHONE, exif=None):
    folder = root / "photos" / card_id
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / name
    im = Image.new("RGB", size, color)
    if exif is not None:
        im.save(path, "JPEG", exif=exif)
    else:
        im.save(path, "JPEG")
    return path


def add_valid_set(root):
    """Two photos for each of the three cards, from two people and two phones."""
    shade = 0
    for cid in CARD_IDS:
        for name in ("es_pixel7_001.jpg", "sm_iphone12_001.jpg"):
            shade += 20
            add_photo(root, cid, name, color=(shade, 100, 200 - shade))


def read_csv(path):
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def cleaned(root):
    return sorted((root / "photos_clean").rglob("*.jpg"))


# 10. Photo layout and naming; unknown card ids fail

def test_valid_photos_pass(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)

    result = check_photos(data_root, seed=42)

    assert result["errors"] == []
    assert result["kept"] == 6
    assert len(cleaned(data_root)) == 6


def test_unknown_card_id_fails(data_root):
    from check_photos import check_photos, main

    add_valid_set(data_root)
    add_photo(data_root, "sv03.5-999", "es_pixel7_001.jpg")

    result = check_photos(data_root, seed=42)

    assert any("sv03.5-999" in e and "not in manifest" in e for e in result["errors"])
    assert not (data_root / "photos_clean").exists()
    assert main(["--data-root", str(data_root)]) == 1


@pytest.mark.parametrize("bad_name", ["IMG_1234.jpg", "es-pixel7-001.jpg", "es_pixel7_1.jpg", "es_pixel7_001.txt"])
def test_bad_file_name_fails(data_root, bad_name):
    from check_photos import check_photos

    add_valid_set(data_root)
    folder = data_root / "photos" / "sv03.5-001"
    (folder / bad_name).write_bytes((folder / "es_pixel7_001.jpg").read_bytes())

    result = check_photos(data_root, seed=42)

    assert any(bad_name in e for e in result["errors"])
    assert not (data_root / "photos_clean").exists()


def test_empty_photos_folder_fails_clearly(data_root):
    from check_photos import check_photos

    (data_root / "photos").mkdir()

    result = check_photos(data_root, seed=42)

    assert result["errors"] == [f"no photos found in {data_root / 'photos'}"]


# 11. EXIF/GPS stripped; corrupt, duplicate and too-small photos rejected

def test_exif_and_gps_are_removed(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)
    exif = Image.Exif()
    exif[0x010F] = "PhoneMaker"   # Make
    exif[0x0112] = 6              # Orientation: rotate 90° clockwise
    exif.get_ifd(0x8825)[2] = (49.0, 10.0, 0.0)  # GPS latitude
    add_photo(data_root, "sv03.5-003", "es_pixel7_002.jpg", size=(640, 480), color=(10, 200, 10), exif=exif)

    check_photos(data_root, seed=42)

    out = next(p for p in cleaned(data_root) if p.name == "es_pixel7_002.jpg")
    with Image.open(out) as im:
        assert len(im.getexif()) == 0
        assert "exif" not in im.info
        assert im.size == (480, 640)  # orientation applied before metadata was dropped


def test_corrupt_duplicate_and_too_small_are_rejected(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)
    folder = data_root / "photos" / "sv03.5-001"
    (folder / "es_pixel7_002.jpg").write_bytes(b"not a jpeg")
    (folder / "es_pixel7_003.jpg").write_bytes((folder / "es_pixel7_001.jpg").read_bytes())
    add_photo(data_root, "sv03.5-001", "es_pixel7_004.jpg", size=(200, 150))

    result = check_photos(data_root, seed=42)

    report = {r["file"]: r for r in read_csv(data_root / "photos_report.csv")}
    assert report["sv03.5-001/es_pixel7_002.jpg"]["reason"] == "not an image or corrupt"
    assert report["sv03.5-001/es_pixel7_003.jpg"]["reason"].startswith("exact duplicate")
    assert report["sv03.5-001/es_pixel7_004.jpg"]["reason"].startswith("too small")
    assert all(report[f]["status"] == "rejected" for f in
               ("sv03.5-001/es_pixel7_002.jpg", "sv03.5-001/es_pixel7_003.jpg", "sv03.5-001/es_pixel7_004.jpg"))
    assert result["kept"] == 6
    assert result["rejected"] == 3
    assert result["errors"] == []


# 12. Val/test split by card, seeded, never in training

def test_split_by_card_has_no_overlap(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)

    result = check_photos(data_root, seed=42)

    val = {p.parent.name for p in (data_root / "photos_clean" / "val").rglob("*.jpg")}
    test = {p.parent.name for p in (data_root / "photos_clean" / "test").rglob("*.jpg")}
    assert val and test
    assert val.isdisjoint(test)
    assert val | test == set(CARD_IDS)
    rows = read_csv(data_root / "splits.csv")
    assert {r["card_id"]: r["split"] for r in rows} == result["splits"]


def test_split_is_reproducible_with_seed(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)

    first = check_photos(data_root, seed=3)["splits"]
    second = check_photos(data_root, seed=3)["splits"]

    assert first == second


def test_val_and_test_csv_list_cleaned_photos(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)

    result = check_photos(data_root, seed=42)

    for split in ("val", "test"):
        rows = read_csv(data_root / f"{split}.csv")
        assert rows and rows[0].keys() == {"path", "card_id"}
        for row in rows:
            assert row["path"].startswith(f"photos_clean/{split}/{row['card_id']}/")
            assert (data_root / row["path"]).is_file()
            assert result["splits"][row["card_id"]] == split


def test_train_val_test_do_not_overlap(data_root):
    """18: no image in two splits, and every val/test card is also in train."""
    from augment import augment
    from check_photos import check_photos

    ref = data_root / "reference"
    ref.mkdir()
    for cid in CARD_IDS:
        Image.new("RGB", (245, 342), (120, 30, 30)).save(ref / f"{cid}.png")
    add_valid_set(data_root)

    augment(data_root, variants=1, seed=42)
    check_photos(data_root, seed=42)

    splits = {s: read_csv(data_root / f"{s}.csv") for s in ("train", "val", "test")}
    paths = [r["path"] for rows in splits.values() for r in rows]
    assert len(paths) == len(set(paths))
    train_ids = {r["card_id"] for r in splits["train"]}
    assert {r["card_id"] for r in splits["val"] + splits["test"]} <= train_ids


def test_photos_never_written_to_training(data_root):
    from check_photos import check_photos

    add_valid_set(data_root)

    result = check_photos(data_root, seed=42)

    assert set(result["splits"].values()) <= {"val", "test"}
    assert sorted(p.name for p in (data_root / "photos_clean").iterdir()) == ["test", "val"]
    assert not any("train" in part for p in cleaned(data_root) for part in p.parts[-3:])
