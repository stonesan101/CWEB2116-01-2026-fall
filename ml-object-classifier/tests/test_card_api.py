"""Story #17 criteria 1 to 5: the TCGdex card API client."""
import json
import socket

import pytest

from conftest import BASE, CARD_IDS, FakeTransport, fixture_bytes, image_url, tcgdex_routes


# 1. Fetch all cards in a set with the needed fields

def test_get_set_cards_returns_all_cards_with_fields(make_client, transport):
    cards = make_client(transport).get_set_cards("sv03.5")

    assert [c.id for c in cards] == CARD_IDS
    bulbasaur = cards[0]
    assert bulbasaur.name == "Bulbasaur"
    assert bulbasaur.set_id == "sv03.5"
    assert bulbasaur.set_name == "151"
    assert bulbasaur.number == "001"
    assert bulbasaur.rarity == "Common"
    assert bulbasaur.image_url == image_url("sv03.5-001")


def test_get_set_cards_empty_set_returns_empty_list(make_client, transport):
    assert make_client(transport).get_set_cards("sv-empty") == []


def test_card_without_image_has_no_image_url(make_client):
    card = json.loads(fixture_bytes("card_sv03.5-002.json"))
    del card["image"]
    routes = tcgdex_routes()
    routes[f"{BASE}/cards/sv03.5-002"] = [(200, json.dumps(card).encode())]

    cards = make_client(FakeTransport(routes)).get_set_cards("sv03.5")

    assert cards[1].id == "sv03.5-002"
    assert cards[1].image_url is None


# 2. Fetch one card by id; unknown ids raise "card not found"

def test_get_card_returns_fields(make_client, transport):
    card = make_client(transport).get_card("sv03.5-003")

    assert (card.id, card.name, card.set_id, card.number) == ("sv03.5-003", "Venusaur ex", "sv03.5", "003")
    assert card.rarity
    assert card.image_url == image_url("sv03.5-003")


def test_get_card_unknown_id_raises_card_not_found(make_client, transport):
    from card_api import CardNotFound

    with pytest.raises(CardNotFound, match="zzz-999"):
        make_client(transport).get_card("zzz-999")


def test_get_set_unknown_set_raises_card_not_found(make_client, transport):
    from card_api import CardNotFound

    with pytest.raises(CardNotFound, match="zzz"):
        make_client(transport).get_set_cards("zzz")


# 3. Disk cache: a second run makes no network calls

def test_second_client_uses_disk_cache_without_network(make_client, transport, tmp_path):
    first = make_client(transport).get_set_cards("sv03.5")
    assert transport.calls

    offline = FakeTransport({})
    second = make_client(offline).get_set_cards("sv03.5")

    assert second == first
    assert offline.calls == []


def test_error_responses_are_not_cached(make_client, transport):
    from card_api import CardNotFound

    with pytest.raises(CardNotFound):
        make_client(transport).get_card("zzz-999")

    fixed = FakeTransport({f"{BASE}/cards/zzz-999": [(200, fixture_bytes("card_sv03.5-001.json"))]})
    assert make_client(fixed).get_card("zzz-999").name == "Bulbasaur"
    assert len(fixed.calls) == 1


# 4. Retries with backoff on 429/5xx, then a clear error; timeouts on every request

def test_429_then_success_retries_with_backoff(make_client):
    url = f"{BASE}/cards/sv03.5-001"
    fake = FakeTransport({url: [(429, b""), (429, b""), (200, fixture_bytes("card_sv03.5-001.json"))]})
    waits = []

    card = make_client(fake, sleep=waits.append, backoff=1.0).get_card("sv03.5-001")

    assert card.name == "Bulbasaur"
    assert len(fake.calls) == 3
    assert waits == [1.0, 2.0]


def test_repeated_5xx_raises_after_max_retries(make_client):
    from card_api import CardApiError, CardNotFound

    url = f"{BASE}/cards/sv03.5-001"
    fake = FakeTransport({url: [(503, b"")]})

    with pytest.raises(CardApiError, match="503") as err:
        make_client(fake, max_retries=3).get_card("sv03.5-001")

    assert not isinstance(err.value, CardNotFound)
    assert len(fake.calls) == 4  # first try + 3 retries


def test_timeout_is_retried_then_raises(make_client):
    from card_api import CardApiError

    url = f"{BASE}/cards/sv03.5-001"
    fake = FakeTransport({url: [socket.timeout("timed out")]})

    with pytest.raises(CardApiError, match="(?i)timed out"):
        make_client(fake, max_retries=2).get_card("sv03.5-001")

    assert len(fake.calls) == 3


def test_every_request_passes_timeout(make_client, transport):
    client = make_client(transport, timeout=7.5)
    for card in client.get_set_cards("sv03.5"):
        client.download(card.image_url)

    assert transport.calls
    assert all(timeout == 7.5 for _, timeout in transport.calls)


def test_404_and_400_are_not_retried(make_client):
    from card_api import CardApiError

    fake = FakeTransport({f"{BASE}/cards/bad": [(400, b"")]})
    with pytest.raises(CardApiError, match="400"):
        make_client(fake).get_card("bad")
    assert len(fake.calls) == 1


# 5. Base URL from CARD_API_BASE_URL, TCGdex English by default

def test_base_url_from_env(monkeypatch, tmp_path):
    from card_api import CardApiClient

    monkeypatch.setenv("CARD_API_BASE_URL", "https://mirror.test/v2/en/")
    fake = FakeTransport(tcgdex_routes("https://mirror.test/v2/en"))

    client = CardApiClient(transport=fake, cache_dir=tmp_path / "c", sleep=lambda s: None)
    client.get_card("sv03.5-001")

    assert client.base_url == "https://mirror.test/v2/en"
    assert fake.urls() == ["https://mirror.test/v2/en/cards/sv03.5-001"]


def test_default_base_url_is_tcgdex_en(monkeypatch):
    from card_api import CardApiClient

    monkeypatch.delenv("CARD_API_BASE_URL", raising=False)
    assert CardApiClient().base_url == "https://api.tcgdex.net/v2/en"
