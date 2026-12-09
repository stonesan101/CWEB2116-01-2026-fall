r"""Score an existing card matcher on any split CSV without retraining (Story #49).

  python src/evaluate_matcher.py --model-dir C:\ml-artifacts\models\card-matcher-v0.2.1 ^
      --csv data\card-ref\stress.csv

The CSV has (path, card_id) rows with paths relative to the CSV's folder (the data root).
Prints JSON with the same per-card fields train_matcher.py records, prefixed with the CSV
name: <name>_top1, _top5, _unknown_rate, _wrong_accepted_rate, _weak_cards, _confusions, and (#73)
_by_set, _cross_set_rate, _cross_set_accepted_rate, _cross_set_confusions and _same_name_cards.
The model's own threshold decides "unknown".

Repeat --model-dir to compare models on the same images (#73); the output is then
{"csv", "images", "models": [one report per model]}. A CSV with real photos of a card that any
of the models was trained on is refused, so the comparison stays fair.
"""
import argparse
import csv
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from card_matcher import CardPredictor, DatasetError, embed, per_card_report  # noqa: E402

REAL_PHOTOS = ("photos", "photos_clean", "fresh")


def _read_rows(csv_path, names):
    root = csv_path.parent
    rows = []
    with open(csv_path, newline="", encoding="utf-8") as f:
        for line, row in enumerate(csv.DictReader(f), start=2):
            rel, card_id = row.get("path") or "", row.get("card_id") or ""
            if card_id not in names:
                raise DatasetError(f"{csv_path.name} line {line}: card id {card_id!r} is not in the model's index")
            if not (root / rel).is_file():
                raise DatasetError(f"{csv_path.name} line {line}: {rel} does not exist")
            rows.append((root / rel, card_id))
    if not rows:
        raise DatasetError(f"{csv_path.name} has no rows")
    return rows


def _refuse_trained_photos(predictor, rows, csv_path):
    """Real photos of a card the model was trained on say nothing about new photos (#73)."""
    for path, card_id in rows:
        if card_id in predictor.train_photo_cards and path.relative_to(csv_path.parent).parts[0] in REAL_PHOTOS:
            raise DatasetError(f"{csv_path.name}: {card_id} has real photos that {predictor.model_version} was "
                               "trained on; score it on held-out cards only")


def evaluate_model(model_dir, csv_path, batch_size=32, crop=None):
    """crop: None = the model's own setting (#77)."""
    model_dir, csv_path = Path(model_dir), Path(csv_path)
    if not (model_dir / "matcher.json").is_file():
        raise FileNotFoundError(f"no trained matcher in {model_dir.name}")
    if not csv_path.is_file():
        raise FileNotFoundError(f"{csv_path.name} not found")
    predictor = CardPredictor.load(model_dir)
    crop = predictor.crop if crop is None else crop
    rows = _read_rows(csv_path, predictor.index.names)
    _refuse_trained_photos(predictor, rows, csv_path)
    emb = embed(predictor.model, [p for p, _ in rows], predictor.image_size, batch_size, crop)
    report = per_card_report(predictor.index, emb, [c for _, c in rows], predictor.threshold, csv_path.stem)
    return {"model_version": predictor.model_version, "csv": csv_path.name, "images": len(rows),
            "threshold": round(predictor.threshold, 6), "crop": crop, **report}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model-dir", required=True, type=Path, action="append",
                    help="repeat to compare models on the same images")
    ap.add_argument("--csv", required=True, type=Path)
    ap.add_argument("--crop", action=argparse.BooleanOptionalAction, default=None,
                    help="match the whole photo and the card cut out of it; default: the model's own setting")
    a = ap.parse_args(argv)
    try:
        reports = [evaluate_model(m, a.csv, crop=a.crop) for m in a.model_dir]
    except (FileNotFoundError, DatasetError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    result = reports[0] if len(reports) == 1 else {"csv": a.csv.name, "images": reports[0]["images"],
                                                   "models": reports}
    print(json.dumps(result, indent=2))  # ASCII escapes: names like Nidoran♀ break cp1252 consoles
    return 0


if __name__ == "__main__":
    sys.exit(main())
