"""Card matcher: identify a card by matching its embedding to reference cards (Story #47).

A CNN backbone (ResNet, classifier head removed) turns each image into an
L2-normalised embedding. Every training image from the #17 dataset is kept in
an index with its card id; a photo is matched to the card whose images are
most similar (cosine similarity). New sets only need re-indexing, not retraining.

  predictor = CardPredictor.load("models/card-matcher-v0.2.0")
  predictor.predict("photo.jpg")   # {"card_id": ..., "top": [{card_id, name, score}, ...]}
"""
import csv
import hashlib
import json
import logging
import re
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
from PIL import Image, ImageOps
from torchvision import models, transforms

from card_crop import card_views

log = logging.getLogger(__name__)
MEAN, STD = [0.485, 0.456, 0.406], [0.229, 0.224, 0.225]
AUG_RE = re.compile(r"_aug(\d+)\.\w+$")
# Real phone photos and the #49 stress set are only ever evaluated on, never trained on. The one
# exception (#73) is train_photos.csv: photos under photos_clean/train/ of explicitly listed cards.
NEVER_TRAIN = ("photos", "photos_clean", "stress", "fresh")
FRESH = "fresh"  # #77: photos that only judge finished models; not for training, tuning or testing


class DatasetError(Exception):
    """The #17 dataset is missing or inconsistent; nothing was trained."""


@dataclass
class CardDataset:
    splits: dict          # split name -> [(absolute image path, card id)]
    names: dict           # card id -> card name, from manifest.csv
    eval_source: str      # "real_photos" or "synthetic" (held-out augmented images)
    manifest_sha256: str
    stress: list = field(default_factory=list)  # [(path, card id)] from stress.csv (#49), never trained on
    augment: dict = field(default_factory=dict)  # augment.json: profile, variants_per_card, seed
    train_photos: int = 0  # real photos in train, from train_photos.csv (#73)


def _read_split(root, split, names, required):
    path = root / f"{split}.csv"
    if not path.exists():
        if required:
            raise DatasetError(f"{split}.csv not found in the data root; run the #17 scripts first")
        return []
    rows = []
    with open(path, newline="", encoding="utf-8") as f:
        for line, row in enumerate(csv.DictReader(f), start=2):
            rel, card_id = row.get("path") or "", row.get("card_id") or ""
            if card_id not in names:
                raise DatasetError(f"{split}.csv line {line}: card id {card_id!r} is not in manifest.csv")
            if not (root / rel).is_file():
                raise DatasetError(f"{split}.csv line {line}: {rel} does not exist")
            rows.append((root / rel, card_id))
    if required and not rows:
        raise DatasetError(f"{split}.csv has no rows")
    return rows


def _hold_out(train, newest_first_index):
    """Move the Nth-newest augmented image of each card out of train."""
    by_card = {}
    for path, card_id in train:
        m = AUG_RE.search(path.name)
        if m and "augmented" in path.parts:
            by_card.setdefault(card_id, []).append((int(m.group(1)), path))
    held = []
    for card_id, items in sorted(by_card.items()):
        items.sort(reverse=True)
        if len(items) > newest_first_index:
            held.append((items[newest_first_index][1], card_id))
    held_paths = {p for p, _ in held}
    return [r for r in train if r[0] not in held_paths], held


def _check_no_eval_images_in_train(root, train, others):
    """Stop if a training image is a real photo, a stress image, or listed in another split (#49)."""
    elsewhere = {}
    for split, rows in others.items():
        for path, _ in rows:
            elsewhere.setdefault(path.resolve(), split)
    for line, (path, _) in enumerate(train, start=2):
        rel = path.relative_to(root).as_posix()
        top = rel.split("/", 1)[0]
        if top in NEVER_TRAIN:
            raise DatasetError(f"train.csv line {line}: {rel} is under {top}/; real photos and stress "
                               "images are only for evaluation, never training")
        if path.resolve() in elsewhere:
            raise DatasetError(f"train.csv line {line}: {rel} is also in {elsewhere[path.resolve()]}.csv")


