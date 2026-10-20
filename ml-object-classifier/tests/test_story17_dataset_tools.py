"""Story #17 tests: cleaning, splitting and checking the object training dataset.

Run (from the ml-object-classifier folder):  python -m pytest tests/test_story17_dataset_tools.py -v
Works without pytest too:                    python -m unittest tests.test_story17_dataset_tools -v
All test data is generated (random noise images) - no real photos or personal data.
"""
import csv
import hashlib
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
CLEAN = ROOT / "tools" / "clean_images.py"
CHECK = ROOT / "tools" / "check_splits.py"
SPLIT = ROOT / "split_dataset.py"


def run(*args):
    return subprocess.run([sys.executable, *map(str, args)], capture_output=True, text=True, cwd=ROOT)


def make_img(path, size=(300, 400), seed=0, exif=None):
    rng = np.random.default_rng(seed)
    im = Image.fromarray(rng.integers(0, 255, (size[0], size[1], 3), dtype=np.uint8))
    path.parent.mkdir(parents=True, exist_ok=True)
    if exif is not None:
        im.save(path, exif=exif)
    else:
        im.save(path)


def make_raw(base, classes=("card-a", "card-b"), people=("aa", "bb"), sessions=("s1", "s2"), per=6):
    """raw/<class>/<initials>_<session>_<nnn>.jpg with `per` photos per group."""
    seed = 0
    for c in classes:
        for p in people:
            for s in sessions:
                for i in range(1, per + 1):
                    seed += 1
                    make_img(base / c / f"{p}_{s}_{i:03d}.jpg", seed=seed)


def read_csv(path):
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def tree_listing(path):
    return sorted(str(p.relative_to(path)) for p in path.rglob("*") if p.is_file())


