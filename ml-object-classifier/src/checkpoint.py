"""Save the card matcher's fine-tuning progress after every pass (Story #74).

A run interrupted by a flat battery, sleep or a crash continues after its last finished pass
instead of starting over. A checkpoint is only continued by a run with the same settings and
training images; its fingerprint holds both.
"""
import hashlib
import logging
import os
import pickle
import shutil
import time
import zipfile

import torch

log = logging.getLogger(__name__)


class CheckpointError(Exception):
    """The checkpoint belongs to a run with other settings or training images."""


def data_fingerprint(rows, root):
    """SHA-256 over the path, card id and content of every training image."""
    digest = hashlib.sha256()
    for path, card_id in rows:
        content = hashlib.sha256(path.read_bytes()).hexdigest()
        digest.update(f"{path.relative_to(root).as_posix()}|{card_id}|{content}\n".encode())
    return digest.hexdigest()


class TrainCheckpoint:
    def __init__(self, folder, fingerprint):
        self.folder, self.fingerprint = folder, fingerprint
        self.path = folder / "fine_tune.pt"
        self.seconds_before = 0.0  # time spent by the runs this one continues
        self.resumed_from = None   # last finished pass of those runs
        self._start = time.time()

    def load(self):
        """The saved state, or None if there is nothing (usable) to continue from."""
        if not self.path.exists():
            return None
        try:
            state = torch.load(self.path, map_location="cpu", weights_only=True)
            saved = state["fingerprint"]
        except (EOFError, KeyError, TypeError, RuntimeError, pickle.UnpicklingError, zipfile.BadZipFile) as e:
            log.warning("The checkpoint is damaged (%s); starting from pass 1", type(e).__name__)
            return None
        differs = [f"{k} ({saved.get(k)} -> {self.fingerprint.get(k)})"
                   for k in sorted(saved.keys() | self.fingerprint.keys()) if saved.get(k) != self.fingerprint.get(k)]
        if differs:
            raise CheckpointError("the saved progress is from a run with other settings or data: "
                                  f"{', '.join(differs)}. Put them back to continue it, or pass --fresh to start over")
        self.seconds_before = state.get("seconds", 0.0)
        self.resumed_from = state["epoch"]
        return state

    def save(self, state):
        """Write to a temporary file first: a crash in between leaves the previous checkpoint intact."""
        self.folder.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".pt.tmp")
        with open(tmp, "wb") as f:
            torch.save({**state, "fingerprint": self.fingerprint,
                        "seconds": self.seconds_before + time.time() - self._start}, f)
            f.flush()
            os.fsync(f.fileno())
        try:
            os.chmod(tmp, 0o600)
        except OSError:
            pass
        os.replace(tmp, self.path)

    def discard(self):
        shutil.rmtree(self.folder, ignore_errors=True)
        try:
            self.folder.parent.rmdir()  # only when no other version has a checkpoint
        except OSError:
            pass
