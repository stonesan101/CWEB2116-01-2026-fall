"""Story #49: realistic synthetic phone photos (phone-v2) and a per-card stress set.

Tiny generated cards, CPU only, no network (the conftest fixture blocks sockets).
"""
import csv
import hashlib
import json

import numpy as np
import pytest
import yaml
from PIL import Image

from conftest import CARD_IDS, COLORS


@pytest.fixture
def data_root(tmp_path):
    """A reference set like build_reference_set.py writes, with three two-tone cards."""
    root = tmp_path / "data"
    ref = root / "reference"
    ref.mkdir(parents=True)
    with open(root / "manifest.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_id", "name", "set_id", "set_name", "number", "rarity",
                    "source_url", "sha256", "width", "height"])
        for cid in CARD_IDS:
            im = Image.new("RGB", (245, 342), COLORS[cid])
            im.paste((250, 220, 40), (20, 20, 225, 170))
            im.save(ref / f"{cid}.png")
            w.writerow([cid, cid, "sv03.5", "151", cid[-3:], "Common", "", "", 245, 342])
    return root


def digest(root, folder="augmented"):
    h = hashlib.sha256()
    for p in sorted((root / folder).rglob("*.jpg")):
        h.update(p.relative_to(root).as_posix().encode())
        h.update(p.read_bytes())
    return h.hexdigest()


def gray(value=128, size=(200, 200)):
    return Image.new("RGB", size, (value, value, value))


def arr(im):
    return np.asarray(im.convert("RGB"), dtype=np.float64)


# 1. Profile picks the generator; phone-v1 is unchanged

# sha256 of augment(variants=2, seed=42) on this fixture, recorded with the #47 code (a0ef70a)
# before any #49 change.
V1_DIGEST = "a8868c56c49367f5140399b46f8e4d8bdba01c64a8226633604b7f1ef16771c8"


def test_phone_v1_output_is_unchanged(data_root):
    from augment import augment

    augment(data_root, variants=2, seed=42, profile="phone-v1")

    assert digest(data_root) == V1_DIGEST


def test_default_profile_is_phone_v1(data_root):
    from augment import augment

    augment(data_root, variants=2, seed=42)

    assert digest(data_root) == V1_DIGEST


def test_phone_v2_differs_from_phone_v1(data_root):
    from augment import augment

    augment(data_root, variants=2, seed=42, profile="phone-v2")

    assert digest(data_root) != V1_DIGEST
    assert len(list((data_root / "augmented").rglob("*.jpg"))) == 6


def test_unknown_profile_errors(data_root):
    from augment import augment

    with pytest.raises(ValueError, match="phone-v9"):
        augment(data_root, variants=2, seed=42, profile="phone-v9")
    assert not (data_root / "augmented").exists()


# 2. Each phone-v2 effect does what it says

def test_noise_raises_variation_of_a_flat_image():
    from augment import add_noise

    out = add_noise(gray(), np.random.default_rng(0))

    assert out.size == (200, 200) and out.mode == "RGB"
    assert arr(out).std() > 3
    assert abs(arr(out).mean() - 128) < 4  # noise, not a brightness change


def test_shadow_darkens_one_side_more_than_the_other():
    from augment import add_shadow

    out = arr(add_shadow(gray(200), np.random.default_rng(1)))

    halves = [out[:, :100].mean(), out[:, 100:].mean(), out[:100].mean(), out[100:].mean()]
    assert max(abs(halves[0] - halves[1]), abs(halves[2] - halves[3])) > 10
    assert out.mean() < 200  # darker overall, never brighter
    assert out.max() <= 200


def test_motion_blur_smooths_sharp_edges():
    from augment import motion_blur

    stripes = np.zeros((200, 200, 3), dtype=np.uint8)
    stripes[::4] = 255
    stripes[:, ::4] = 255
    src = Image.fromarray(stripes)

    out = arr(motion_blur(src, np.random.default_rng(2)))

    def edges(a):
        return np.abs(np.diff(a, axis=0)).mean() + np.abs(np.diff(a, axis=1)).mean()

    assert edges(out) < 0.8 * edges(arr(src))


def test_color_cast_shifts_the_red_blue_balance():
    from augment import color_cast

    shifts = []
    for seed in range(6):
        out = arr(color_cast(gray(), np.random.default_rng(seed)))
        shifts.append(out[..., 0].mean() - out[..., 2].mean())

    assert all(abs(s) > 4 for s in shifts)
    assert min(shifts) < 0 < max(shifts)  # both warm and cool casts happen


def test_moire_adds_a_periodic_pattern():
    from augment import moire

    out = arr(moire(gray(), np.random.default_rng(3))).mean(axis=2)

    assert out.std() > 2
    spectrum = np.abs(np.fft.fft2(out - out.mean()))
    spectrum[0, 0] = 0
    assert spectrum.max() > 20 * np.median(spectrum)  # a strong single frequency, not noise


