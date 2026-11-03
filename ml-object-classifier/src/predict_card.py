"""Identify a card photo with a trained card matcher (Story #47).

Usage: python src/predict_card.py --model-dir C:\\ml-artifacts\\models\\card-matcher-v0.2.0 --image photo.jpg
Prints JSON: {"card_id": <best id or "unknown">, "top": [{card_id, name, score} x5], "model_version": ...}
"""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from card_matcher import CardPredictor  # noqa: E402


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model-dir", required=True, type=Path)
    ap.add_argument("--image", required=True, type=Path)
    ap.add_argument("--top", type=int, default=5)
    a = ap.parse_args(argv)
    print(json.dumps(CardPredictor.load(a.model_dir).predict(a.image, k=a.top), indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
