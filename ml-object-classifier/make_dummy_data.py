"""Generate a tiny synthetic dataset (3 classes) to smoke-test the training pipeline.
Accuracy on this data is meaningless - it only proves the pipeline runs end to end.
Usage: python make_dummy_data.py
"""
import random
from pathlib import Path
from PIL import Image, ImageDraw

random.seed(0)
CLASSES = {"red_circle": "red", "green_square": "green", "blue_triangle": "blue"}
N_TRAIN, N_VAL, SIZE = 40, 10, 128


def make(cls, color, path):
    img = Image.new("RGB", (SIZE, SIZE), tuple(random.randint(180, 255) for _ in range(3)))
    d = ImageDraw.Draw(img)
    x, y, r = random.randint(30, 98), random.randint(30, 98), random.randint(15, 30)
    if cls == "red_circle":
        d.ellipse([x - r, y - r, x + r, y + r], fill=color)
    elif cls == "green_square":
        d.rectangle([x - r, y - r, x + r, y + r], fill=color)
    else:
        d.polygon([(x, y - r), (x - r, y + r), (x + r, y + r)], fill=color)
    img.save(path)


for split, n in (("train", N_TRAIN), ("val", N_VAL)):
    for cls, color in CLASSES.items():
        folder = Path("data") / split / cls
        folder.mkdir(parents=True, exist_ok=True)
        for i in range(n):
            make(cls, color, folder / f"{i}.png")
print("Created dummy dataset in data/train and data/val")
