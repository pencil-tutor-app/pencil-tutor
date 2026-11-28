# Tutor ink on Edward's iPad, silent (2026-11-28)

The app was CI artifacts re-signed on the Mac and installed with `devicectl`; there was no local build and no sound. The server was deployed from `main` after #9 (#10 and #11 are iPad-only). Raw session logs stay off the repo.

| round | build | what ran | result |
|---|---|---|---|
| 1 | #9 | la-02: Show me how, 7 × Next, Try one like it | all 8 lines written (4.1 to 5.4 s per matrix step, 2.1 to 2.9 s per line); new checked problem in 15.4 s, page swapped. **Bugs:** step 3's matrix ran into step 4; step 2 was pushed off the right edge by a sideways re-centre. |
| 1 | #9 | la-01 planted slip (`x = 3`): replay, circle, correct | circled line 2; `correct` applied in 5.4 s (strike the 3, write 2). **Bug:** the 2 was a third of the 3's height. |
| 2 | #10 | the same two | la-02 clean ([steps 1 to 4](assets/tutor-ink-device-la02-steps1-4.jpg), [through the answer](assets/tutor-ink-device-la02-answer.jpg)). Correction full size, but it landed on the line above (32 pt gap). |
| 3 | #11 | la-01 correction | `correction_placed {place: right, arrow: drawn, height_pct: 100}`: the 3 is struck and an arrow leads to a 2 beside it, clear of all ink ([picture](assets/tutor-ink-device-la01-correction.jpg)). |

Seen, not fixed:
- The hint card covers the end of the next line ("−1" on line 3) in round 3.
- The written hint said "Recheck division by the coefficient": jargon, against the plain-words rule.
- Two-piece corrections and a strike at the start of a tight line, which gets no arrow, are known limits (`docs/ipad-teach-mode.md`).

Not covered: the spoken path (the voice explaining each step, "next" said aloud, interruption, pacing) and real Pencil handwriting with real mistakes. Both need Edward's session.
