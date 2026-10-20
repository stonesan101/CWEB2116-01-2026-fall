"""Copy phone photos into C:\\ml-data\\raw\\<class>\\ with the team naming rule.

Names: <initials>_<session>_<nnn>.jpg  (e.g. ab_s1_001.jpg)
Never overwrites, never deletes the originals.

Usage (PowerShell):
  python tools\\rename_photos.py --source C:\\ml-data\\incoming\\pikachu-base-58\\s1 ^
      --class-name pikachu-base-58 --initials ab --session s1
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

CLASS_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
INITIALS_RE = re.compile(r"^[a-z]{1,4}$")
SESSION_RE = re.compile(r"^s\d+$")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", required=True, type=Path)
    ap.add_argument("--class-name", required=True)
    ap.add_argument("--initials", required=True)
    ap.add_argument("--session", required=True, help="s1, s2, ...")
    ap.add_argument("--raw-root", type=Path, default=Path(r"C:\ml-data\raw"))
    a = ap.parse_args()

    if not CLASS_RE.match(a.class_name):
        sys.exit("class name must be lowercase letters, numbers and hyphens only")
    if not INITIALS_RE.match(a.initials):
        sys.exit("initials must be 1-4 lowercase letters")
    if not SESSION_RE.match(a.session):
        sys.exit("session must look like s1, s2, ...")
    if not a.source.is_dir():
        sys.exit(f"source folder not found: {a.source}")

    files = sorted(p for p in a.source.iterdir() if p.is_file() and p.suffix.lower() in {".jpg", ".jpeg"})
    if not files:
        sys.exit("no .jpg/.jpeg files found (HEIC? set the iPhone to Most Compatible)")

    dest = a.raw_root / a.class_name
    dest.mkdir(parents=True, exist_ok=True)
    prefix = f"{a.initials}_{a.session}_"
    # continue numbering after any existing files with this prefix
    existing = [int(m.group(1)) for p in dest.glob(prefix + "*.jpg")
                if (m := re.match(re.escape(prefix) + r"(\d+)\.jpg$", p.name))]
    n = max(existing, default=0)
    copied = 0
    for p in files:
        n += 1
        target = dest / f"{prefix}{n:03d}.jpg"
        if target.exists():
            sys.exit(f"refusing to overwrite {target}")
        shutil.copy2(p, target)
        copied += 1
    print(f"Copied {copied} files to {dest}")


if __name__ == "__main__":
    main()
