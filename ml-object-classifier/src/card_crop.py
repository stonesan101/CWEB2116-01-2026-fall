"""Find the card in a photo (Story #77), so a card that is small in the frame keeps its detail.

  card_views(image)   # [the whole photo, the card cropped out and upright, ...]

The matcher shrinks every image to a small square. card_views gives it more than one look at a
photo: the whole photo, plus the card cut out (a card lying sideways is tried turned both ways),
or the middle of the photo when no card is found. The best-scoring look counts, so a wrong crop
can't make a photo worse than matching it whole. Only Pillow and NumPy.
"""
import numpy as np
from PIL import Image

GRID = 96             # the search runs on a thumbnail this long
CENTER = 0.8          # part of the photo used when no card is found
MIN_AREA, MAX_AREA = 0.02, 0.65  # a card's share of the photo; bigger means it already fills it
MIN_ASPECT, MAX_ASPECT = 1.15, 1.7  # long side / short side (a card is 1.4; tilt changes it)
MARGIN = 0.03


def _rgb(image):
    return image.convert("RGBA").convert("RGB") if image.mode in ("P", "LA", "RGBA") else image.convert("RGB")


def _box_mean(a, r=2):
    p = np.pad(a, r, mode="edge")
    h, w = a.shape
    return sum(p[r + i:r + i + h, r + j:r + j + w]
               for i in range(-r, r + 1) for j in range(-r, r + 1)) / (2 * r + 1) ** 2


def _foreground(pixels):
    """Cells that are busy, or unlike the photo's border in color (the table the card lies on)."""
    luma = pixels.mean(axis=2)
    h, w = luma.shape
    edges = (np.abs(np.diff(luma, axis=1, prepend=luma[:, :1])) + np.abs(np.diff(luma, axis=0, prepend=luma[:1])))
    busy = _box_mean(edges)
    m = max(2, int(min(h, w) * 0.05))
    border = np.concatenate([pixels[:m].reshape(-1, 3), pixels[:, :m].reshape(-1, 3), pixels[:, -m:].reshape(-1, 3)])
    table = np.median(border, axis=0)
    spread = np.linalg.norm(border - table, axis=1).mean() + 8
    hue = pixels / (pixels.sum(axis=2, keepdims=True) + 30)
    table_hue = np.median(border / (border.sum(axis=1, keepdims=True) + 30), axis=0)
    score = (busy / (np.percentile(busy, 90) + 6)
             + 0.5 * np.minimum(np.linalg.norm(pixels - table, axis=2) / (3 * spread), 2)
             + 0.5 * np.minimum(np.linalg.norm(hue - table_hue, axis=2) * 12.75, 2))
    low, high = np.percentile(score, 20), np.percentile(score, 95)
    if high - low < 0.5:  # nothing stands out
        return np.zeros_like(score, dtype=bool)
    return score > (low + high) / 2


def _largest_region(mask):
    """(rows, columns) of the biggest connected patch."""
    todo, best = mask.copy(), []
    h, w = mask.shape
    for start in zip(*np.nonzero(mask)):
        if not todo[start]:
            continue
        todo[start] = False
        stack, region = [start], []
        while stack:
            y, x = stack.pop()
            region.append((y, x))
            for v, u in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= v < h and 0 <= u < w and todo[v, u]:
                    todo[v, u] = False
                    stack.append((v, u))
        if len(region) > len(best):
            best = region
    return np.array(best).reshape(-1, 2).T


def find_card(image):
    """(left, top, right, bottom) of the card, or None when nothing card-shaped stands out."""
    w, h = image.size
    if min(w, h) < 32:
        return None
    k = GRID / max(w, h)
    small = _rgb(image).resize((max(8, round(w * k)), max(8, round(h * k))), Image.BOX)
    rows, cols = _largest_region(_foreground(np.asarray(small, dtype=float)))
    if not len(rows):
        return None
    sx, sy = w / small.width, h / small.height
    top, bottom = np.percentile(rows, [1, 99])
    left, right = np.percentile(cols, [1, 99])
    # _box_mean smears the card's edge outwards by about a cell.
    left, top, right, bottom = (left + 1) * sx, (top + 1) * sy, right * sx, bottom * sy
    bw, bh = right - left, bottom - top
    if min(bw, bh) <= 0:
        return None
    if not (MIN_ASPECT <= max(bw, bh) / min(bw, bh) <= MAX_ASPECT and MIN_AREA <= bw * bh / (w * h) <= MAX_AREA):
        return None
    return (max(0, round(left - MARGIN * bw)), max(0, round(top - MARGIN * bh)),
            min(w, round(right + MARGIN * bw)), min(h, round(bottom + MARGIN * bh)))


def card_views(image):
    """The whole photo first, then the card upright (see the module text)."""
    box = find_card(image)
    if box:
        card = image.crop(box)
        if card.width > card.height:  # sideways: either turn can be the upright one
            return [image, card.rotate(90, expand=True), card.rotate(270, expand=True)]
        return [image, card]
    w, h = image.size
    cw, ch = max(1, round(w * CENTER)), max(1, round(h * CENTER))
    left, top = (w - cw) // 2, (h - ch) // 2
    return [image, image.crop((left, top, left + cw, top + ch))]