class Story17Tests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def clean(self, raw, dest=None):
        dest = dest or self.tmp / "clean"
        return run(CLEAN, "--source", raw, "--dest", dest, "--report", self.tmp / "report.csv"), dest

    def split(self, clean, dest=None, extra=()):
        dest = dest or self.tmp / "ds"
        return run(SPLIT, "--source", clean, "--dest", dest, "--seed", 42, *extra), dest

    # ---- T1 images labeled + cleaned, source untouched
    def test_T1_clean_keeps_good_images_and_leaves_source_unchanged(self):
        raw = self.tmp / "raw"
        make_raw(raw)
        before = tree_listing(raw)
        r, dest = self.clean(raw)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(before, tree_listing(raw), "source folder must not change")
        for c in ("card-a", "card-b"):
            self.assertEqual(len(list((dest / c).glob("*.jpg"))), 24)  # one folder per class = the label
        rows = read_csv(self.tmp / "report.csv")
        self.assertEqual(len(rows), 48)  # every input file listed in the report

    # ---- T2 bad images removed (corrupt, duplicate, too small, wrong type)
    def test_T2_bad_images_are_rejected_with_reasons(self):
        raw = self.tmp / "raw"
        make_raw(raw, classes=("card-a",), per=3)
        (raw / "card-a" / "broken.jpg").write_bytes(b"not an image")
        make_img(raw / "card-a" / "tiny.jpg", size=(50, 50), seed=999)
        (raw / "card-a" / "copy.jpg").write_bytes((raw / "card-a" / "aa_s1_001.jpg").read_bytes())
        (raw / "card-a" / "notes.txt").write_text("hello")
        r, dest = self.clean(raw)
        self.assertEqual(r.returncode, 0, r.stderr)
        rep = {row["file"].split("/")[-1]: row for row in read_csv(self.tmp / "report.csv")}
        self.assertEqual(rep["broken.jpg"]["status"], "rejected")
        self.assertIn("corrupt", rep["broken.jpg"]["reason"])
        self.assertIn("too small", rep["tiny.jpg"]["reason"])
        self.assertIn("duplicate", rep["copy.jpg"]["reason"])
        self.assertEqual(rep["notes.txt"]["status"], "rejected")
        for bad in ("broken.jpg", "tiny.jpg", "copy.jpg", "notes.txt"):
            self.assertFalse((dest / "card-a" / bad).exists())

    # ---- T3 train / val / test splits created
    def test_T3_split_creates_train_val_and_test(self):
        raw = self.tmp / "raw"
        make_raw(raw)
        _, clean = self.clean(raw)
        r, ds = self.split(clean)
        self.assertEqual(r.returncode, 0, r.stderr)
        for split in ("train", "val", "test"):
            for c in ("card-a", "card-b"):
                self.assertTrue(list((ds / split / c).glob("*.jpg")), f"{split}/{c} is empty")
        rows = read_csv(ds / "manifest.csv")
        self.assertEqual(set(rows[0]), {"file", "class", "split", "sha256"})
        self.assertEqual(len(rows), 48)

    # ---- T4 same photographer+session never lands in two splits
    def test_T4_session_groups_stay_in_one_split(self):
        raw = self.tmp / "raw"
        make_raw(raw)
        _, clean = self.clean(raw)
        _, ds = self.split(clean)
        seen = {}
        for row in read_csv(ds / "manifest.csv"):
            group = (row["class"], "_".join(Path(row["file"]).name.split("_")[:2]))
            seen.setdefault(group, set()).add(row["split"])
        self.assertTrue(all(len(v) == 1 for v in seen.values()), seen)

    # ---- T5 check_splits passes on a good dataset (min size lowered for tiny test data)
    def test_T5_check_splits_accepts_a_valid_dataset(self):
        raw = self.tmp / "raw"
        make_raw(raw, per=20)
        _, clean = self.clean(raw)
        _, ds = self.split(clean)
        r = run(CHECK, "--root", ds)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("OK: no problems found", r.stdout)

    # ---- N1 negative: split refuses to overwrite an existing output folder
    def test_N1_split_refuses_existing_destination(self):
        raw = self.tmp / "raw"
        make_raw(raw)
        _, clean = self.clean(raw)
        _, ds = self.split(clean)
        r, _ = self.split(clean, dest=ds)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("already exists", r.stdout + r.stderr)

    # ---- N2 negative: too few sessions -> clear error, nothing written
    def test_N2_split_rejects_class_with_too_few_session_groups(self):
        raw = self.tmp / "raw"
        make_raw(raw, people=("aa",), sessions=("s1", "s2"))  # only 2 groups per class
        _, clean = self.clean(raw)
        r, ds = self.split(clean)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("need >= 3", r.stdout + r.stderr)
        self.assertFalse(ds.exists())

    # ---- S1 security: GPS / EXIF location data is removed from cleaned photos
    def test_S1_cleaned_photos_have_no_gps_or_exif(self):
        raw = self.tmp / "raw"
        make_raw(raw, classes=("card-a",), per=2)
        exif = Image.Exif()
        exif[0x0112] = 6  # rotate
        exif[0x010F] = "FakePhone"
        gps = exif.get_ifd(0x8825)
        gps[1], gps[2], gps[3], gps[4] = "N", (44.0, 58.0, 40.0), "W", (93.0, 16.0, 12.0)
        make_img(raw / "card-a" / "gps_photo.jpg", size=(300, 400), seed=4242, exif=exif)
        with Image.open(raw / "card-a" / "gps_photo.jpg") as src:
            self.assertTrue(src.getexif().get_ifd(0x8825), "test setup: GPS present")
        r, dest = self.clean(raw)
        self.assertEqual(r.returncode, 0, r.stderr)
        for p in (dest / "card-a").glob("*.jpg"):
            with Image.open(p) as im:
                self.assertEqual(dict(im.getexif()), {}, p.name)
                self.assertNotIn("exif", im.info)

    # ---- S2 security: the same image must not appear in two splits (data leakage)
    def test_S2_check_splits_detects_image_in_two_splits(self):
        raw = self.tmp / "raw"
        make_raw(raw, per=20)
        _, clean = self.clean(raw)
        _, ds = self.split(clean)
        src = next((ds / "train" / "card-a").glob("*.jpg"))
        (ds / "test" / "card-a" / "leak.jpg").write_bytes(src.read_bytes())
        r = run(CHECK, "--root", ds)
        self.assertEqual(r.returncode, 1)
        self.assertIn("several splits", r.stdout)

    # ---- S3 security: no credentials in the Story #17 code, no photos/zips tracked
    def test_S3_no_credentials_in_story17_code(self):
        patterns = [r"(?i)password\s*=\s*['\"]", r"(?i)api[_-]?key\s*=\s*['\"]", r"(?i)secret\s*=\s*['\"]",
                    r"BEGIN (RSA|OPENSSH|PRIVATE) KEY", r"ghp_[A-Za-z0-9]{20,}", r"AKIA[0-9A-Z]{16}"]
        files = [SPLIT, *sorted((ROOT / "tools").glob("*.py")), ROOT / "docs" / "DATASET.md"]
        for f in files:
            text = f.read_text(encoding="utf-8")
            for pat in patterns:
                self.assertIsNone(re.search(pat, text), f"{f.name} matches {pat}")
        stray = [p for p in ROOT.rglob("*") if p.suffix.lower() in {".jpg", ".jpeg", ".png", ".heic", ".zip"}
                 and ".venv" not in p.parts and "tests" not in p.parts]
        self.assertEqual(stray, [], "no image or zip files inside the repo folder")


if __name__ == "__main__":
    unittest.main()
