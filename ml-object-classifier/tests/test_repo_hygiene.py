"""Story #17 criteria 5, 13, 14 and 15: what lives in the repo."""
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
DATASET_CARD = ROOT / "docs" / "DATASET.md"
IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".heic", ".zip"}


def test_api_url_only_defined_in_card_api():
    hits = [p.relative_to(ROOT).as_posix()
            for p in list(ROOT.glob("*.py")) + list((ROOT / "src").glob("*.py")) + list((ROOT / "config").glob("*"))
            if "tcgdex.net" in p.read_text(encoding="utf-8")]
    assert hits == ["src/card_api.py"]


def test_dataset_card_has_required_sections():
    text = DATASET_CARD.read_text(encoding="utf-8")
    for heading in ("## Source API", "## Date pulled", "## Sets", "## Counts", "## Real phone photos",
                    "## Seeds", "## Manifest SHA-256", "## Known limitations", "## How to rebuild"):
        assert heading in text, heading
    assert "api.tcgdex.net" in text


def test_dataset_card_has_copyright_notice():
    text = DATASET_CARD.read_text(encoding="utf-8")
    assert "© Nintendo / Creatures / GAME FREAK / The Pokémon Company" in text
    assert "not redistributed" in text


def test_dataset_card_records_approval():
    """19: the data source is approved, by whom and when."""
    text = DATASET_CARD.read_text(encoding="utf-8")
    section = text.split("## Approval", 1)[1].split("\n## ", 1)[0]
    assert "Approved by:" in section
    assert "Date:" in section


def test_dataset_card_has_privacy_rules():
    """20: no sensitive personal images."""
    text = DATASET_CARD.read_text(encoding="utf-8")
    section = text.split("## Privacy", 1)[1].split("\n## ", 1)[0]
    for word in ("faces", "IDs", "screens", "addresses", "reviewed by hand", "EXIF/GPS"):
        assert word in section, word


def test_dataset_card_lists_classes():
    """Original criterion 1: classes selected."""
    text = DATASET_CARD.read_text(encoding="utf-8")
    assert "## Classes" in text
    assert "card id" in text.split("## Classes", 1)[1].split("\n## ", 1)[0]


def test_gitignore_covers_data_and_env():
    lines = {l.strip() for l in (ROOT / ".gitignore").read_text(encoding="utf-8").splitlines()}
    assert {"data/", ".env", ".venv/"} <= lines


@pytest.mark.skipif(shutil.which("git") is None, reason="git not installed")
def test_no_images_tracked_in_classifier():
    out = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "."],
                         cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
    assert [f for f in out if Path(f).suffix.lower() in IMAGE_EXTS] == []
