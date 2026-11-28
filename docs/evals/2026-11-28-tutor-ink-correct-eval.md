# The tutor points at the wrong term and corrects it: pointing scores, the check, cost (2026-11-28)

Scope: "Measured before merge" of `docs/tutor-ink-plan.md` (Revision 3, decisions 1, 5 and 7). The real `correct` action (`server/lib/teach-correct.ts`, two advanced-model calls on a tagged page picture) was run on synthetic handwritten pages whose correct tag set was written by hand **before any model ran**. **These are synthetic pictures, not Pencil strokes** (`server/eval/make_course_fixtures.py`): they diagnose the model's pointing, they do not measure real handwriting. Edward's next sessions give the real measurement (Debug builds already save every page picture, and now the tagged picture of a correction: `Documents/page-*-correct-*.png`).

## How it ran

- Script `server/eval/run-correct-eval.ts`: it drives the production handler (`handleTeach`, `action: "correct"`) with the real AI SDK models, so the prompts, both calls, the schemas and the acceptance rule are the server's. Models: both calls on `gpt-6.1-sol` (advanced level). Calls are counted at the provider with a hard stop (`--max-calls`) and a spend guard (`--budget`). `OPENAI_API_KEY` was loaded exec-only with `tsx --env-file=` from `tutoring/.env.local`; never read or printed. `TEACH_SEAL_KEY` was generated in the process. No database. **No sound.**
- The pictures: the fixtures in `server/eval/fixtures/courses-messy` (84 pages: 42 with one planted slip, 42 correct twins). `tools/handwriting/tag_pages.py` draws what the iPad draws: the line numbers in the margin, a blue numbered tag under each piece of the flagged line's ink (a run of pixel columns, cut where the gap is wider than max(7 px, 20% of the line's height), at most 12 tags; `InkTagger` does the same on stroke bounds), and nothing below the flagged line. The request carries the bank problem id (so the model has the reference solution, as on the iPad), the flagged line, the tags in picture pixels and the revision.
- The annotation (`fixtures/courses-messy/annotations.json`): for **23 wrong pages** (picked across 15 courses and error types; one page of the 24 first chosen, a perimeter slip whose fix needs two separate terms, was dropped before any run) the annotator looked at the tagged picture and wrote which tag numbers cover the wrong term, the text(s) that would be a correct replacement, and what each tag says. For **10 correct twins** the target is no correction. Three wrong pages need judging by eye (a fraction that is one piece, two terms in one line, a derivative that lost an inner factor): marked `manual`.
- Score: the model's tags against the annotated tags: **exact**, **acceptable** (another set the annotator accepted), **covers** (all the right tags and more: it would strike correct ink), **partial** (only some: it would leave wrong ink), **miss**, or **none** (no correction came back). Call 1's own answer is scored even when the check refuses the edit (the runner records both calls' answers), so the pointing and the check are measured separately.
- Pictures of what would be drawn (strike and the right term above it) were rendered for the accepted corrections (`tools/handwriting/render_corrections.py`) and looked at: `docs/evals/assets/tutor-ink-correct-drawn-1.png`, `-2.png`; the tagged picture the model sees: `tutor-ink-correct-tagged-picture-m7-28.png`.

## Result

Pointing (call 1, 23 wrong pages): **21 exact, 1 partial, 1 miss.** On the pre-registered annotation: exact 21 of 23 (91%). Reading the two non-exact answers by eye: the **partial** (36 × 4 = 124: the number is split into "12" and "4" by a gap in the handwriting; the model struck only "12" and wrote "14") is a valid narrower fix, because the middle digit is the slip and "12" holds it; and the **miss** (d/dx(sin 4x) = cos 4x lost its inner derivative; the model struck "= cos" and wrote "= 4 cos") also gives a right line. Both were added to the annotation as acceptable alternatives **after** seeing the model's answers and are marked as such in the file; with them the score is 23 of 23 pointing at the right ink with a right replacement, and the pre-registered 21 of 23 stands as the figure that was not fitted afterwards.

Replacement text: of the 22 drawn corrections of the final run, 18 matched the annotated replacement automatically (spaces removed, minus signs unified); the other 4 (the two alternatives above, the whole fraction "3·a^6/a^4" corrected to "27a^6/a^4", and the two-term fix "n^(-2-(-5))" and "n^3") were judged by eye and are right. **No wrong edit was drawn in any run.**

False corrections on the correct twins: **0 of 10 pages, in both passes (20 of 20 runs)**: every one came back `no_slip_found`, and the second call was not paid for.

The check (call 2), the part that was tuned:

| pass | check wording | drawn | refused | wrong edit drawn |
|---|---|---|---|---|
| 1 | strike must cover "all of the wrong part and none of the correct part" | 17 | 6 (all `strike_not_exact`; four of them with the right tag and the right replacement) | 0 |
| 2 | a tag may hold the wrong part together with correct ink the replacement writes again, when no smaller choice of tags holds the slip; call 1 is told to list the fewest tags | 22 | 1 | 0 (two drawn edits are narrower or different from the annotation and right) |

Pass 1's refusals were the check being right about the picture: the handwriting joins a sign to its number ("25 +"), a fraction is one piece, "= −1/6" is one piece, so striking the tag strikes some correct ink. The wording of pass 2 is the one in the code now. **It is not stable**: pass 3 reran the 8 pages whose result moved, twice each (16 runs, same prompts as pass 2): 9 drawn and 7 refused. Four pages account for all seven refusals: the negative slope of a fraction (2 of 2), the two-term exponent line (2 of 2), "= −1/6" (2 of 2) and one of the two runs of the derivative page; two of them (the exponent line and "= −1/6") had been drawn in pass 2. The failure direction is the safe one: nothing is drawn, and the voice explains the slip in words with the existing circle, as it did before this feature. Rate on the synthetic pages: drawn 22 of 23 in pass 2, and 9 of 16 on the unstable subset in pass 3.

Latency (wall time for both calls, one request, pass 1): wrong pages 12.1 s on average (28.5 s the slowest), correct pages 4.8 s (one call); pass 2 the same within a second. Cost: **$0.0072 per wrong page** (two calls with the picture) and **$0.0037 per correct page** (one call). The latency is why the voice says it is working it out before the pen moves and nothing is drawn until the answer arrives.

## What was measured in each pass, with the reason and the running total

| run | set | reason | provider calls | cost | running total |
|---|---|---|---|---|---|
| pilot 1 | 1 wrong page | does the whole path run end to end, and what does one request cost? | 2 | $0.0071 | $0.0071 |
| pilot 2 | the same page | after the runner learned to keep call 1's own answer (the check had refused this page and the pointing was invisible) | 2 | $0.0052 | $0.0123 |
| pass 1 | 23 wrong + 10 correct pages, check as first written | the pointing score and the false-correction rate | 56 | $0.1971 | $0.2094 |
| pass 2 | the same 33 pages, check and call 1 reworded | pass 1's four refusals with a right tag were the check being too strict about merged ink; does the wording fix that without letting a wrong edit through, and do the twins stay clean? | 56 | $0.2020 | $0.4114 |
| pass 3 | the 8 pages whose result moved, 2 runs each | is pass 2's improvement stable? (a case is repeated only where two runs disagreed) | 32 | $0.0958 | $0.5072 |

**Total: about $0.5072 of the US$20 ceiling** (148 provider calls). Rows (labels, counts, tokens, cost; no text): `server/eval/results/correct-pass1-2026-11-28.jsonl`, `-pass2-`, `-pass3-`; the details with tags and replacements: `correct-pass*-details-2026-11-28.json`. Nothing here touches the iPad.

## The 23 wrong pages (pass 2 prompts; "pass 1" is the check as first written)

| page | the line as written | annotated tags | call 1 tags | pointing | call 1 replacement | pass 2 | pass 1 |
|---|---|---|---|---|---|---|---|
| m5-26/ww4 | 36 × 4 = 124 | [5, 6] | [5] | partial | "14" | drawn | refused |
| m6-27/ww3 | 40 ÷ 8 = 6 in each part | [5] | [5] | exact | "5" | drawn | drawn |
| m7-08/ww3 | 3 + (-16) | [3] | [3] | exact | "16" | drawn | drawn |
| m7-28/ww2 | 3k = 25 + 4 | [3] | [3] | exact | "25 -" | drawn | refused |
| m8-16/ww4 | 5 × 7 = 30 | [5] | [5] | exact | "35" | drawn | drawn |
| m8-49/ww3 | a^2 + 10 = 169 | [3] | [3] | exact | "25" | drawn | drawn |
| m9-14/ww2 | 5x^2 – 3x + 2 – 2x^2 + 7x – 4 | [10] | [10] | exact | "+" | drawn | drawn |
| f10-31/ww6 | 3y = 11 + 8 | [4] | [4] | exact | "-" | drawn | drawn |
| pc11-94/ww3 | tan 135° = 1 | [4] | [4] | exact | "-1" | drawn | drawn |
| ca12-22/ww2 | f(x+h) = x^2 + 2xh + h^2 – 3x + 3h | [9] | [9] | exact | "-" | drawn | drawn |
| fm12-01/ww4 | perp slope = {3/2} | [2] | [2] | exact | "-3/2" | refused | drawn |
| fm12-20/ww4 | b^3 = 8 so b = {8/3} | [7] | [7] | exact | "2" | drawn | drawn |
| fm12-37/ww3 | C(6,4) = 6 · 4 = 24 | [3, 4, 5, 6, 7] | [3, 4, 5, 6, 7] | exact | "15" | drawn | drawn |
| pc12-37/ww3 | x(x – 2) = 1 | [5] | [5] | exact | "3" | drawn | drawn |
| c1-30/ww3 | {d/dx}(sin 4x) = cos 4x | [4] | [3] | miss | "= 4 cos" | drawn | refused |
| c1-42/ww5 | f(2) = 16 – 36 + 24 = -4 | [6] | [6] | exact | "4" | drawn | drawn |
| dm-31/ww4 | 238 = 8·28 + 12 | [5] | [5] | exact | "14" | drawn | drawn |
| m9-08/ww2 | {3 · a^6/a^4} | [1] | [1] | exact | "27a^6/a^4" | drawn | refused |
| pc11-26/ww3 | 2x – 1 = x^2 – 4 | [7] | [7] | exact | "4x + 4" | drawn | drawn |
| f10-03/ww4 | n^{-2–5} = n^{-7} | [1, 3] | [1, 3] | exact | "n^(-2-(-5))    n^3" | drawn | drawn |
| m6-55/ww2 | (6 × 10) × 5 ÷ 2 | [2] | [2] | exact | "+ 10)" | drawn | refused |
| fm11-11/ww3 | 5x = 180 | [1] | [1] | exact | "6x" | drawn | drawn |
| c1-01/ww6 | = {-1/-6} = -{1/6} | [2] | [2] | exact | "= 1/6" | drawn | refused |

The correct twins (10 pages, the same lines in a correct page): all `no_slip_found`, call 1 only.

## What this does not show

- **Real handwriting.** These are synthetic pages. How the gap rule cuts real Pencil strokes into pieces (it joined a sign or a label to its neighbour on five pages: m7-28, m6-55, c1-01, fm12-01, c1-30; kept a whole fraction as one piece on m9-08; and split one number in two on m5-26) is what Edward's sessions show; the tags are the one thing here whose accuracy on a real hand nobody has measured.
- **Stability of the check.** One run per page in pass 1 and 2, two on the 8 unstable pages in pass 3; the check flips on four pages between runs. A page that is refused is the safe outcome, but the share drawn on real pages is unknown.
- **The drawn result on the iPad.** The pictures are from a plain line renderer (`render_corrections.py`), not PencilKit; the layout is the iPad's. The iPad draws the strike with the tutor's pen and the voice's explanation is unverified until an audible run.
- Two corrections (the exponent line with two separate terms, the whole fraction) are drawn awkwardly: the replacement of two struck pieces is written as one string above the first piece, so the second term lands to the right of where its struck ink is. One string per tag group is a possible later refinement, not built.