def _check_train_photos(root, rows, allowed_cards, held_out):
    """Real photos may be trained on only for the listed cards, and those cards are never held out (#73)."""
    held = {card_id: split for split, split_rows in held_out.items() for path, card_id in split_rows}
    for line, (path, card_id) in enumerate(rows, start=2):
        rel = path.relative_to(root).as_posix()
        if card_id not in allowed_cards:
            raise DatasetError(f"train_photos.csv line {line}: {card_id} is not in train_photo_cards; its photos "
                               "are only for evaluation, never training")
        if path.resolve().parent != (root / "photos_clean" / "train" / card_id).resolve():
            raise DatasetError(f"train_photos.csv line {line}: {rel} is not under photos_clean/train/{card_id}/")
        if card_id in held:
            raise DatasetError(f"train_photos.csv line {line}: {card_id} is also in {held[card_id]}.csv")
    for card_id in allowed_cards:
        if card_id not in {c for _, c in rows}:
            raise DatasetError(f"train_photo_cards: {card_id} has no photos in train_photos.csv; list it under "
                               "photos.train_cards in dataset.yaml and run check_photos.py")


def load_dataset(data_root, train_photo_cards=()):
    """Read and check manifest.csv and train/val/test.csv from the #17 data root.

    train_photo_cards: the only cards whose real photos (train_photos.csv) may be trained on (#73).
    """
    root = Path(data_root)
    manifest = root / "manifest.csv"
    if not manifest.exists():
        raise DatasetError("manifest.csv not found in the data root; run build_reference_set.py first")
    with open(manifest, newline="", encoding="utf-8") as f:
        names = {row["card_id"]: row["name"] for row in csv.DictReader(f)}

    train = _read_split(root, "train", names, required=True)
    val = _read_split(root, "val", names, required=False)
    test = _read_split(root, "test", names, required=False)
    stress = _read_split(root, "stress", names, required=False)
    for split, rows in (("val", val), ("test", test), ("stress", stress)):
        for path, _ in rows:
            if path.relative_to(root).parts[0] == FRESH:
                raise DatasetError(f"{split}.csv: {path.relative_to(root).as_posix()} is under {FRESH}/; fresh photos "
                                   "only judge finished models")
    _check_no_eval_images_in_train(root, train, {"val": val, "test": test, "stress": stress})
    train_photos = _read_split(root, "train_photos", names, required=False)
    _check_train_photos(root, train_photos, list(train_photo_cards), {"val": val, "test": test})
    train = train + train_photos

    # No real photos yet: hold out augmented variants so there is still something to measure.
    eval_source = "real_photos"
    if not val:
        train, val = _hold_out(train, 0)
        eval_source = "synthetic"
    if not test:
        train, test = _hold_out(train, 0)
        eval_source = "synthetic"
    if not val or not test:
        raise DatasetError("no validation or test images, and no augmented images to hold out")

    aug_file = root / "augment.json"
    augment = json.loads(aug_file.read_text(encoding="utf-8")) if aug_file.exists() else {}
    return CardDataset({"train": train, "val": val, "test": test}, names, eval_source,
                       hashlib.sha256(manifest.read_bytes()).hexdigest(), stress, augment, len(train_photos))


ARCHITECTURES = ("resnet18", "resnet34", "resnet50")


def check_network(architecture="resnet18", embed_dim=None):
    """Stop on a network this project doesn't support (#79), before any work."""
    if architecture not in ARCHITECTURES:
        raise DatasetError(f"architecture {architecture!r}: use one of {', '.join(ARCHITECTURES)}")
    if embed_dim is not None and (isinstance(embed_dim, bool) or not isinstance(embed_dim, int) or embed_dim <= 0):
        raise DatasetError(f"embed_dim {embed_dim!r}: use a positive whole number, or leave it out")


def build_backbone(architecture="resnet18", pretrained=True, embed_dim=None):
    """The ResNet with its classification head replaced: image -> embedding (the card's fingerprint).

    Without embed_dim the head is removed and the fingerprint is the backbone's output (512 for ResNet-18 and -34,
    2048 for ResNet-50). With it, a linear layer projects that to embed_dim numbers (#79).
    """
    check_network(architecture, embed_dim)
    ctor = getattr(models, architecture)
    try:
        model = ctor(weights="DEFAULT" if pretrained else None)
    except Exception as e:  # e.g. offline
        log.warning("Could not load pretrained weights (%s); using random init", type(e).__name__)
        model = ctor(weights=None)
    model.fc = nn.Linear(model.fc.in_features, embed_dim) if embed_dim else nn.Identity()
    return model.eval()


