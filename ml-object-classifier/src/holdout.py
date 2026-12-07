"""Training on only part of one card set (Story #84).

Every card stays in the matcher's index, but the backbone is fine-tuned on a seeded share of one set's cards,
spread across rarities. The other cards of that set are never trained on, so the results show how well the
matcher recognises cards it never saw in training.

Config (card_matcher section):
    trained_subset:
      set: sv10.5w      # TCGdex set id
      fraction: 0.2     # share of the set's cards to train on, 0 to 1
      seed: 84          # which cards are picked
      keep_out: []      # cards never picked, e.g. the ones photographed for testing
"""
import random
from collections import Counter

from card_matcher import DatasetError, set_of

KEYS = {"set", "fraction", "seed", "keep_out"}


def check_subset(subset, set_ids, card_ids):
    """Stop on an unusable trained_subset setting; returns it with defaults filled in."""
    if not isinstance(subset, dict):
        raise DatasetError("trained_subset must be a mapping with set, fraction and optionally seed and keep_out")
    unknown = set(subset) - KEYS
    if unknown:
        raise DatasetError(f"trained_subset: unknown setting(s) {', '.join(sorted(unknown))}")
    set_id, fraction = subset.get("set"), subset.get("fraction")
    if set_id is None:
        raise DatasetError("trained_subset: set is missing")
    if set_id not in set_ids:
        raise DatasetError(f"trained_subset: set {set_id!r} is not in manifest.csv")
    if isinstance(fraction, bool) or not isinstance(fraction, (int, float)) or not 0 <= fraction <= 1:
        raise DatasetError(f"trained_subset: fraction must be a number from 0 to 1, not {fraction!r}")
    seed = subset.get("seed", 42)
    if isinstance(seed, bool) or not isinstance(seed, int):
        raise DatasetError(f"trained_subset: seed must be a whole number, not {seed!r}")
    keep_out = subset.get("keep_out") or []
    if not isinstance(keep_out, list):
        raise DatasetError("trained_subset: keep_out must be a list of card ids")
    for card_id in keep_out:
        if card_id not in card_ids:
            raise DatasetError(f"trained_subset: keep_out card {card_id!r} is not in manifest.csv")
        if set_of(card_id) != set_id:
            raise DatasetError(f"trained_subset: keep_out card {card_id} is not in set {set_id}")
    total = sum(set_of(c) == set_id for c in card_ids)
    if round(fraction * total) > total - len(set(keep_out)):
        raise DatasetError(f"trained_subset: can't train on {round(fraction * total)} of {total} cards "
                           f"and keep {len(set(keep_out))} out")
    return {"set": set_id, "fraction": fraction, "seed": seed, "keep_out": sorted(set(keep_out))}


def pick_trained_cards(manifest_rows, set_id, fraction, seed=42, keep_out=()):
    """A seeded, sorted list of round(fraction * cards) cards of one set, shared across rarities in proportion.

    manifest_rows: dicts with card_id and (optionally) rarity. Cards in keep_out are never picked.
    """
    cards = sorted((r["card_id"], r.get("rarity") or "") for r in manifest_rows if set_of(r["card_id"]) == set_id)
    want = round(fraction * len(cards))
    groups = {}
    for card_id, rarity in cards:
        groups.setdefault(rarity, []).append(card_id)
    # Largest-remainder share per rarity, then capped at the cards each rarity has left after keep_out.
    exact = {r: fraction * len(ids) for r, ids in groups.items()}
    share = {r: int(x) for r, x in exact.items()}
    for r in sorted(groups, key=lambda r: (-(exact[r] - share[r]), r))[:want - sum(share.values())]:
        share[r] += 1
    rng = random.Random(seed)
    free = {r: [c for c in ids if c not in set(keep_out)] for r, ids in sorted(groups.items())}
    for r in free:
        rng.shuffle(free[r])
    picked = {r: free[r][:share[r]] for r in free}
    short = want - sum(map(len, picked.values()))
    for r in sorted(free, key=lambda r: (-(len(free[r]) - len(picked[r])), r)):  # rarities that ran out
        extra = free[r][len(picked[r]):len(picked[r]) + short]
        picked[r] += extra
        short -= len(extra)
    return sorted(c for ids in picked.values() for c in ids)


def resolve_subset(subset, manifest_rows):
    """The checked setting plus trained_cards and untrained_cards, or None without a setting."""
    if subset is None:
        return None
    card_ids = {r["card_id"] for r in manifest_rows}
    s = check_subset(subset, {set_of(c) for c in card_ids}, card_ids)
    trained = pick_trained_cards(manifest_rows, s["set"], s["fraction"], s["seed"], s["keep_out"])
    untrained = sorted(c for c in card_ids if set_of(c) == s["set"] and c not in set(trained))
    return {**s, "trained_cards": trained, "untrained_cards": untrained}


def by_training_report(metrics, labels, threshold, set_id, untrained):
    """evaluate()'s numbers for one set's trained and never-trained cards, like per_set_report()."""
    counts = {"trained": Counter(), "never_trained": Counter()}
    for label, (best, score), hit in zip(labels, metrics["top1_ranked"], metrics["topk_hits"]):
        if set_of(label) != set_id:
            continue
        c = counts["never_trained" if label in untrained else "trained"]
        c["images"] += 1
        c["top1"] += best == label
        c["top5"] += hit
        c["unknown"] += best == label and score < threshold
        c["wrong_accepted"] += best != label and score >= threshold
    return {g: {"images": c["images"],
                "top1": round(c["top1"] / c["images"], 4) if c["images"] else None,
                "top5": round(c["top5"] / c["images"], 4) if c["images"] else None,
                "unknown_rate": round(c["unknown"] / c["images"], 4) if c["images"] else None,
                "wrong_accepted_rate": round(c["wrong_accepted"] / c["images"], 4) if c["images"] else None}
            for g, c in counts.items()}
