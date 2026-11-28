import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { describe, it } from "node:test";
import { PLANTED } from "../eval/planted-solutions.js";

// Decision 2 of docs/tutor-ink-plan.md: every character the tutor may have to write has a glyph. The tutor writes bank worked-solution
// lines, final answers, the solutions the evals check, and what the model writes in the notation the prompts allow. This fails on any
// character none of those can be drawn with, and names it with the problems it is in. The glyphs are built by
// tools/handwriting/tutor_glyphs.py into shared/tutor-ink/glyphs.json, which the iPad bundles (ios/Scripts/bundle_problems.py).

const root = new URL("../../", import.meta.url);
const read = (rel: string) => readFileSync(new URL(rel, root), "utf8");

type Glyph = { w: [number, number]; s: [number, number][][] };
type GlyphDoc = {
  version: number;
  cap_units: number;
  base_y: number;
  space_units: number;
  superscripts: Record<string, string>;
  subscripts: Record<string, string>;
  fractions: Record<string, [string, string]>;
  roots: Record<string, string>;
  aliases: Record<string, string>;
  glyphs: Record<string, Glyph>;
};
type Problem = { id: string; worked_solution: string[]; final_answer: string };

const glyphDoc: GlyphDoc = JSON.parse(read("shared/tutor-ink/glyphs.json"));

// The same rule as tools/handwriting/tutor_ink.py can_draw and ios Core/TutorInkGlyphs.swift canWrite.
const canWrite = (ch: string): boolean =>
  /\s/u.test(ch) ||
  ch in glyphDoc.glyphs ||
  (ch in glyphDoc.aliases && glyphDoc.aliases[ch]! in glyphDoc.glyphs) ||
  ch in glyphDoc.superscripts ||
  ch in glyphDoc.subscripts ||
  ch in glyphDoc.fractions ||
  ch in glyphDoc.roots;

function bankProblems(): Problem[] {
  const courses = readdirSync(new URL("shared/courses/", root), { withFileTypes: true }).filter((e) => e.isDirectory());
  const files = [...courses.map((c) => `shared/courses/${c.name}/problems.json`), "shared/problems.json"];
  return files.flatMap((f) => JSON.parse(read(f)) as Problem[]);
}

// What the prompts' notation allows and the symbols a model reaches for in worked solutions, so a character no bank line has yet is still covered.
const NOTATION_SAFETY_SET =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .,:;!?'\"()[]{}|/\\^_+-=<>*#%&@~`$" +
  "−×÷·±∓≠≈≤≥∞√∛∜∑∏∫∂∇°′″→←↑↓↔⇒⇔⟹⟺∈∉⊂⊆⊃⊇∪∩∅∖∀∃¬∧∨∴∵∠⊥∥‖∣⌈⌉⌊⌋⟨⟩…⋯✓✗□∎△∘⊕⊗ℝℕℤℚℂ≡∼∝" +
  "αβγδεζηθικλμνξοπρστυφχψωΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ" +
  "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ₀₁₂₃₄₅₆₇₈₉₊₋ₙᵢⱼₖₓᵀˣᶜ½⅓¼¾–—‘’“”";

describe("tutor ink glyphs", () => {
  it("the committed glyph file is the one tools/handwriting/tutor_glyphs.py builds", () => {
    const script = new URL("tools/handwriting/tutor_glyphs.py", root).pathname;
    const out = execFileSync("python3", ["-I", script, "--check"], { encoding: "utf8" });
    assert.match(out, /up to date/);
  });

  it("every glyph is writable: bearings in order, at least one stroke of two points, finite numbers", () => {
    const names = Object.keys(glyphDoc.glyphs);
    assert.ok(names.length > 200, `only ${names.length} glyphs`);
    for (const [ch, glyph] of Object.entries(glyphDoc.glyphs)) {
      const [left, right] = glyph.w;
      assert.ok(Number.isFinite(left) && Number.isFinite(right) && left < right, `${ch}: bad bearings`);
      if (ch.trim() === "") continue;
      assert.ok(glyph.s.length >= 1, `${ch}: no strokes`);
      for (const poly of glyph.s) {
        assert.ok(poly.length >= 2, `${ch}: a stroke with fewer than 2 points`);
        for (const [x, y] of poly) assert.ok(Number.isFinite(x) && Number.isFinite(y), `${ch}: a point is not a number`);
      }
    }
  });

  it("the script, fraction, root and alias tables only point at characters that can be written", () => {
    for (const [from, to] of Object.entries(glyphDoc.superscripts)) assert.ok(to in glyphDoc.glyphs, `superscript ${from} -> ${to}`);
    for (const [from, to] of Object.entries(glyphDoc.subscripts)) assert.ok(to in glyphDoc.glyphs, `subscript ${from} -> ${to}`);
    for (const [from, [n, d]] of Object.entries(glyphDoc.fractions)) assert.ok(n in glyphDoc.glyphs && d in glyphDoc.glyphs, `fraction ${from}`);
    for (const [from, to] of Object.entries(glyphDoc.aliases)) assert.ok(to in glyphDoc.glyphs, `alias ${from} -> ${to}`);
  });

  it("every character in the 1,024 bank problems' worked solutions and final answers can be written", () => {
    const problems = bankProblems();
    assert.ok(problems.length >= 1024, `only ${problems.length} problems read`);
    const missing = new Map<string, Set<string>>();
    let lines = 0;
    for (const p of problems) {
      for (const text of [...p.worked_solution, p.final_answer]) {
        lines += 1;
        for (const ch of text) if (!canWrite(ch)) (missing.get(ch) ?? missing.set(ch, new Set()).get(ch)!).add(p.id);
      }
    }
    const report = [...missing].map(([ch, ids]) => `${JSON.stringify(ch)} U+${ch.codePointAt(0)!.toString(16).toUpperCase().padStart(4, "0")} in ${[...ids].slice(0, 4).join(", ")}`);
    assert.deepEqual(report, [], `${missing.size} characters of ${lines} bank lines have no glyph: add them to tools/handwriting/tutor_glyphs.py`);
  });

  it("every character in the eval's planted solutions, the recorded eval lines and the notation safety set can be written", () => {
    const planted = PLANTED.flatMap((p) => [...p.steps, p.finalAnswer]);
    const recordedPath = "server/eval/fixtures/tutor-ink-eval-lines.json";
    const recorded: string[] = existsSync(new URL(recordedPath, root)) ? JSON.parse(read(recordedPath)) : [];
    const missing = new Set<string>();
    for (const text of [...planted, ...recorded, NOTATION_SAFETY_SET]) for (const ch of text) if (!canWrite(ch)) missing.add(ch);
    assert.deepEqual([...missing].map((c) => `${c} U+${c.codePointAt(0)!.toString(16)}`), []);
    assert.ok(planted.length >= 40);
  });
});
