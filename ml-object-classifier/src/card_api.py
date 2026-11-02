"""TCGdex card API client: card data for the dataset and for card lookup.

  client = CardApiClient(cache_dir="data/card-ref/.cache")
  client.get_set_cards("sv03.5")   # every card in a set
  client.get_card("sv03.5-025")    # one card by id
  client.download(card.image_url)  # image bytes

The base URL comes from CARD_API_BASE_URL (default: TCGdex English). TCGdex
needs no API key. JSON responses are cached on disk so re-runs make no network
calls; 429 and 5xx responses and timeouts are retried with exponential backoff.
"""
import hashlib
import json
import os
import socket
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

DEFAULT_BASE_URL = "https://api.tcgdex.net/v2/en"
USER_AGENT = "poki-card-scanner-dataset/1.0 (CWEB2116 course project)"


class CardApiError(Exception):
    """The card API could not answer (after retries)."""


class CardNotFound(CardApiError):
    """The card or set id does not exist in the card API."""


@dataclass(frozen=True)
class Card:
    id: str
    name: str
    set_id: str
    set_name: str
    number: str
    rarity: str
    image_url: Optional[str]


def urllib_transport(url, timeout):
    """GET url and return (status, body). Timeouts raise socket.timeout/URLError."""
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


class CardApiClient:
    def __init__(self, base_url=None, cache_dir=None, transport=urllib_transport,
                 timeout=10.0, max_retries=3, backoff=1.0, sleep=time.sleep):
        self.base_url = (base_url or os.environ.get("CARD_API_BASE_URL") or DEFAULT_BASE_URL).rstrip("/")
        self.cache_dir = Path(cache_dir) if cache_dir else None
        self.transport = transport
        self.timeout = timeout
        self.max_retries = max_retries
        self.backoff = backoff
        self.sleep = sleep

    def get_set_cards(self, set_id):
        data = self._get_json(f"/sets/{set_id}", what=f"set {set_id}")
        return [self.get_card(brief["id"]) for brief in data.get("cards", [])]

    def get_card(self, card_id):
        data = self._get_json(f"/cards/{card_id}", what=f"card {card_id}")
        card_set = data.get("set") or {}
        image = data.get("image")
        return Card(
            id=data["id"],
            name=data.get("name", ""),
            set_id=card_set.get("id", ""),
            set_name=card_set.get("name", ""),
            number=str(data.get("localId", "")),
            rarity=data.get("rarity") or "",
            image_url=f"{image}/high.png" if image else None,
        )

    def download(self, url):
        """Raw bytes of url (not cached; the dataset folder is the cache)."""
        return self._request(url, what=url)

    def _get_json(self, path, what):
        url = self.base_url + path
        cached = self._cache_path(url)
        if cached and cached.exists():
            return json.loads(cached.read_text(encoding="utf-8"))
        body = self._request(url, what)
        try:
            data = json.loads(body)
        except ValueError as e:
            raise CardApiError(f"{what}: response is not JSON") from e
        if cached:
            cached.parent.mkdir(parents=True, exist_ok=True)
            cached.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        return data

    def _cache_path(self, url):
        if not self.cache_dir:
            return None
        return self.cache_dir / (hashlib.sha256(url.encode()).hexdigest()[:32] + ".json")

    def _request(self, url, what):
        for attempt in range(self.max_retries + 1):
            try:
                status, body = self.transport(url, self.timeout)
            except (socket.timeout, TimeoutError, urllib.error.URLError, ConnectionError) as e:
                problem = f"{what}: request timed out or failed ({e})"
            else:
                if status == 200:
                    return body
                if status == 404:
                    raise CardNotFound(f"{what} not found (HTTP 404)")
                if status != 429 and status < 500:
                    raise CardApiError(f"{what}: HTTP {status}")
                problem = f"{what}: HTTP {status}"
            if attempt < self.max_retries:
                self.sleep(self.backoff * 2 ** attempt)
        raise CardApiError(f"{problem} after {self.max_retries + 1} attempts")
