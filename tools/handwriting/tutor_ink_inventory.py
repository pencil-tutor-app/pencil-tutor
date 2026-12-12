#!/usr/bin/env python3
"""What the tutor has to be able to write: every worked-solution line and final answer in the problem bank, counted by character and by
construct, and checked against the glyph table. Prints the numbers that go into docs/evals/2026-11-28-tutor-ink-inventory.md.

  python3 tools/handwriting/tutor_ink_inventory.py [--json out.json] [--extra file.json ...]

--extra takes a JSON file that is a list of strings (more lines to count, such as the solutions an eval run produced).
Exit status 1 when any character has no way to be drawn. Standard library only.
"""
from __future__ import annotations

import collections
import glob
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tutor_ink as ink  # noqa: E402

REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
SHARED = os.path.join(REPO, "shared")
GREEK = set("αβγδεζηθικλμνξοπρστυφχψωΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ")
ARROWS = set("→←↑↓↔⇒⇔⟶⟵⟹⟺")
LOGIC = set("¬∧∨∀∃∴∵⊢⊥")
SETS = set("∈∉⊂⊃⊆⊇∪∩∅∖ℝℕℤℚℂ")
RELATIONS = set("≤≥≠≈≡∼∝<>=")
MARKS = set("✓✗□∎△∠∘‖⌈⌉⌊⌋⟨⟩…")


def bank_lines() -> list:
    """(problem id, text) for every worked_solution line and final answer in every course file and the original unit 3 file."""
    files = sorted(glob.glob(os.path.join(SHARED, "courses", "*", "problems.json"))) + [os.path.join(SHARED, "problems.json")]
    out = []
    for path in files:
        with open(path, encoding="utf-8") as handle:
            for problem in json.load(handle):
                for text in list(problem.get("worked_solution", [])) + [problem.get("final_answer", "")]:
                    if text:
                        out.append((problem["id"], text))
    return out


def walk(toks: list, counts: collections.Counter) -> None:
    for t in toks:
        key = t.kind if t.kind != "sqrt" else ("sqrt" if not t.index else f"root{t.index}")
        if t.kind != "char":
            counts[key] += 1
        if t.kind in ("sup", "sub", "group", "sqrt"):
            walk(t.kids, counts)
        elif t.kind == "frac":
            walk(t.kids[0], counts)
            walk(t.kids[1], counts)
        elif t.kind == "matrix":
            for row in t.rows:
                for cell in row:
                    walk(cell, counts)
        elif t.kind == "limits":
            walk(t.lower, counts)
            walk(t.upper, counts)


def inventory(lines: list, cap: float = 24.0, width: float = 900.0) -> dict:
    chars = collections.Counter()
    constructs = collections.Counter()      # lines that contain the construct
    construct_tokens = collections.Counter()  # how many of them
    classes = collections.Counter()
    longest = {}
    undrawable = collections.defaultdict(set)
    wrapped = 0
    fallback_lines = 0
    rows_hist = collections.Counter()
    max_rows = 0
    for pid, text in lines:
        chars.update(text)
        for ch in set(text):
            if not ink.can_draw(ch):
                undrawable[ch].add(pid)
            if ch in GREEK:
                classes["greek"] += 0
        toks = ink.tokenize(text)
        counts: collections.Counter = collections.Counter()
        walk(toks, counts)
        for key, n in counts.items():
            constructs[key] += 1
            construct_tokens[key] += n
            if key not in longest or len(text) > len(longest[key][1]):
                longest[key] = (pid, text)
        for name, group in (("greek", GREEK), ("arrow", ARROWS), ("logic", LOGIC), ("sets", SETS), ("relation", RELATIONS), ("mark", MARKS)):
            if any(ch in group for ch in text):
                classes[name] += 1
                if name not in longest or len(text) > len(longest[name][1]):
                    longest[name] = (pid, text)
        result = ink.write_rows(text, cap, width)
        n_rows = len(result["rows"])
        rows_hist[n_rows] += 1
        max_rows = max(max_rows, n_rows)
        if n_rows > 1:
            wrapped += 1
        if result["fallbacks"]:
            fallback_lines += 1
    return {
        "lines": len(lines), "problems": len({pid for pid, _ in lines}), "distinct_chars": len(chars),
        "characters": {c: n for c, n in sorted(chars.items(), key=lambda kv: -kv[1])},
        "undrawable": {c: sorted(ids)[:5] for c, ids in undrawable.items()},
        "construct_lines": dict(constructs), "construct_tokens": dict(construct_tokens), "class_lines": dict(classes),
        "longest": longest, "wrapped_lines": wrapped, "rows_histogram": dict(sorted(rows_hist.items())), "max_rows": max_rows,
        "fallback_lines": fallback_lines, "cap": cap, "width": width,
    }


def main() -> int:
    lines = bank_lines()
    for i, arg in enumerate(sys.argv):
        if arg == "--extra":
            with open(sys.argv[i + 1], encoding="utf-8") as handle:
                lines += [("extra", s) for s in json.load(handle)]
    result = inventory(lines)
    summary = {k: v for k, v in result.items() if k not in ("characters", "longest")}
    print(json.dumps(summary, ensure_ascii=False, indent=1))
    if "--json" in sys.argv:
        with open(sys.argv[sys.argv.index("--json") + 1], "w", encoding="utf-8") as handle:
            json.dump(result, handle, ensure_ascii=False, indent=1)
    return 1 if result["undrawable"] else 0


if __name__ == "__main__":
    sys.exit(main())