def test_cut_off_leaves_part_of_the_card_outside_the_frame():
    from augment import CANVAS, cut_off_position

    for seed in range(20):
        w, h = 300, 420
        x, y = cut_off_position((w, h), np.random.default_rng(seed), max_cut=0.2)
        outside = x < 0 or y < 0 or x + w > CANVAS[0] or y + h > CANVAS[1]
        assert outside
        vis_w = min(x + w, CANVAS[0]) - max(x, 0)
        vis_h = min(y + h, CANVAS[1]) - max(y, 0)
        assert vis_w * vis_h >= (1 - 0.2) * w * h - 1  # never more than max_cut hidden


def test_phone_v2_images_are_valid_photos(data_root):
    from augment import augment

    augment(data_root, variants=3, seed=5, profile="phone-v2")

    for p in (data_root / "augmented").rglob("*.jpg"):
        with Image.open(p) as im:
            assert im.mode == "RGB" and min(im.size) >= 224


# 3. variants_per_card from config; phone-v2 is reproducible

def test_variants_per_card_and_profile_read_from_config(data_root, tmp_path):
    import augment

    config = tmp_path / "dataset.yaml"
    config.write_text(yaml.safe_dump({"data_root": str(data_root),
                                      "augment": {"variants_per_card": 4, "seed": 3, "profile": "phone-v2"}}))

    assert augment.main(["--config", str(config)]) == 0

    for cid in CARD_IDS:
        assert len(list((data_root / "augmented" / cid).glob("*.jpg"))) == 4
    assert json.loads((data_root / "augment.json").read_text())["profile"] == "phone-v2"


def test_phone_v2_same_seed_gives_identical_files(data_root):
    from augment import augment

    augment(data_root, variants=3, seed=11, profile="phone-v2")
    first = digest(data_root)
    augment(data_root, variants=3, seed=11, profile="phone-v2")

    assert digest(data_root) == first


def test_phone_v2_different_seed_gives_different_files(data_root):
    from augment import augment

    augment(data_root, variants=3, seed=11, profile="phone-v2")
    first = digest(data_root)
    augment(data_root, variants=3, seed=12, profile="phone-v2")

    assert digest(data_root) != first


# 4. augment.json records the profile and copy count

def test_augment_json_records_profile_and_count(data_root):
    from augment import augment

    augment(data_root, variants=3, seed=9, profile="phone-v2")

    meta = json.loads((data_root / "augment.json").read_text(encoding="utf-8"))
    assert meta == {"profile": "phone-v2", "variants_per_card": 3, "seed": 9}


# 5. Stress set: every card, its own seed, never the training seed

def test_stress_set_covers_every_card(data_root):
    from make_stress_set import make_stress_set

    result = make_stress_set(data_root, variants=2, seed=1001, train_seed=42)

    with open(data_root / "stress.csv", newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    assert result["written"] == 6
    assert sorted({r["card_id"] for r in rows}) == CARD_IDS
    assert len(rows) == 6
    for r in rows:
        assert r["path"].startswith(f"stress/{r['card_id']}/{r['card_id']}_stress")
        assert (data_root / r["path"]).is_file()


def test_stress_set_refuses_the_training_seed(data_root):
    from make_stress_set import make_stress_set

    with pytest.raises(ValueError, match="seed"):
        make_stress_set(data_root, variants=2, seed=42, train_seed=42)
    assert not (data_root / "stress.csv").exists()
    assert not (data_root / "stress").exists()


def test_stress_set_differs_from_training_copies_and_stays_out_of_train_csv(data_root):
    from augment import augment
    from make_stress_set import make_stress_set

    augment(data_root, variants=2, seed=42, profile="phone-v2")
    make_stress_set(data_root, variants=2, seed=1001, train_seed=42)

    train_bytes = {p.read_bytes() for p in (data_root / "augmented").rglob("*.jpg")}
    stress_bytes = {p.read_bytes() for p in (data_root / "stress").rglob("*.jpg")}
    assert not train_bytes & stress_bytes
    with open(data_root / "train.csv", newline="", encoding="utf-8") as f:
        assert not any(r["path"].startswith("stress/") for r in csv.DictReader(f))


def test_stress_set_is_reproducible(data_root):
    from make_stress_set import make_stress_set

    make_stress_set(data_root, variants=2, seed=1001, train_seed=42)
    first = digest(data_root, "stress")
    make_stress_set(data_root, variants=2, seed=1001, train_seed=42)

    assert digest(data_root, "stress") == first


def test_stress_cli_reads_seed_and_count_from_config(data_root, tmp_path):
    import make_stress_set

    config = tmp_path / "dataset.yaml"
    config.write_text(yaml.safe_dump({"data_root": str(data_root), "augment": {"seed": 42},
                                      "stress": {"variants_per_card": 3, "seed": 777}}))

    assert make_stress_set.main(["--config", str(config)]) == 0
    assert len(list((data_root / "stress").rglob("*.jpg"))) == 9

    config.write_text(yaml.safe_dump({"data_root": str(data_root), "augment": {"seed": 42},
                                      "stress": {"variants_per_card": 3, "seed": 42}}))
    assert make_stress_set.main(["--config", str(config)]) == 1
