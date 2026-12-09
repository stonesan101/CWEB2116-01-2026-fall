"""Story #77 criteria 1 to 5: find the card in a photo, the same way when training, evaluating and serving."""
import csv
import io
import json

import numpy as np
import pytest
from PIL import Image, ImageDraw

from test_multi_set import BOTH_IDS, _pattern, data_root  # noqa: F401

DESK = (190, 160, 120)


def card(size=(200, 280), seed=0):
    """A busy card-like picture: border, title bar, art and text lines."""
    rng = np.random.default_rng(seed)
    im = Image.new("RGB", size, (60, 90, 190))
    d = ImageDraw.Draw(im)
    w, h = size
    d.rectangle((0, 0, w - 1, h - 1), outline=(210, 210, 215), width=8)
    art = Image.fromarray(rng.integers(0, 255, (12, 16, 3), dtype=np.uint8)).resize((w - 40, h // 2 - 30), Image.NEAREST)
    im.paste(art, (20, 30))
    for y in range(h // 2 + 15, h - 20, 14):
        d.line((20, y, w - 24, y), fill=(240, 240, 240), width=4)
    return im


def desk(size=(720, 1280)):
    rng = np.random.default_rng(7)
    noise = rng.normal(0, 3, (size[1] // 8, size[0] // 8, 1))
    return Image.fromarray(np.clip(np.array(DESK) + noise, 0, 255).astype(np.uint8), "RGB").resize(size, Image.BILINEAR)


def photo(card_size=(220, 308), at=(240, 420), size=(720, 1280), rotate=0):
    im = desk(size)
    c = card(card_size)
    im.paste(c.rotate(rotate, expand=True) if rotate else c, at)
    return im


def iou(a, b):
    w = max(0, min(a[2], b[2]) - max(a[0], b[0]))
    h = max(0, min(a[3], b[3]) - max(a[1], b[1]))
    area = lambda r: (r[2] - r[0]) * (r[3] - r[1])  # noqa: E731
    return w * h / (area(a) + area(b) - w * h)


# 1. The card is found, wherever it is, and turned upright

@pytest.mark.parametrize("at", [(40, 60), (240, 420), (460, 900), (60, 900)])
def test_small_card_is_found_anywhere(at):
    from card_crop import find_card

    box = find_card(photo(at=at))
    assert iou(box, (*at, at[0] + 220, at[1] + 308)) > 0.6


@pytest.mark.parametrize("width", [150, 220, 320, 420])
def test_card_is_found_at_different_sizes(width):
    from card_crop import find_card

    h = round(width * 1.4)
    box = find_card(photo(card_size=(width, h), at=(150, 300)))
    assert iou(box, (150, 300, 150 + width, 300 + h)) > 0.6


def test_views_are_the_whole_photo_and_the_upright_card():
    from card_crop import card_views

    im = photo()
    views = card_views(im)
    assert views[0].size == im.size
    assert len(views) == 2
    assert views[1].height > views[1].width and views[1].width < 320


@pytest.mark.parametrize("turn", [90, 270])
def test_sideways_card_gets_both_upright_turns(turn):
    from card_crop import card_views

    views = card_views(photo(rotate=turn, at=(180, 480)))
    assert len(views) == 3, "whole photo, and the card turned each way"
    assert all(v.height > v.width for v in views[1:])
    upright = np.asarray(card().resize((100, 140)).convert("L"), float)
    best = min(np.abs(np.asarray(v.resize((100, 140)).convert("L"), float) - upright).mean() for v in views[1:])
    assert best < 45


def test_exif_rotation_is_respected(tmp_path):
    from card_matcher import open_views

    im = photo()
    exif = Image.Exif()
    exif[0x0112] = 6  # stored sideways, shown turned 90 degrees clockwise
    im.rotate(90, expand=True).save(tmp_path / "x.jpg", exif=exif, quality=95)
    assert open_views(tmp_path / "x.jpg", crop=True)[0].size == im.size
    assert open_views(tmp_path / "x.jpg", crop=False)[0].size == im.size


# 2. Edge cases

def test_no_card_falls_back_to_a_center_crop():
    from card_crop import card_views, find_card

    im = desk()
    assert find_card(im) is None
    views = card_views(im)
    assert len(views) == 2 and views[0].size == im.size
    assert views[1].size == (round(720 * .8), round(1280 * .8))


def test_card_filling_the_frame_is_not_cut_into():
    from card_crop import card_views, find_card

    im = card((700, 980))
    box = find_card(im)
    assert box is None or iou(box, (0, 0, *im.size)) > 0.9
    assert card_views(im)[0].size == im.size, "the whole photo is always kept"


@pytest.mark.parametrize("im", [Image.new("RGB", (1, 1)), Image.new("RGB", (3, 400), (9, 9, 9)),
                                Image.new("RGB", (640, 480), (255, 255, 255)), Image.new("L", (64, 64), 7),
                                Image.new("RGBA", (50, 70), (0, 0, 0, 0)), Image.new("P", (40, 40))])
def test_blank_and_tiny_images_do_not_crash(im):
    from card_crop import card_views, find_card

    assert find_card(im) is None
    views = card_views(im)
    assert views[0].size == im.size and all(v.width > 0 and v.height > 0 for v in views)


def test_largest_of_two_cards_is_used():
    from card_crop import find_card

    im = desk()
    im.paste(card((110, 154), seed=1), (30, 40))
    im.paste(card((300, 420), seed=2), (300, 700))
    assert iou(find_card(im), (300, 700, 600, 1120)) > 0.6


def test_crop_needs_no_new_dependency():
    from pathlib import Path

    text = (Path(__file__).resolve().parents[1] / "src" / "card_crop.py").read_text(encoding="utf-8")
    imports = {line.split()[1].split(".")[0] for line in text.splitlines() if line.startswith(("import ", "from "))}
    assert imports <= {"numpy", "PIL"}


# 3. The same step everywhere

@pytest.fixture
def train_run(data_root, tmp_path, monkeypatch):  # noqa: F811
    pytest.importorskip("torch")
    from train_matcher import train

    monkeypatch.setenv("MODEL_ARTIFACT_DIR", str(tmp_path / "models"))
    monkeypatch.setenv("RESULTS_DIR", str(tmp_path / "results"))

    def run(version="m", **cfg):
        results = train({"model_version": version, "data_root": data_root, "pretrained": False, "image_size": 64,
                         "batch_size": 8, "fine_tune_epochs": 0, "export_onnx": False, "device": "cpu", **cfg})
        return tmp_path / "models" / version, results

    return run


def test_matcher_json_and_results_record_the_crop(train_run):
    folder, results = train_run(crop=True)
    assert json.loads((folder / "matcher.json").read_text(encoding="utf-8"))["crop"] is True
    assert results["crop"] is True


def test_models_without_the_setting_keep_their_old_behavior(train_run):
    from card_matcher import CardPredictor

    folder, _ = train_run()
    meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
    del meta["crop"]
    (folder / "matcher.json").write_text(json.dumps(meta), encoding="utf-8")
    assert CardPredictor.load(folder).crop is False


def small_photo(root, card_id):
    path = root / "photos_clean" / "val" / card_id / "es_small_001.jpg"
    path.parent.mkdir(parents=True, exist_ok=True)
    im = desk()
    im.paste(_pattern(BOTH_IDS.index(card_id)).resize((220, 302)), (240, 420))
    im.save(path, quality=92)
    return path


def test_best_view_decides_the_match(train_run, data_root):  # noqa: F811
    from card_matcher import CardPredictor, embed

    folder, _ = train_run(crop=True)
    p = CardPredictor.load(folder)
    path = small_photo(data_root, "me01-003")
    q = embed(p.model, [path], p.image_size, crop=True)
    best = p.index.search(q, 6)[0]
    each = p.index.search(q.vectors, 6)
    expected = {c: max(dict(view)[c] for view in each) for c, _ in best}
    assert dict(best) == pytest.approx(expected)
    assert [s for _, s in best] == sorted((s for _, s in best), reverse=True)


def test_search_handles_photos_with_different_numbers_of_views():
    from card_matcher import CardIndex, PhotoViews

    index = CardIndex(np.eye(3, dtype=np.float32), ["A", "B", "C"], {})
    q = PhotoViews(np.array([[1, 0, 0], [0, .9, .1], [0, 0, 1], [0, 1, 0]], dtype=np.float32), [0, 1, 1, 2])
    assert [r[0][0] for r in index.search(q, 1)] == ["A", "C", "B"]


def test_service_and_evaluation_give_the_same_answer(train_run, data_root):  # noqa: F811
    from card_matcher import CardPredictor, embed
    from serve_matcher import MatcherService, load_model_dir

    folder, _ = train_run(crop=True)
    path = small_photo(data_root, "me01-003")
    status, body = MatcherService(load_model_dir(folder)).handle("POST", "/identify", path.read_bytes(), "image/jpeg")
    p = CardPredictor.load(folder)
    card_id, score = p.index.search(embed(p.model, [path], p.image_size, crop=True), 1)[0][0]
    assert status == 200
    assert (body["cardId"], body["score"]) == (card_id, pytest.approx(score, abs=1e-5))


def test_evaluation_uses_the_models_setting_and_can_override_it(train_run, data_root, tmp_path, capsys):  # noqa: F811
    from evaluate_matcher import main

    on, _ = train_run("on", crop=True)
    off, _ = train_run("off", crop=False)
    csv_path = str(data_root / "stress.csv")

    def scored(*args):
        assert main(["--csv", csv_path, *map(str, args)]) == 0
        return json.loads(capsys.readouterr().out)

    assert scored("--model-dir", on)["crop"] is True
    assert scored("--model-dir", off)["crop"] is False
    assert scored("--model-dir", off, "--crop")["crop"] is True
    assert scored("--model-dir", on, "--no-crop")["crop"] is False


def test_evaluation_matches_training_with_crop(train_run, data_root):  # noqa: F811
    from evaluate_matcher import evaluate_model

    folder, results = train_run(crop=True)
    scored = evaluate_model(folder, data_root / "stress.csv")
    for key in ("stress_top1", "stress_unknown_rate", "stress_wrong_accepted_rate", "stress_by_set"):
        assert scored[key] == results[key]


# 4. and 5. Reference images whole; only the listed cards' photos are trained on, whole and cropped

def add_train_photo(root, card_id="me01-003"):
    rel = f"photos_clean/train/{card_id}/es_phone1_001.jpg"
    (root / rel).parent.mkdir(parents=True, exist_ok=True)
    small = desk()
    small.paste(_pattern(BOTH_IDS.index(card_id)).resize((220, 302)), (240, 420))
    small.save(root / rel, quality=92)
    with open(root / "train_photos.csv", "w", newline="", encoding="utf-8") as f:
        csv.writer(f).writerows([["path", "card_id"], [rel, card_id]])
    return root / rel


def test_only_real_training_photos_get_a_cropped_copy(train_run, data_root):  # noqa: F811
    add_train_photo(data_root)
    folder, _ = train_run(crop=True, train_photo_cards=["me01-003"])
    ids = json.loads((folder / "labels.json").read_text(encoding="utf-8"))["card_ids"]
    assert len(ids) == 14  # 6 reference + 6 augmented + 1 photo, whole and cropped
    folder, _ = train_run("plain", crop=False, train_photo_cards=["me01-003"])
    assert len(json.loads((folder / "labels.json").read_text(encoding="utf-8"))["card_ids"]) == 13


def test_sideways_training_photo_is_not_trained_on_upside_down(train_run, data_root):  # noqa: F811
    path = add_train_photo(data_root)
    with Image.open(path) as im:
        turned = im.rotate(90, expand=True)
    turned.save(path, quality=92)
    folder, _ = train_run(crop=True, train_photo_cards=["me01-003"])
    assert len(json.loads((folder / "labels.json").read_text(encoding="utf-8"))["card_ids"]) == 13


def test_service_survives_a_corrupt_or_tiny_image(train_run):
    from serve_matcher import MatcherService, load_model_dir

    service = MatcherService(load_model_dir(train_run(crop=True)[0]))
    buf = io.BytesIO()
    Image.new("RGB", (2, 2)).save(buf, "PNG")
    assert service.handle("POST", "/identify", buf.getvalue(), "image/png")[0] == 200
    assert service.handle("POST", "/identify", buf.getvalue()[:40], "image/png")[0] == 400
