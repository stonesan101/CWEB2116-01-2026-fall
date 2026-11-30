"""Story #74: optional GPU training and a checkpoint after every fine-tune pass.

No GPU and no network needed: the real-GPU tests are skipped when there is none.
"""
import json
import logging
from pathlib import Path

import numpy as np
import pytest

torch = pytest.importorskip("torch")

from test_card_matcher import CARDS, cfg, data_root, model_dir, results_file, write_csv  # noqa: E402,F401

ROOT = Path(__file__).resolve().parents[1]
needs_gpu = pytest.mark.skipif(not torch.cuda.is_available(), reason="no NVIDIA GPU / CPU-only PyTorch")


def gpu(monkeypatch, available, works=True):
    """Pretend there is (no) GPU, and that tensors can(not) be used on it."""
    import card_matcher

    def probe(device):
        if not works:
            raise RuntimeError("no kernel image is available for execution on the device")

    monkeypatch.setattr(torch.cuda, "is_available", lambda: available)
    monkeypatch.setattr(card_matcher, "_probe_device", probe)


@pytest.fixture
def ft_cfg(cfg):  # noqa: F811
    """Three fine-tune passes on the CPU."""
    return {**cfg, "fine_tune_epochs": 3, "device": "cpu", "export_onnx": False}


def checkpoint_dir(tmp_path, version="card-matcher-test"):
    return tmp_path / "artifacts" / "models" / "checkpoints" / version


def stop_after(monkeypatch, epoch, error=KeyboardInterrupt):
    """Kill the run right after the checkpoint of this pass is on disk."""
    from checkpoint import TrainCheckpoint

    real = TrainCheckpoint.save

    def save(self, state):
        real(self, state)
        if state["epoch"] == epoch:
            raise error()

    monkeypatch.setattr(TrainCheckpoint, "save", save)
    return lambda: monkeypatch.setattr(TrainCheckpoint, "save", real)


def interrupted(cfg, monkeypatch, epoch=2):  # noqa: F811
    """Run until this pass, stop there, and put everything back for the next run."""
    from train_matcher import train

    undo = stop_after(monkeypatch, epoch)
    with pytest.raises(KeyboardInterrupt):
        train(cfg)
    undo()


def weights(tmp_path, version="card-matcher-test"):
    return torch.load(model_dir(tmp_path, version) / "backbone.pt", weights_only=True)


# 1. auto picks the GPU when usable, otherwise the CPU; --device overrides the config

@pytest.mark.parametrize("name, available, expected", [
    ("auto", True, "cuda"), ("auto", False, "cpu"), ("cuda", True, "cuda"), ("cpu", True, "cpu")])
def test_pick_device(monkeypatch, name, available, expected):
    from card_matcher import pick_device

    gpu(monkeypatch, available)
    assert pick_device(name).type == expected


def test_config_default_is_auto():
    from train_matcher import load_config

    assert load_config(ROOT / "config" / "training.yaml")["device"] == "auto"


def test_config_without_a_device_means_auto(cfg, monkeypatch):  # noqa: F811
    from train_matcher import train

    gpu(monkeypatch, False)
    assert train(cfg)["device"] == "cpu"


def test_device_flag_overrides_the_config(monkeypatch):
    import train_matcher

    seen = {}
    monkeypatch.setattr(train_matcher, "train", lambda cfg, **kw: seen.update(cfg) or {})
    assert train_matcher.main(["--device", "cpu"]) == 0
    assert seen["device"] == "cpu"
    assert train_matcher.main([]) == 0
    assert seen["device"] == "auto"


# 2. An unusable GPU falls back on auto, and stops the run when it was asked for

def test_auto_falls_back_when_the_gpu_does_not_work(monkeypatch, caplog):
    from card_matcher import pick_device

    gpu(monkeypatch, True, works=False)
    with caplog.at_level(logging.WARNING):
        assert pick_device("auto").type == "cpu"
    assert "CPU" in caplog.text


