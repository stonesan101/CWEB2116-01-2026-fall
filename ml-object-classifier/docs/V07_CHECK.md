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

## Results
Scored once, on 2026-12-02, after the rules above were committed (f223bfd). Both models crop when matching, cut-off
0.863. Each cell is v0.4.1 / v0.7.1.

| Photos | Images | Right | Right and accepted | Wrong accepted | Own card removed, another accepted |
|---|---|---|---|---|---|
| set 151, es/phone1 | 30 | 30 / 30 | 30 / 30 | 0 / 0 | 0 / 0 |
| MEG, es/phone1 | 30 | 30 / 30 | 29 / **30** | 0 / 0 | 0 / 0 |
| MEG, ev/iphone16 | 37 | 37 / 37 | 37 / 37 | 0 / 0 | 0 / **1** |
| MEG, ev/iphone16, #77 check (scored once before) | 16 | 16 / 16 | 15 / 14 | 0 / 0 | 0 / 0 |
| **All real photos** | **113** | 113 / 113 | **111 / 111** | 0 / 0 | 0 / 1 |
| Stress, 66 special MEG cards | 330 | 330 / 330 | 329 / 330 | 0 / 0 | 0 / 0 |
| Stress, all other cards | 1,645 | 1,644 / 1,643 | 1,643 / 1,641 | 0 / **1** | 1 / 2 |

- **v0.7.1 doesn't meet the bar.** On the other cards' stress images it accepts one wrong card that v0.4.1 doesn't:
  Nidoran♀ `sv03.5-029` as Snom `me01-042`, at 0.864, just over 0.863. It also gets one more stress image wrong
  (Nidoqueen `sv03.5-116` as `sv03.5-055`, rejected at 0.844). With its own card taken out of the index, one more of EV's
  photos and one more stress image is accepted as another card. **v0.4.1 stays the demo model.**
- On the real photos the two are tied (111 and 111 of 113). The photos each one misses: v0.4.1 misses E's Shedinja es_002
  (0.856) and EV's Greavard 101 (0.764). v0.7.1 misses that Greavard (0.786) and EV's Fearow 101 (0.844).
- The special cards: 330 of 330 right for both, and the one v0.4.1 left "unknown" is now accepted. That set is synthetic,
  from the same kind of generator as the training copies, and no real photo of a special card exists, so this isn't
  evidence about real special cards.
- Each difference above is one or two images: about equal, with v0.7.1 slightly riskier on cards that aren't indexed.
- v0.7.0 itself (no cropping when matching) picked a cut-off of 0.850 from val (percentile rule, because a wrong match
  overlapped the right ones). It wasn't used. Training: 201 s on the RTX 3080, peak memory 5.1 GB, 10,935 images, model
  SHA-256 `830aa752…56917a`, the same on aidev and the laptop. v0.4.0 trained on the CPU, so a tiny part of any
  difference can be the device.