class DeviceError(Exception):
    """The requested training device can't be used; nothing was trained."""


def _probe_device(device):
    torch.zeros(1, device=device).add_(1)


def pick_device(name="auto"):
    """auto = the GPU if PyTorch can really use it, otherwise the CPU; cpu or cuda insists on one (#74)."""
    if name not in ("auto", "cpu", "cuda"):
        raise DeviceError(f"unknown device {name!r}; use auto, cpu or cuda")
    cuda = torch.device("cuda")
    if name == "cpu" or (name == "auto" and not torch.cuda.is_available()):
        return torch.device("cpu")
    if not torch.cuda.is_available():
        raise DeviceError("device cuda: no NVIDIA GPU, or PyTorch is the CPU-only build (see setup.ps1 -Gpu)")
    try:
        _probe_device(cuda)
    except RuntimeError as e:
        if name == "cuda":
            raise DeviceError("device cuda: the GPU cannot be used by this PyTorch; update the driver or PyTorch") from e
        log.warning("The GPU cannot be used (%s); training on the CPU", type(e).__name__)
        return torch.device("cpu")
    return cuda


def _device_of(model):
    return next((p.device for p in model.parameters()), torch.device("cpu"))


def image_transform(image_size):
    return transforms.Compose([
        transforms.Resize((image_size, image_size)),
        transforms.ToTensor(),
        transforms.Normalize(MEAN, STD),
    ])


def _open_rgb(path):
    if isinstance(path, CardCrop):
        return open_views(path.path, True)[1]
    with Image.open(path) as im:
        return im.convert("RGBA").convert("RGB") if im.mode in ("P", "LA", "RGBA") else im.convert("RGB")


@dataclass
class PhotoViews:
    """Embeddings of several views per photo (#77): vectors[i] is a view of photo owner[i]."""
    vectors: np.ndarray
    owner: list


class CardCrop:
    """A training photo's card cut out (#77); goes where an image path can go in training."""

    def __init__(self, path):
        self.path = path


def open_views(path, crop):
    """The photo turned the right way up (EXIF), plus its card views when `crop` is on (#77)."""
    with Image.open(path) as im:
        im = ImageOps.exif_transpose(im)
        im = im.convert("RGBA").convert("RGB") if im.mode in ("P", "LA", "RGBA") else im.convert("RGB")
    return card_views(im) if crop else [im]


def _is_photo(path):
    return "photos_clean" in (path.path if isinstance(path, CardCrop) else path).parts


def with_photo_crops(rows):
    """Training rows plus a cropped copy of every real photo. Sideways cards are left out: nothing
    says which of the two turns is upright, and the other one would teach upside-down cards."""
    return rows + [(CardCrop(p), c) for p, c in rows
                   if _is_photo(p) and len(open_views(p, True)) == 2]


@torch.no_grad()
def embed(model, paths, image_size, batch_size=32, crop=False):
    """L2-normalised embeddings (float32, one row per path), computed on the model's device.

    With crop (#77), the photos' views as PhotoViews; CardIndex.search keeps each photo's best view.
    """
    model.eval()
    device = _device_of(model)
    tf = image_transform(image_size)
    out, owner = [], []
    for i in range(0, len(paths), batch_size):
        if crop:
            views = [(n, v) for n, p in enumerate(paths[i:i + batch_size], start=i) for v in open_views(p, True)]
            owner += [n for n, _ in views]
            batch = torch.stack([tf(v) for _, v in views])
        else:
            batch = torch.stack([tf(_open_rgb(p)) for p in paths[i:i + batch_size]])
        out.append(nn.functional.normalize(model(batch.to(device)), dim=1).cpu().numpy())
    vectors = np.concatenate(out).astype(np.float32)
    return PhotoViews(vectors, owner) if crop else vectors


