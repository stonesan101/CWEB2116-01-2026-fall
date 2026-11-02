"""Story #17 criterion 9: phone-like augmented copies of each reference image."""
import csv

import numpy as np
import pytest
from PIL import Image

from conftest import CARD_IDS, COLORS


@pytest.fixture
def data_root(tmp_path):
    """A reference set like build_reference_set.py writes, with three cards."""
    root = tmp_path / "data"
    ref = root / "reference"
    ref.mkdir(parents=True)
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id", "set_name", "number", "rarity",
                    "source_url", "sha256", "width", "height"])
        for cid in CARD_IDS:
            # A two-tone card so geometric changes are visible.
            im = Image.new("RGB", (245, 342), COLORS[cid])
            im.paste((250, 220, 40), (20, 20, 225, 170))
            im.save(ref / f"{cid}.png")
            w.writerow([cid, cid, "sv03.5", "151", cid[-3:], "Common", "", "", 245, 342])
    return root


def outputs(root):
    return sorted((root / "augmented").rglob("*.jpg"))


def test_creates_n_variants_per_card(data_root):
    from augment import augment

    result = augment(data_root, variants=4, seed=42)

    files = outputs(data_root)
    assert len(files) == 12
    assert result["written"] == 12
    for cid in CARD_IDS:
        names = sorted(p.name for p in (data_root / "augmented" / cid).iterdir())
        assert names == [f"{cid}_aug{k:02d}.jpg" for k in range(4)]


def test_same_seed_gives_identical_output(data_root, tmp_path):
    from augment import augment

    augment(data_root, variants=3, seed=7)
    first = {p.name: p.read_bytes() for p in outputs(data_root)}
    augment(data_root, variants=3, seed=7)
    second = {p.name: p.read_bytes() for p in outputs(data_root)}

    assert first == second


def test_different_seed_gives_different_output(data_root):
    from augment import augment

    augment(data_root, variants=2, seed=1)
    first = [p.read_bytes() for p in outputs(data_root)]
    augment(data_root, variants=2, seed=2)
    second = [p.read_bytes() for p in outputs(data_root)]

    assert first != second


def test_variant_differs_from_source(data_root):
    from augment import augment

    augment(data_root, variants=3, seed=42)

    with Image.open(data_root / "reference" / "sv03.5-001.png") as src:
        src_arr = np.asarray(src.convert("RGB").resize((245, 342)), dtype=np.int16)
    variants = []
    for p in sorted((data_root / "augmented" / "sv03.5-001").iterdir()):
        with Image.open(p) as im:
            assert im.mode == "RGB"
            assert min(im.size) >= 224
            arr = np.asarray(im.convert("RGB").resize((245, 342)), dtype=np.int16)
        assert np.abs(arr - src_arr).mean() > 5
        variants.append(arr)
    assert np.abs(variants[0] - variants[1]).mean() > 1


# 18. Training split

def test_train_csv_lists_reference_and_augmented_images(data_root):
    from augment import augment

    augment(data_root, variants=2, seed=42)

    with open(data_root / "train.csv", newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    assert rows[0].keys() == {"path", "card_id"}
    assert len(rows) == 9  # 3 cards x (1 reference + 2 variants)
    for row in rows:
        assert (data_root / row["path"]).is_file()
        assert row["card_id"] in row["path"]
    assert {"reference/sv03.5-001.png", "augmented/sv03.5-001/sv03.5-001_aug01.jpg"} <= {r["path"] for r in rows}


def test_missing_reference_image_is_reported_not_fatal(data_root):
    from augment import augment

    (data_root / "reference" / "sv03.5-002.png").unlink()

    result = augment(data_root, variants=2, seed=42)

    assert result["missing"] == ["sv03.5-002"]
    assert result["written"] == 4
    assert not (data_root / "augmented" / "sv03.5-002").exists()