@pytest.mark.parametrize("name, available, works, message", [
    ("cuda", False, True, "setup.ps1 -Gpu"), ("cuda", True, False, "cannot be used"), ("gpu0", True, True, "gpu0")])
def test_bad_device_is_refused(monkeypatch, name, available, works, message):
    from card_matcher import DeviceError, pick_device

    gpu(monkeypatch, available, works)
    with pytest.raises(DeviceError, match=message):
        pick_device(name)


def test_bad_device_stops_before_any_work(cfg, tmp_path, monkeypatch):  # noqa: F811
    import train_matcher

    gpu(monkeypatch, False)
    monkeypatch.setattr(train_matcher, "load_dataset", lambda *a, **k: pytest.fail("the dataset was read"))
    monkeypatch.setattr(train_matcher, "load_config", lambda p: {**cfg, "device": "cuda"})
    assert train_matcher.main([]) == 1
    assert not model_dir(tmp_path).exists()


# 3. Images go to the model's device; what is saved loads on a CPU-only machine

def test_embed_moves_images_to_the_models_device(data_root):  # noqa: F811
    from card_matcher import embed

    class Spy(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.weight = torch.nn.Parameter(torch.zeros(1, device="meta"))

        def forward(self, x):
            self.seen = x.device.type
            return torch.ones(len(x), 4)

    spy = Spy()
    assert embed(spy, [data_root / "reference" / "tst-001.png"], 32).shape == (1, 4)
    assert spy.seen == "meta"


@needs_gpu
def test_gpu_trained_model_works_on_the_cpu(ft_cfg, tmp_path, data_root):  # noqa: F811
    from card_matcher import CardPredictor, embed
    from train_matcher import train

    results = train({**ft_cfg, "device": "cuda", "export_onnx": True})

    assert results["device"] == "cuda"
    assert all(v.device.type == "cpu" for v in weights(tmp_path).values())
    predictor = CardPredictor.load(model_dir(tmp_path))
    paths = [data_root / "reference" / f"{c}.png" for c in CARDS]
    rows = [predictor.index.card_ids.index(c) for c in CARDS]
    np.testing.assert_allclose(embed(predictor.model, paths, 64), predictor.index.embeddings[rows], atol=1e-3)
    assert (model_dir(tmp_path) / "backbone.onnx").exists()


@needs_gpu
def test_gpu_run_can_resume_and_can_move_to_the_cpu(ft_cfg, monkeypatch):
    from train_matcher import train

    interrupted({**ft_cfg, "device": "cuda"}, monkeypatch, epoch=1)
    interrupted({**ft_cfg, "device": "cuda"}, monkeypatch, epoch=2)
    assert train(ft_cfg)["resumed_from_epoch"] == 2


# 4. Out of GPU memory: says what to do, keeps the saved passes

def test_out_of_gpu_memory_is_explained_and_keeps_the_checkpoint(ft_cfg, tmp_path, monkeypatch, caplog):
    import train_matcher

    stop_after(monkeypatch, 1, torch.cuda.OutOfMemoryError)
    monkeypatch.setattr(train_matcher, "load_config", lambda p: ft_cfg)
    assert train_matcher.main([]) == 1
    assert "batch_size" in caplog.text and "--device cpu" in caplog.text
    assert (checkpoint_dir(tmp_path) / "fine_tune.pt").exists()
    assert not model_dir(tmp_path).exists()


# 5. Results record the device and the GPU's name

def test_results_record_the_cpu(ft_cfg, tmp_path):
    from train_matcher import train

    train(ft_cfg)
    saved = json.loads(results_file(tmp_path).read_text(encoding="utf-8"))
    assert saved["device"] == "cpu" and saved["gpu_name"] is None


@needs_gpu
def test_results_record_the_gpu(ft_cfg):
    from train_matcher import train

    assert train({**ft_cfg, "device": "cuda"})["gpu_name"] == torch.cuda.get_device_name(0)


# 6. A checkpoint after every pass, written so a crash can't damage the previous one

def test_checkpoint_after_every_pass(ft_cfg, tmp_path, monkeypatch):
    from checkpoint import TrainCheckpoint
    from train_matcher import train

    epochs, real = [], TrainCheckpoint.save
    monkeypatch.setattr(TrainCheckpoint, "save", lambda self, s: (epochs.append(s["epoch"]), real(self, s)))
    train(ft_cfg)
    assert epochs == [1, 2, 3]


def test_checkpoint_contents_and_place(ft_cfg, tmp_path, monkeypatch):
    interrupted(ft_cfg, monkeypatch, epoch=2)

    state = torch.load(checkpoint_dir(tmp_path) / "fine_tune.pt", weights_only=True)
    assert {"model", "head", "optimizer", "rng", "shuffle_rng", "history", "seconds", "epoch"} <= set(state)
    assert state["epoch"] == 2 and len(state["history"]) == 2


def test_crash_while_writing_keeps_the_previous_checkpoint(tmp_path, monkeypatch):
    from checkpoint import TrainCheckpoint

    ckpt = TrainCheckpoint(tmp_path / "c", {"seed": 1})
    ckpt.save({"epoch": 1})

    def half_written(obj, f):
        f.write(b"half")
        raise OSError("power lost")

    monkeypatch.setattr(torch, "save", half_written)
    with pytest.raises(OSError):
        ckpt.save({"epoch": 2})
    assert TrainCheckpoint(tmp_path / "c", {"seed": 1}).load()["epoch"] == 1


def test_no_fine_tuning_writes_no_checkpoint(cfg, tmp_path):  # noqa: F811
    from train_matcher import train

    results = train({**cfg, "device": "cpu"})
    assert results["resumed_from_epoch"] is None
    assert not checkpoint_dir(tmp_path).parent.exists()


# 7. Resuming gives the same result as never stopping

@pytest.mark.parametrize("epoch", [1, 2, 3])
def test_resumed_run_equals_an_uninterrupted_run(ft_cfg, tmp_path, monkeypatch, epoch):
    from train_matcher import train

    whole = train({**ft_cfg, "model_version": "whole"})
    interrupted(ft_cfg, monkeypatch, epoch)
    torch.manual_seed(999)  # whatever happened in between must not matter
    resumed = train(ft_cfg)

    assert whole["resumed_from_epoch"] is None and resumed["resumed_from_epoch"] == epoch
    assert resumed["fine_tune_history"] == whole["fine_tune_history"]
    a, b = weights(tmp_path, "whole"), weights(tmp_path)
    assert a.keys() == b.keys() and all(torch.equal(a[k], b[k]) for k in a)


def test_training_seconds_include_the_saved_passes(ft_cfg, tmp_path, monkeypatch):
    from train_matcher import train

    interrupted(ft_cfg, monkeypatch)
    path = checkpoint_dir(tmp_path) / "fine_tune.pt"
    state = torch.load(path, weights_only=True)
    torch.save({**state, "seconds": 1000.0}, path)
    results = train(ft_cfg)
    assert 1000 < results["training_seconds"] < 1300


# 8. Never continues from other settings or data; --fresh starts over

@pytest.mark.parametrize("key, value", [("learning_rate", 5e-4), ("seed", 7), ("batch_size", 4),
                                        ("image_size", 48), ("fine_tune_epochs", 4)])
def test_other_settings_are_refused(ft_cfg, tmp_path, monkeypatch, key, value):
    from checkpoint import CheckpointError
    from train_matcher import train

    interrupted(ft_cfg, monkeypatch)
    with pytest.raises(CheckpointError, match=f"(?s){key}.*--fresh"):
        train({**ft_cfg, key: value})
    assert (checkpoint_dir(tmp_path) / "fine_tune.pt").exists()


@pytest.mark.parametrize("change", ["pixels", "rows"])
def test_other_training_data_is_refused(ft_cfg, data_root, monkeypatch, change):  # noqa: F811
    from checkpoint import CheckpointError
    from train_matcher import train

    interrupted(ft_cfg, monkeypatch)
    if change == "pixels":
        aug = data_root / "augmented" / "tst-001" / "tst-001_aug00.jpg"
        aug.write_bytes((data_root / "augmented" / "tst-002" / "tst-002_aug00.jpg").read_bytes())
    else:
        lines = (data_root / "train.csv").read_text(encoding="utf-8").splitlines()
        write_csv(data_root / "train.csv", ["path", "card_id"], [x.split(",") for x in lines[1:-1]])
    with pytest.raises(CheckpointError, match="training_images"):
        train(ft_cfg)


def test_fresh_starts_over(ft_cfg, monkeypatch):
    from train_matcher import train

    interrupted(ft_cfg, monkeypatch)
    results = train({**ft_cfg, "seed": 7}, fresh=True)
    assert results["resumed_from_epoch"] is None and len(results["fine_tune_history"]) == 3


def test_main_reports_a_mismatch_and_takes_fresh(ft_cfg, monkeypatch, caplog):
    import train_matcher

    interrupted(ft_cfg, monkeypatch)
    monkeypatch.setattr(train_matcher, "load_config", lambda p: {**ft_cfg, "seed": 7})
    assert train_matcher.main([]) == 1
    assert "seed" in caplog.text
    assert train_matcher.main(["--fresh"]) == 0


# 9. A damaged checkpoint is reported and training starts from pass 1

@pytest.mark.parametrize("content", [b"", b"not a checkpoint"])
def test_damaged_checkpoint_starts_over(ft_cfg, tmp_path, caplog, content):
    from train_matcher import train

    checkpoint_dir(tmp_path).mkdir(parents=True)
    (checkpoint_dir(tmp_path) / "fine_tune.pt").write_bytes(content)
    results = train(ft_cfg)
    assert "damaged" in caplog.text
    assert results["resumed_from_epoch"] is None and len(results["fine_tune_history"]) == 3


# 10. Cleaned up when done; a failed save keeps it; finished versions stay protected

def test_checkpoint_is_removed_when_done(ft_cfg, tmp_path):
    from train_matcher import train

    train(ft_cfg)
    assert not checkpoint_dir(tmp_path).exists()


def test_failed_save_keeps_the_checkpoint(ft_cfg, tmp_path, monkeypatch):
    import train_matcher

    real = train_matcher._secure_files
    monkeypatch.setattr(train_matcher, "_secure_files", lambda f: (_ for _ in ()).throw(OSError("disk full")))
    with pytest.raises(OSError):
        train_matcher.train(ft_cfg)
    monkeypatch.setattr(train_matcher, "_secure_files", real)
    assert train_matcher.train(ft_cfg, overwrite=True)["resumed_from_epoch"] == 3


def test_finished_version_is_still_refused(ft_cfg):
    from train_matcher import VersionExists, train

    train(ft_cfg)
    with pytest.raises(VersionExists):
        train(ft_cfg)


# 11. Setup, README and Git

def test_setup_and_readme_cover_the_gpu_build_and_resuming():
    setup = (ROOT / "setup.ps1").read_text(encoding="utf-8")
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "[switch]$Gpu" in setup and "download.pytorch.org/whl/cu" in setup
    assert "setup.ps1 -Gpu" in readme and "--fresh" in readme and "--device cpu" in readme


def test_requirements_stay_cpu_friendly():
    text = (ROOT / "requirements.txt").read_text(encoding="utf-8")
    assert "+cu" not in text and "index-url" not in text


def test_checkpoints_stay_out_of_git():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8").split()
    assert "*.pt" in ignored and "*.pt.tmp" in ignored


# 12. The tests need no GPU: only the marked ones are skipped without one

def test_only_gpu_tests_depend_on_a_gpu():
    marked = [f for f in globals().values()
              if any(m.name == "skipif" for m in getattr(f, "pytestmark", []) if hasattr(m, "name"))]
    assert {f.__name__ for f in marked} == {"test_gpu_trained_model_works_on_the_cpu",
                                           "test_gpu_run_can_resume_and_can_move_to_the_cpu",
                                           "test_results_record_the_gpu"}
