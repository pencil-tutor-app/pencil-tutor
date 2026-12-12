# What the tutor has to be able to write: inventory and glyph coverage (2026-11-28)

Step 1 of `docs/tutor-ink-plan.md` (Revision 3, decision 2). The tutor writes the worked solution of a problem and the corrected term of a struck one, so everything the bank and the model can put in a solution line must be drawable, and a character with no glyph must never throw.

## What was counted

Every `worked_solution` line and `final_answer` in the problem bank: 1,024 problems (15 course files plus the original unit 3 file), **5,122 lines, 177 distinct characters**. Script: `tools/handwriting/tutor_ink_inventory.py`. The planted solutions of the Show me how eval (`server/eval/planted-solutions.ts`) are in the CI test as well. The generated solutions of the earlier Show me how eval were not kept (its `--details` file was written outside the repo and `server/eval/results/show-me-*.jsonl` hold labels, counts and cost only), so the model's own writing is covered by a safety set of the symbols the prompt notation allows, and by the lines recorded from the correction eval (`docs/evals/2026-11-28-tutor-ink-correct-eval.md`).

## Characters

The student-handwriting synthesizer's character table (`tools/handwriting/ink_synth.py:97` throws on an unmapped character) could not draw **47 of the 177 characters**. Now every one has a way to be written:

| how | characters (occurrences in the bank) |
|---|---|
| construct, not a glyph | `^` 270, `_` 41, `√` 323, `∛` 21, `∜` 6, `½` 3 (a stacked fraction), `ᵀ` 18, `ˣ` 15, `ᶜ` 7 (raised), `ₙ` 26, `ᵢ` 4, `₊` 1 (lowered) |
| glyph from the Hershey math set | `≡` 30, `‖` 26, `∪` 22, `∩` 17, `∃` 8, `⟨` 5, `⟩` 5, `Θ` 4, `″` 12 |
| glyph drawn as strokes in `tools/handwriting/tutor_glyphs.py` | `✓` 49, `¬` 42, `∠` 26, `…` 14, `∘` 13, `∨` 10, `∧` 8, `∉` 8, `□` 7, `∀` 6, `⌈` 6, `⌉` 6, `∎` 5, `ô` 4, `⌊` 3, `⌋` 3, `⇒` 3, `ℝ` 3, `△` 2, `∅` 2, `∤` 2, `↔` 2, `⊢` 1, `⊆` 1, `⊇` 1, `✗` 1 |

The table is `shared/tutor-ink/glyphs.json` (222 glyphs; generated, bundled into the app by `ios/Scripts/bundle_problems.py`). **CI test:** `server/test/tutor-ink-glyphs.test.ts` (runs in the server workflow on every push that touches `server/**` or `shared/**`) fails, naming the character, its code point and the problems it is in, when any bank line, planted eval line, recorded eval line or any symbol of the notation safety set has no glyph; it also fails when the committed glyph file is stale against the generator, or a glyph has fewer than two points. At runtime an unmapped character is drawn as a small open box and counted as the fallback label `glyph_missing` (never thrown, never dropped).

## Constructs (lines that contain each, and how many in all)

| construct | lines | tokens | how it is laid out |
|---|---|---|---|
| power (`x^2`, `e^(-3x)`, `x²`) | 1,071 | 1,793 | raised, 62% size |
| subscript (`a_{n+1}`, `x₁`) | 153 | 333 | lowered, 62% size |
| square root | 183 | 323 | radical and bar grown to the radicand |
| cube / fourth root | 14 / 5 | 21 / 6 | small index at the radical's shoulder |
| `a/b` stacked fraction | 907 | 1,658 | bar at the minus-sign height, 82% size; **not stacked when only the last factor of a product would be over the bar** (`m(m + 1)(m + 2)/3`: found in the first picture, it had drawn `m(m + 1)` beside a fraction of `(m + 2)` over 3) |
| bracketed group, tall when it holds a fraction or matrix | 1,769 | 3,357 | drawn brackets grown to the content |
| matrix, including the augmented bar | 125 | 163 | grid with drawn brackets |
| operator limits (`Σ_{k=1}^{20}`) | 5 | 5 | bounds above and below the operator |
| Greek 217 lines, arrows 112, marks and brackets 115, sets 26, logic 23 | | | glyphs |

Width: at the cap height of 24 pt and a 900 pt line, 3,695 lines fit one row, 1,318 take two, 105 take three, 2 four and 2 five (**1,427 lines wrap**): the text is wrapped between words to the line width, never cut, never forced on one line (decision 3). Lines with a character that has no glyph: 0.

## Pictures

`docs/evals/assets/tutor-ink-reference-*.png`: real bank lines (the shortest long-enough one and the longest that fits, per construct) written by the reference renderer (`tools/handwriting/tutor_ink_gallery.py`, the layout, slant and smoothing the iPad uses, drawn with a plain line renderer). They were looked at, which is how the product-fraction defect above was found. The iPad's own picture (PencilKit pen) comes from the CI gallery test `TutorInkGalleryTests`; see `docs/evals/assets/tutor-ink-ipad-*.png` when attached.

Legibility, my reading: plain equations, powers, roots and matrices read cleanly at 24 pt; the double-struck `ℝ` reads as an R with a second stem; the end-of-proof box `∎` reads as a small striped box (a legible mark, not a solid square); a root with an index and a sum with limits are the smallest things on the page (the bounds are 60% of the cap) and are the ones to check first on the iPad.
