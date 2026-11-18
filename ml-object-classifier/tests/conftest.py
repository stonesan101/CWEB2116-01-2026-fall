"""Shared test helpers for the Story #17 card dataset tools.

No test may reach the network: an autouse fixture blocks sockets, and the
TCGdex API is replaced by FakeTransport serving recorded JSON from
tests/fixtures/tcgdex.
"""
import io
import json
import socket
import sys
from pathlib import Path

import pytest
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))

FIXTURES = Path(__file__).parent / "fixtures" / "tcgdex"
BASE = "https://api.test/v2/en"


@pytest.fixture(autouse=True)
def block_network(monkeypatch):
    def refuse(*args, **kwargs):
        raise RuntimeError("tests must not use the network")

    monkeypatch.setattr(socket, "create_connection", refuse)
    monkeypatch.setattr(socket.socket, "connect", refuse)


class FakeTransport:
    """Stands in for the HTTP layer: url -> list of responses, served in order.

    A response is (status, body_bytes) or an exception instance to raise.
    The last response for a url repeats once the list runs out.
    """

    def __init__(self, routes=None):
        self.routes = {k: list(v) for k, v in (routes or {}).items()}
        self.calls = []

    def __call__(self, url, timeout):
        self.calls.append((url, timeout))
        if url not in self.routes:
            return 404, b'{"status":404}'
        queue = self.routes[url]
        item = queue.pop(0) if len(queue) > 1 else queue[0]
        if isinstance(item, BaseException):
            raise item
        return item

    def urls(self):
        return [u for u, _ in self.calls]


def fixture_bytes(name):
    return (FIXTURES / name).read_bytes()


def card_png(color, size=(245, 342)):
    """A small stand-in card image."""
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, "PNG")
    return buf.getvalue()


CARD_IDS = ["sv03.5-001", "sv03.5-002", "sv03.5-003"]
COLORS = {"sv03.5-001": (60, 160, 80), "sv03.5-002": (40, 120, 200), "sv03.5-003": (200, 60, 50)}


def image_url(card_id):
    card = json.loads(fixture_bytes(f"card_{card_id}.json"))
    return card["image"] + "/high.png"


def tcgdex_routes(base=BASE):
    """Routes for set sv03.5 (3 cards), an empty set and an unknown set/card."""
    routes = {
        f"{base}/sets/sv03.5": [(200, fixture_bytes("set_sv03.5.json"))],
        f"{base}/sets/sv-empty": [(200, json.dumps({"id": "sv-empty", "name": "Empty", "cards": []}).encode())],
        f"{base}/sets/zzz": [(404, fixture_bytes("not_found.json"))],
        f"{base}/cards/zzz-999": [(404, fixture_bytes("not_found.json"))],
    }
    for cid in CARD_IDS:
        routes[f"{base}/cards/{cid}"] = [(200, fixture_bytes(f"card_{cid}.json"))]
        routes[image_url(cid)] = [(200, card_png(COLORS[cid]))]
    return routes


@pytest.fixture
def transport():
    return FakeTransport(tcgdex_routes())


@pytest.fixture
def make_client(tmp_path):
    from card_api import CardApiClient

    def make(transport, **kwargs):
        kwargs.setdefault("base_url", BASE)
        kwargs.setdefault("cache_dir", tmp_path / "cache")
        kwargs.setdefault("sleep", lambda s: None)
        return CardApiClient(transport=transport, **kwargs)

    return make