def fine_tune(model, rows, epochs, image_size, batch_size=32, lr=1e-4, seed=42, checkpoint=None,
              crop_scale_min=0.6, photo_weight=1):
    """Train the backbone to tell the cards apart (temporary linear head over card ids).

    Uses random crops, rotation and color jitter on top of the #17 augmented images.
    The head is thrown away afterwards; only the backbone's embeddings are used.
    crop_scale_min: smallest part of an image a random crop may keep; photo_weight: how many times each
    real photo is shown per epoch (#77).
    Trains on the model's device. With a checkpoint (#74), progress is saved after every epoch and a
    run that was interrupted continues after its last finished one; shuffling and augmentation draw
    from CPU generators whose state is saved too, so the result doesn't depend on the interruption.
    Returns per-epoch {"epoch", "loss", "accuracy"}.
    """
    if epochs <= 0:
        return []
    state = checkpoint.load() if checkpoint else None  # may refuse, so before the slow work
    device = _device_of(model)
    rows = rows + [r for r in rows if _is_photo(r[0])] * (int(photo_weight) - 1)
    cards = sorted({c for _, c in rows})
    targets = torch.tensor([cards.index(c) for _, c in rows])
    with torch.no_grad():
        dim = model.eval()(torch.zeros(1, 3, image_size, image_size, device=device)).shape[1]
    torch.manual_seed(seed)
    head = nn.Linear(dim, len(cards)).to(device)
    tf = transforms.Compose([
        transforms.RandomResizedCrop(image_size, scale=(crop_scale_min, 1.0), ratio=(0.6, 1.4)),
        transforms.RandomRotation(10),
        transforms.ColorJitter(0.3, 0.3, 0.3),
        transforms.ToTensor(),
        transforms.Normalize(MEAN, STD),
    ])
    # Pre-shrink once so each epoch doesn't re-read full-size images from disk.
    side = int(image_size * 1.15)
    images = [_open_rgb(p).resize((side, side), Image.BILINEAR) for p, _ in rows]
    params = list(model.parameters()) + list(head.parameters())
    opt = torch.optim.AdamW(params, lr=lr, weight_decay=1e-4)
    loss_fn = nn.CrossEntropyLoss()
    gen = torch.Generator().manual_seed(seed)
    history = []
    if state:
        model.load_state_dict(state["model"])
        head.load_state_dict(state["head"])
        opt.load_state_dict(state["optimizer"])
        gen.set_state(state["shuffle_rng"])
        torch.set_rng_state(state["rng"])
        history = list(state["history"])
        log.info("Continuing after epoch %d/%d", state["epoch"], epochs)
    for epoch in range(len(history) + 1, epochs + 1):
        model.train()
        total_loss = correct = 0
        for batch in torch.randperm(len(rows), generator=gen).split(batch_size):
            x = torch.stack([tf(images[i]) for i in batch.tolist()]).to(device)
            y = targets[batch].to(device)
            logits = head(model(x))
            loss = loss_fn(logits, y)
            opt.zero_grad()
            loss.backward()
            opt.step()
            total_loss += loss.item() * len(batch)
            correct += (logits.argmax(1) == y).sum().item()
        history.append({"epoch": epoch, "loss": round(total_loss / len(rows), 4),
                        "accuracy": round(correct / len(rows), 4)})
        log.info("Fine-tune epoch %d/%d: loss %.4f, accuracy %.4f", epoch, epochs,
                 history[-1]["loss"], history[-1]["accuracy"])
        if checkpoint:
            checkpoint.save({"epoch": epoch, "model": model.state_dict(), "head": head.state_dict(),
                             "optimizer": opt.state_dict(), "rng": torch.get_rng_state(),
                             "shuffle_rng": gen.get_state(), "history": history})
    model.eval()
    return history


class CardIndex:
    """Reference embeddings with their card ids; a card's score is its best-matching image."""

    def __init__(self, embeddings, card_ids, names):
        self.embeddings = np.asarray(embeddings, dtype=np.float32)
        self.card_ids = list(card_ids)
        self.names = dict(names)
        self.cards = sorted(set(self.card_ids))
        self._cols = {c: [i for i, x in enumerate(self.card_ids) if x == c] for c in self.cards}

    def search(self, queries, k=5):
        """Per query: the top-k [(card_id, score)], best first."""
        views = isinstance(queries, PhotoViews)
        sims = np.atleast_2d(queries.vectors if views else queries) @ self.embeddings.T
        per_card = np.stack([sims[:, self._cols[c]].max(axis=1) for c in self.cards], axis=1)
        if views:
            owner = np.asarray(queries.owner)
            per_card = np.stack([per_card[owner == n].max(axis=0) for n in range(owner.max() + 1)])
        order = np.argsort(-per_card, axis=1, kind="stable")[:, :k]
        return [[(self.cards[j], float(per_card[q, j])) for j in row] for q, row in enumerate(order)]

    def save(self, folder):
        np.save(folder / "index.npy", self.embeddings)
        (folder / "labels.json").write_text(
            json.dumps({"card_ids": self.card_ids, "names": self.names}, ensure_ascii=False, indent=1),
            encoding="utf-8")

    @classmethod
    def load(cls, folder):
        labels = json.loads((folder / "labels.json").read_text(encoding="utf-8"))
        return cls(np.load(folder / "index.npy"), labels["card_ids"], labels["names"])


