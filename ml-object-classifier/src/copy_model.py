r"""Release an existing model under a new version with cropping switched on or off (Story #77).

  python src/copy_model.py --source card-matcher-v0.4.0 --version card-matcher-v0.4.1 --crop

Copies <MODEL_ARTIFACT_DIR>/<source>; only model_version and crop in matcher.json change. Nothing
is trained and the source stays as it is.
"""
import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parents[1]


def copy_model(source, version, crop):
    models = Path(os.environ.get("MODEL_ARTIFACT_DIR") or PROJECT_DIR / "models")
    results = Path(os.environ.get("RESULTS_DIR") or PROJECT_DIR / "results")
    for name in (source, version):
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name):
            raise ValueError(f"{name!r} is not a model version")
    if not (models / source / "matcher.json").is_file():
        raise ValueError(f"no trained matcher {source}")
    if (models / version).exists() or (results / version).exists():
        raise ValueError(f"{version} already exists")
    shutil.copytree(models / source, models / version)
    meta_file = models / version / "matcher.json"
    meta = json.loads(meta_file.read_text(encoding="utf-8"))
    meta |= {"model_version": version, "crop": crop, "copied_from": source}
    meta_file.write_text(json.dumps(meta, indent=2), encoding="utf-8")
    (results / version).mkdir(parents=True)
    (results / version / "training_results.json").write_text(json.dumps(
        {"model_version": version, "copied_from": source, "crop": crop, "threshold": meta["threshold"]}, indent=2),
        encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", required=True)
    ap.add_argument("--version", required=True)
    ap.add_argument("--crop", action=argparse.BooleanOptionalAction, required=True)
    a = ap.parse_args(argv)
    try:
        copy_model(a.source, a.version, a.crop)
    except ValueError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    print(f"{a.version} is {a.source} with crop {'on' if a.crop else 'off'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
