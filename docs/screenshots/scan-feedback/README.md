# "Was this correct?" feedback (2026-12-07)

Story: #58. Small phone 360x640 dp, large phone 412x915 dp, both at 3x.
Before: master `acaeb10`. After: `58-scan-feedback`.

These were rendered with Flutter's test renderer using the real Roboto and Material Icons fonts, not taken on a device. The server and card search were stubbed: the cards ("Test Set") are made up, and the Poké Ball image stands in for the captured photo. Card search (#57) isn't built yet, so in the real app the picker says search isn't available yet and offers "Not sure" and Cancel.

| Screen | Before | After |
|---|---|---|
| Result, low confidence | [small](small-before-result.png), [large](large-before-result.png) (no badge, question at the bottom) | [small](small-after-low-confidence.png), [large](large-after-low-confidence.png) (badge, question first) |
| The question | [small](small-before-question.png), [large](large-before-question.png) (saved nowhere) | Yes saved: [small](small-after-saved.png), [large](large-after-saved.png) |
| No, pick the card | None | [small](small-after-picker.png), [large](large-after-picker.png) |
| Save failed | None | [small](small-after-failed.png), [large](large-after-failed.png) (error with Retry) |
| Guest answers | None | [small](small-after-guest.png), [large](large-after-guest.png) (asked to log in) |
| History | [small](small-before-history.png), [large](large-before-history.png) | [small](small-after-history.png), [large](large-after-history.png) (the answer on each scan) |