def evaluate(index, queries, labels, k=5):
    """Top-1 / top-k accuracy, the misses, the top-1 scores of correct matches,
    and the best score any wrong card reached for each query."""
    results = index.search(queries, k)
    top1 = 0
    misses, correct_scores, wrong_scores, topk_hits = [], [], [], []
    for label, ranked in zip(labels, results):
        best, score = ranked[0]
        wrong_scores.append(next((s for c, s in ranked if c != label), 0.0))
        if best == label:
            top1 += 1
            correct_scores.append(score)
        else:
            misses.append({"card_id": label, "predicted": best})
        topk_hits.append(label in [c for c, _ in ranked])
    topk = sum(topk_hits)
    n = len(labels)
    return {"top1": top1 / n, "top5": topk / n, "misses": misses,
            "correct_scores": correct_scores, "wrong_scores": wrong_scores,
            "top1_ranked": [ranked[0] for ranked in results],  # (card_id, score) per query
            "topk_hits": topk_hits}


def set_of(card_id):
    """The TCGdex set id of a card id: "sv03.5-025" -> "sv03.5"."""
    return card_id.rsplit("-", 1)[0]


def per_set_report(metrics, labels, threshold):
    """Accuracy per card set from evaluate()'s result (#73): {set id: {images, top1, ...}}."""
    counts = {}
    for label, (best, score), hit in zip(labels, metrics["top1_ranked"], metrics["topk_hits"]):
        c = counts.setdefault(set_of(label), Counter())
        c["images"] += 1
        c["top1"] += best == label
        c["top5"] += hit
        c["unknown"] += best == label and score < threshold
        c["wrong_accepted"] += best != label and score >= threshold
    return {s: {"images": c["images"],
                "top1": round(c["top1"] / c["images"], 4),
                "top5": round(c["top5"] / c["images"], 4),
                "unknown_rate": round(c["unknown"] / c["images"], 4),
                "wrong_accepted_rate": round(c["wrong_accepted"] / c["images"], 4)}
            for s, c in sorted(counts.items())}


def _cross_set_report(index, labels, top1_ranked, threshold, prefix):
    """Images matched to a card from another set, and cards that share a name across sets (#73)."""
    pairs, accepted, seen, right = Counter(), Counter(), Counter(labels), Counter()
    for label, (best, score) in zip(labels, top1_ranked):
        right[label] += best == label
        if set_of(best) != set_of(label):
            pairs[label, best] += 1
            accepted[label, best] += score >= threshold
    by_name = {}
    for card_id, name in sorted(index.names.items()):
        by_name.setdefault(name, []).append(card_id)
    same_name = [{"name": name, "cards": [{"card_id": c, "accuracy": round(right[c] / seen[c], 4)}
                                          for c in ids if seen[c]]}
                 for name, ids in sorted(by_name.items()) if len({set_of(c) for c in ids}) > 1]
    return {
        f"{prefix}_cross_set_rate": round(sum(pairs.values()) / len(labels), 4),
        f"{prefix}_cross_set_accepted_rate": round(sum(accepted.values()) / len(labels), 4),
        f"{prefix}_cross_set_confusions": [
            {"card_id": t, "name": index.names.get(t, ""), "predicted": p,
             "predicted_name": index.names.get(p, ""), "count": n, "accepted": accepted[t, p]}
            for (t, p), n in sorted(pairs.items(), key=lambda kv: (-kv[1], kv[0]))],
        f"{prefix}_same_name_cards": [s for s in same_name if s["cards"]],
    }


