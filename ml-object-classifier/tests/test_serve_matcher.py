"""Story #53: the card-recognition service (src/serve_matcher.py).

Uses a tiny model folder built in tmp_path from a random-weight ResNet-18,
so no trained model and no network are needed.
"""
import io
import json
import socket
import subprocess
import sys
import threading
from http.client import HTTPConnection
from pathlib import Path

import pytest
import torch
from PIL import Image

from conftest import COLORS

ROOT = Path(__file__).resolve().parents[1]
CARDS = ["sv03.5-001", "sv03.5-002", "sv03.5-003", "sv03.5-004", "sv03.5-005", "sv03.5-006"]
NAMES = {c: f"Card {i}" for i, c in enumerate(CARDS, start=1)}
PALETTE = list(COLORS.values()) + [(240, 220, 40), (120, 40, 160), (20, 20, 20)]


def _image(card_id):
    """A distinct stand-in photo per card: a color block with a stripe."""
    i = CARDS.index(card_id)
    im = Image.new("RGB", (96, 132), PALETTE[i])
    for y in range(10 + i * 18, 22 + i * 18):
        for x in range(96):
            im.putpixel((x, y), (255 - PALETTE[i][0], 255 - PALETTE[i][1], 255 - PALETTE[i][2]))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def _write_model(folder, threshold=0.5, version="card-matcher-test"):
    from card_matcher import CardIndex, build_backbone, embed

    folder.mkdir(parents=True, exist_ok=True)
    torch.manual_seed(0)
    model = build_backbone("resnet18", pretrained=False)
    torch.save(model.state_dict(), folder / "backbone.pt")
    paths = []
    for c in CARDS:
        p = folder / f"_{c}.png"
        p.write_bytes(_image(c))
        paths.append(p)
    CardIndex(embed(model, paths, 64), CARDS, NAMES).save(folder)
    for p in paths:
        p.unlink()
    (folder / "matcher.json").write_text(json.dumps({
        "model_version": version, "architecture": "resnet18", "image_size": 64,
        "threshold": threshold}), encoding="utf-8")
    return folder


@pytest.fixture(scope="module")
def model_dir(tmp_path_factory):
    return _write_model(tmp_path_factory.mktemp("model") / "card-matcher-test")


@pytest.fixture(scope="module")
def service(model_dir):
    from serve_matcher import MatcherService, load_model_dir
    return MatcherService(load_model_dir(model_dir))


# --- AC1: model folder from MODEL_DIR, /health ---------------------------------

def test_loads_model_from_MODEL_DIR(model_dir):
    from serve_matcher import model_dir_from_env
    assert model_dir_from_env({"MODEL_DIR": str(model_dir)}) == model_dir


def test_refuses_when_MODEL_DIR_unset():
    from serve_matcher import ModelDirError, model_dir_from_env
    with pytest.raises(ModelDirError, match="MODEL_DIR"):
        model_dir_from_env({})
    with pytest.raises(ModelDirError, match="MODEL_DIR"):
        model_dir_from_env({"MODEL_DIR": "  "})


def test_no_model_path_is_hard_coded():
    text = (ROOT / "src" / "serve_matcher.py").read_text(encoding="utf-8")
    assert "ml-artifacts" not in text and "card-matcher-v0" not in text


def test_health_returns_model_version(service):
    status, body = service.handle("GET", "/health", b"", None)
    assert status == 200
    assert body == {"status": "ok", "modelVersion": "card-matcher-test", "cards": len(CARDS)}


# --- AC2: top match plus 5 candidates, known flag -----------------------------

def test_identify_returns_top_match_and_five_candidates(service):
    status, body = service.handle("POST", "/identify", _image("sv03.5-003"), "image/png")
    assert status == 200
    assert body["cardId"] == "sv03.5-003"
    assert body["name"] == "Card 3"
    assert body["known"] is True
    assert body["score"] == pytest.approx(1.0, abs=1e-4)
    assert body["modelVersion"] == "card-matcher-test"
    assert len(body["candidates"]) == 5
    assert body["candidates"][0] == {"cardId": "sv03.5-003", "name": "Card 3", "score": body["score"]}
    scores = [c["score"] for c in body["candidates"]]
    assert scores == sorted(scores, reverse=True)


def test_known_is_false_below_threshold(tmp_path):
    from serve_matcher import MatcherService, load_model_dir
    strict = MatcherService(load_model_dir(_write_model(tmp_path / "strict", threshold=1.5)))
    status, body = strict.handle("POST", "/identify", _image("sv03.5-001"), "image/png")
    assert status == 200
    assert body["known"] is False
    assert body["cardId"] == "sv03.5-001"  # still the best guess, flagged as unknown


# --- AC3: refusals ------------------------------------------------------------

def test_refuses_missing_model_dir(tmp_path):
    from serve_matcher import ModelDirError, load_model_dir
    with pytest.raises(ModelDirError, match="does not exist"):
        load_model_dir(tmp_path / "nope")


def test_refuses_incomplete_model_dir_and_names_missing_files(tmp_path, model_dir):
    from serve_matcher import ModelDirError, load_model_dir
    partial = tmp_path / "partial"
    partial.mkdir()
    (partial / "matcher.json").write_text((model_dir / "matcher.json").read_text())
    with pytest.raises(ModelDirError) as e:
        load_model_dir(partial)
    for name in ("backbone.pt", "index.npy", "labels.json"):
        assert name in str(e.value)
    assert "matcher.json" not in str(e.value)


