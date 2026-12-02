# v0.7.1 against v0.4.1 (Story #78)

Committed **before v0.7.0 was trained or anything was scored.**

## Models
- **v0.4.1**: v0.4.0 (20 copies per card) with cropping when matching (#77).
- **v0.7.1**: v0.7.0 with cropping when matching, made with `copy_model.py`. v0.7.0 is trained with v0.4.0's settings
  (no card cropping in training, no real photos, 8 epochs, lr 0.0001, 224 px, seed 42) plus 60 copies of the 66
  special me01 cards. v0.4.0 trained on the laptop's CPU, v0.7.0 on aidev's RTX 3080.

## Photos (E, 2026-12-02: "use all of the real photos for testing")
Every real photo is scored as a test photo; there is no tuning part. **The cut-off is fixed at 0.863** for both models
(v0.4.1's). v0.7.0's own val-picked cut-off is recorded but not used.
- set 151: E's 30 photos (`es`, `phone1`)
- me01: E's 30 photos (`es`, `phone1`), EV's 37 (`ev`, `iphone16`) and the 16 photos of #77's check (`ev`, `iphone16`, already scored once)
- Most of these photos were looked at before (#73, #77). None was trained on by either model. None shows a special card.

Also: the stress set (synthetic, same kind of generator as the training copies), split into the 66 special me01 cards and
the rest; and, for unknown cards, each image with its own card taken out of the index.

## Rule (E, 2026-12-02)
v0.7.1 replaces v0.4.1 as the demo model only with **no regression on the other cards and no extra wrong cards accepted**:
on the real photos, and on the stress set without the special cards. A gain on the special cards isn't required. Any
change of demo model needs E's OK.