def per_card_report(index, queries, labels, threshold, prefix, k=5, max_confusions=10):
    """Accuracy per card for one split (#49), with keys prefixed by the split name.

    <prefix>_top1 / _top5        share of images whose card is first / in the top k
    <prefix>_unknown_rate        share of images matched to the right card but scored below the
                                 threshold, so the app would say "unknown"
    <prefix>_wrong_accepted_rate share of images matched to the wrong card above the threshold
    <prefix>_weak_cards          cards below 100% top-1: card_id, name, accuracy, images (worst first)
    <prefix>_confusions          most common true -> predicted pairs, with counts
    <prefix>_by_set              the first four numbers per card set (#73)
    <prefix>_cross_set_rate / _cross_set_accepted_rate / _cross_set_confusions
                                 images matched to a card from another set: share, share above the
                                 threshold, and every pair
    <prefix>_same_name_cards     card names found in more than one set, with each card's accuracy
    """
    m = evaluate(index, queries, labels, k)
    n = len(labels)
    seen, right = Counter(labels), Counter()
    unknown = wrong_accepted = 0
    confusions = Counter((x["card_id"], x["predicted"]) for x in m["misses"])
    for label, (best, score) in zip(labels, m["top1_ranked"]):
        if best == label:
            right[label] += 1
            unknown += score < threshold
        else:
            wrong_accepted += score >= threshold
    weak = sorted(({"card_id": c, "name": index.names.get(c, ""), "accuracy": round(right[c] / seen[c], 4),
                    "images": seen[c]} for c in seen if right[c] < seen[c]),
                  key=lambda w: (w["accuracy"], w["card_id"]))
    top_confusions = sorted(confusions.items(), key=lambda kv: (-kv[1], kv[0]))[:max_confusions]
    return {
        f"{prefix}_top1": round(m["top1"], 4),
        f"{prefix}_top5": round(m["top5"], 4),
        f"{prefix}_unknown_rate": round(unknown / n, 4),
        f"{prefix}_wrong_accepted_rate": round(wrong_accepted / n, 4),
        f"{prefix}_weak_cards": weak,
        f"{prefix}_confusions": [{"card_id": t, "predicted": p, "count": c} for (t, p), c in top_confusions],
        f"{prefix}_by_set": per_set_report(m, labels, threshold),
        **_cross_set_report(index, labels, m["top1_ranked"], threshold, prefix),
    }


def pick_threshold(correct_scores, wrong_scores, percentile):
    """The "unknown" cut-off from validation, as (threshold, source).

    If every correct match scored above every wrong card, the threshold sits halfway
    in that gap. Otherwise it is the score that `percentile`% of correct matches fall below.
    """
    if not correct_scores:
        return 0.0, f"validation p{percentile}"
    if wrong_scores and min(correct_scores) > max(wrong_scores):
        return (min(correct_scores) + max(wrong_scores)) / 2, "validation margin"
    return float(np.percentile(correct_scores, percentile)), f"validation p{percentile}"


class CardPredictor:
    def __init__(self, model, index, image_size, threshold, model_version="", train_photo_cards=(),
                 crop=False):
        self.crop = bool(crop)  # match the whole photo and the card cut out of it (#77)
        self.train_photo_cards = list(train_photo_cards)  # cards whose real photos it was trained on (#73)
        self.model, self.index = model, index
        self.image_size, self.threshold, self.model_version = image_size, threshold, model_version

    @classmethod
    def load(cls, model_dir):
        folder = Path(model_dir)
        meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
        model = build_backbone(meta["architecture"], pretrained=False, embed_dim=meta.get("embed_dim"))
        model.load_state_dict(torch.load(folder / "backbone.pt", map_location="cpu", weights_only=True))
        return cls(model.eval(), CardIndex.load(folder), meta["image_size"], meta["threshold"],
                   meta["model_version"], meta.get("train_photo_cards", []), meta.get("crop", False))

    def predict(self, image_path, k=5):
        query = embed(self.model, [image_path], self.image_size, crop=self.crop)
        ranked = self.index.search(query, k)[0]
        top = [{"card_id": c, "name": self.index.names.get(c, ""), "score": round(s, 6)} for c, s in ranked]
        card_id = top[0]["card_id"] if top[0]["score"] >= self.threshold else "unknown"
        return {"card_id": card_id, "top": top, "model_version": self.model_version}