def test_refuses_unreadable_matcher_json(tmp_path, model_dir):
    from serve_matcher import ModelDirError, load_model_dir
    broken = tmp_path / "broken"
    broken.mkdir()
    for f in model_dir.iterdir():
        (broken / f.name).write_bytes(f.read_bytes())
    (broken / "matcher.json").write_text("{not json")
    with pytest.raises(ModelDirError, match="matcher.json"):
        load_model_dir(broken)


def test_main_exits_with_clear_error_when_model_missing(tmp_path, capsys):
    from serve_matcher import main
    assert main([], env={"MODEL_DIR": str(tmp_path / "nope")}) == 2
    assert "does not exist" in capsys.readouterr().err


def test_empty_upload_is_400(service):
    status, body = service.handle("POST", "/identify", b"", "image/jpeg")
    assert status == 400
    assert body["error"]["code"] == "IMAGE_REQUIRED"


def test_non_image_upload_is_415(service):
    status, body = service.handle("POST", "/identify", b"hello, not a picture", "text/plain")
    assert status == 415
    assert body["error"]["code"] == "INVALID_FILE"


def test_corrupt_image_is_400(service):
    # Starts like a PNG but the rest is garbage.
    status, body = service.handle("POST", "/identify", b"\x89PNG\r\n\x1a\n" + b"\0" * 40, "image/png")
    assert status == 400
    assert body["error"]["code"] == "INVALID_IMAGE"


def test_oversized_upload_is_413(model_dir):
    from serve_matcher import MatcherService, load_model_dir
    small = MatcherService(load_model_dir(model_dir), max_bytes=100)
    status, body = small.handle("POST", "/identify", _image("sv03.5-001"), "image/png")
    assert status == 413


def test_unknown_route_is_404(service):
    assert service.handle("GET", "/nope", b"", None)[0] == 404
    assert service.handle("GET", "/identify", b"", None)[0] == 405


# --- AC4: same answer as predict_card.py --------------------------------------

def test_same_card_as_predict_card(tmp_path, model_dir, service):
    for card in ("sv03.5-002", "sv03.5-005"):
        photo = tmp_path / f"{card}.png"
        photo.write_bytes(_image(card))
        out = subprocess.run(
            [sys.executable, str(ROOT / "src" / "predict_card.py"), "--model-dir", str(model_dir),
             "--image", str(photo)], capture_output=True, text=True, encoding="utf-8", check=True)
        expected = json.loads(out.stdout)
        _, body = service.handle("POST", "/identify", photo.read_bytes(), "image/png")
        assert body["cardId"] == expected["top"][0]["card_id"]
        assert body["score"] == pytest.approx(expected["top"][0]["score"], abs=1e-5)
        assert [c["cardId"] for c in body["candidates"]] == [c["card_id"] for c in expected["top"]]


# --- Real HTTP on loopback only ------------------------------------------------

@pytest.fixture
def loopback_only(monkeypatch):
    """conftest blocks every socket; allow connections to 127.0.0.1 only."""
    import _socket

    def connect(self, address):
        if address[0] != "127.0.0.1":
            raise RuntimeError("tests must not use the network")
        return _socket.socket.connect(self, address)

    def create_connection(address, timeout=None, *args, **kwargs):
        if address[0] != "127.0.0.1":
            raise RuntimeError("tests must not use the network")
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        if timeout is not None:
            s.settimeout(timeout)
        s.connect(address)
        return s

    monkeypatch.setattr(socket.socket, "connect", connect)
    monkeypatch.setattr(socket, "create_connection", create_connection)


def test_http_round_trip_on_loopback(service, loopback_only):
    from serve_matcher import make_server
    server = make_server(service, "127.0.0.1", 0)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        conn = HTTPConnection("127.0.0.1", server.server_address[1], timeout=30)
        conn.request("GET", "/health")
        r = conn.getresponse()
        assert r.status == 200 and json.loads(r.read())["modelVersion"] == "card-matcher-test"

        conn.request("POST", "/identify", body=_image("sv03.5-004"), headers={"Content-Type": "image/png"})
        r = conn.getresponse()
        assert r.status == 200
        assert r.getheader("Content-Type") == "application/json"
        assert json.loads(r.read())["cardId"] == "sv03.5-004"

        conn.request("POST", "/identify", body=b"", headers={"Content-Type": "image/png"})
        r = conn.getresponse()
        assert r.status == 400
        r.read()
        conn.close()
    finally:
        server.shutdown()
        server.server_close()


# --- AC10: README and Git ------------------------------------------------------

def test_readme_explains_demo_startup():
    text = (ROOT.parent / "README.md").read_text(encoding="utf-8")
    section = text.split("## Card recognition demo", 1)[1].split("\n## ", 1)[0]
    for word in ("serve_matcher.py", "MODEL_DIR", "card-matcher-v0.4.0", "CARD_MATCHER_URL",
                 "dart run auth_server/bin/server.dart", "flutter run"):
        assert word in section, word


def test_no_model_files_tracked():
    try:
        files = subprocess.run(["git", "ls-files"], cwd=ROOT.parent, capture_output=True, text=True,
                               check=True).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        pytest.skip("git not available")
    model_exts = (".pt", ".pth", ".onnx", ".onnx.data", ".npy")
    tracked = [f for f in files if f.endswith(model_exts) or f.endswith("labels.json")]
    assert tracked == []
