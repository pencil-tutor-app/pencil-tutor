#!/usr/bin/env python3
"""Builds shared/tutor-ink/glyphs.json: the single-stroke glyphs the tutor writes with, for the iPad and for the Python reference.

Source: the Hershey occidental set (tools/handwriting/data, licence in HERSHEY-LICENSE.txt) plus a few dozen symbols drawn here as
strokes because the font does not have them (a check mark, the logic signs, the floor and ceiling brackets, a few arrows). The
character table starts from ink_synth.CHAR_TO_GLYPH so the student-handwriting synthesizer and the tutor agree on every letter.

  python3 tools/handwriting/tutor_glyphs.py            rewrite shared/tutor-ink/glyphs.json
  python3 tools/handwriting/tutor_glyphs.py --check    exit 1 if the committed file is out of date

Coordinates are Hershey units: x to the right of the glyph's centre, y down, baseline at y = 9, capital height 21 (y from -12 to 9).
A glyph is {"w": [left, right], "s": [polyline, ...]}; a polyline is a list of [x, y]. Writing order is the order of the lists.
"""
from __future__ import annotations

import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import ink_synth  # noqa: E402

REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(REPO, "shared", "tutor-ink", "glyphs.json")

# --------------------------------------------------------------------------------------------------- the table
CODES: dict[str, int] = dict(ink_synth.CHAR_TO_GLYPH)
CODES.update({
    "#": 2275, "&": 2272, "@": 2273, "§": 2276, "^": 2247, "`": 2249, "↓": 2264, "∇": 2266, "∮": 2269, "∝": 2245, "∼": 2246,
    "⟨": 2227, "⟩": 2228, "‖": 2230, "≡": 2240, "∪": 2257, "∩": 2259, "⊂": 2256, "⊃": 2258, "∃": 2279, "√": 2255,
    "∑": 544, "∏": 542, "⋅": 2236, "∙": 2236, "″": 2217, "∕": 2220, "⁄": 2220,
    "Α": 527, "Β": 528, "Γ": 529, "Δ": 530, "Ε": 531, "Ζ": 532, "Η": 533, "Θ": 534, "Ι": 535, "Κ": 536, "Λ": 537, "Μ": 538, "Ν": 539,
    "Ξ": 540, "Ο": 541, "Π": 542, "Ρ": 543, "Σ": 544, "Τ": 545, "Υ": 546, "Φ": 547, "Χ": 548, "Ψ": 549, "Ω": 550,
    "ζ": 632, "η": 633, "ι": 635, "κ": 636, "ν": 639, "ξ": 640, "ο": 641, "υ": 646, "χ": 648, "ψ": 649,
})
ALIASES = {"‘": "'", "’": "'", "“": '"', "”": '"', "–": "-", "—": "-", "‐": "-", "‑": "-", "⟶": "→", "⟵": "←", "⟹": "⇒", "⟺": "⇔",
           "ς": "σ", "∣": "|", "∥": "‖", "∖": "\\", "⁎": "*", "∗": "*", "￼": "□"}
SUPERSCRIPTS = dict(zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱᵃᵇᶜᵈᵉᶠᵍʰʲᵏˡᵐᵒᵖʳˢᵗᵘᵛʷˣʸᶻᵀ", "0123456789+-=()niabcdefghjklmoprstuvwxyzT"))
SUBSCRIPTS = dict(zip("₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ", "0123456789+-=()aehijklmnoprstuvx"))
FRACTIONS = {"½": ("1", "2"), "⅓": ("1", "3"), "⅔": ("2", "3"), "¼": ("1", "4"), "¾": ("3", "4"), "⅕": ("1", "5"), "⅛": ("1", "8")}
ROOTS = {"√": "", "∛": "3", "∜": "4"}


def circle(cx: float, cy: float, r: float, n: int = 16) -> list:
    return [[round(cx + r * math.cos(2 * math.pi * k / n), 1), round(cy + r * math.sin(2 * math.pi * k / n), 1)] for k in range(n + 1)]


def hershey(code: int) -> dict:
    g = ink_synth.glyphs()[code]
    return {"w": [g["left"], g["right"]], "s": [[[x, y] for x, y in line] for line in g["lines"] if len(line) > 1]}


def moved(glyph: dict, dx: float = 0, dy: float = 0) -> list:
    return [[[round(x + dx, 1), round(y + dy, 1)] for x, y in line] for line in glyph["s"]]


def bounds(polys: list) -> tuple:
    xs = [p[0] for line in polys for p in line]
    ys = [p[1] for line in polys for p in line]
    return min(xs), max(xs), min(ys), max(ys)


def custom(half_width: float, *polys) -> dict:
    return {"w": [-half_width, half_width], "s": [[[round(x, 1), round(y, 1)] for x, y in line] for line in polys]}


def build() -> dict:
    out: dict[str, dict] = {ch: hershey(code) for ch, code in CODES.items()}

    # logic, marks and shapes
    out["✓"] = custom(10, [(-8, 0), (-3, 7), (8, -10)])
    out["✗"] = custom(8, [(-6, -9), (6, 7)], [(6, -9), (-6, 7)])
    out["¬"] = custom(9, [(-7, -1), (7, -1), (7, 6)])
    out["∧"] = custom(8, [(-7, 6), (0, -9), (7, 6)])
    out["∨"] = custom(8, [(-7, -9), (0, 6), (7, -9)])
    out["∀"] = custom(8, [(-7, -10), (0, 8), (7, -10)], [(-4, -2), (4, -2)])
    out["∅"] = {"w": [-9, 9], "s": [circle(0, -1, 6.5), [[-8, 7], [8, -9]]]}
    out["∠"] = custom(9, [(7, -9), (-8, 6), (8, 6)])
    out["∘"] = {"w": [-6, 6], "s": [circle(0, -1, 3.5, 12)]}
    out["△"] = custom(10, [(-8, 6), (0, -9), (8, 6), (-8, 6)])
    out["□"] = custom(9, [(-7, -9), (7, -9), (7, 6), (-7, 6), (-7, -9)])
    out["∎"] = custom(9, [(-7, -9), (7, -9), (7, 6), (-7, 6), (-7, -9)],
                      [(-5, -7), (5, -7), (5, -5), (-5, -5), (-5, -3), (5, -3), (5, -1), (-5, -1), (-5, 1), (5, 1), (5, 3), (-5, 3), (-5, 5), (5, 5)])
    out["⊢"] = custom(8, [(-6, -9), (-6, 7)], [(-6, -1), (7, -1)])
    out["⊥"] = custom(9, [(-8, 7), (8, 7)], [(0, 7), (0, -9)])
    out["⌈"] = custom(5, [(3, -10), (-3, -10), (-3, 8)])
    out["⌉"] = custom(5, [(-3, -10), (3, -10), (3, 8)])
    out["⌊"] = custom(5, [(-3, -10), (-3, 8), (3, 8)])
    out["⌋"] = custom(5, [(3, -10), (3, 8), (-3, 8)])
    out["\\"] = custom(7, [(-6, -10), (6, 9)])
    out["_"] = custom(9, [(-9, 10), (9, 10)])
    out["⊕"] = {"w": [-10, 10], "s": [circle(0, -1, 8), [[-8, -1], [8, -1]], [[0, -9], [0, 7]]]}
    out["⊗"] = {"w": [-10, 10], "s": [circle(0, -1, 8), [[-6, -7], [6, 5]], [[6, -7], [-6, 5]]]}
    # arrows
    out["⇒"] = custom(10, [(-9, -3), (3, -3)], [(-9, 3), (3, 3)], [(-1, -8), (9, 0), (-1, 8)])
    out["⇔"] = custom(11, [(-5, -3), (5, -3)], [(-5, 3), (5, 3)], [(1, -8), (10, 0), (1, 8)], [(-1, -8), (-10, 0), (-1, 8)])
    out["↔"] = custom(10, [(-9, 0), (9, 0)], [(-4, -5), (-9, 0), (-4, 5)], [(4, -5), (9, 0), (4, 5)])
    # dots
    dot = hershey(710)
    out["…"] = {"w": [-13, 13], "s": moved(dot, -9) + moved(dot, 0) + moved(dot, 9)}
    mid = hershey(2236)
    out["⋯"] = {"w": [-13, 13], "s": moved(mid, -9) + moved(mid, 0) + moved(mid, 9)}
    out["∴"] = {"w": [-8, 8], "s": moved(dot, 0, -11) + moved(dot, -6, 0) + moved(dot, 6, 0)}
    out["∵"] = {"w": [-8, 8], "s": moved(dot, 0, 0) + moved(dot, -6, -11) + moved(dot, 6, -11)}
    # built from other glyphs
    slash = [[-5, 8], [5, -9]]
    out["∉"] = {"w": out["∈"]["w"], "s": out["∈"]["s"] + [slash]}
    out["∤"] = {"w": [-6, 6], "s": hershey(2229)["s"] + [[[-5, 8], [5, -9]]]}
    for symbol, base in (("⊆", "⊂"), ("⊇", "⊃")):
        x0, x1, y0, y1 = bounds(out[base]["s"])
        out[symbol] = {"w": out[base]["w"], "s": out[base]["s"] + [[[x0, y1 + 3], [x1, y1 + 3]]]}
    hat = hershey(2247)
    out["ô"] = {"w": out["o"]["w"], "s": out["o"]["s"] + moved(hat, 0, -9)}
    # blackboard-bold capitals: the letter and a second stem beside its left edge
    for symbol, letter in (("ℝ", "R"), ("ℕ", "N"), ("ℤ", "Z"), ("ℚ", "Q"), ("ℂ", "C")):
        base = out[letter]
        x0, x1, y0, y1 = bounds(base["s"])
        if letter == "Z":
            extra = [[x0 + 1, y1 - 2.5], [x1 - 1, y1 - 2.5]]
        elif letter in ("C", "Q"):
            extra = [[x0 + 2.5, -7], [x0 + 2.5, 4]]
        else:
            extra = [[x0 + 3, y0 + 1], [x0 + 3, y1 - 1]]
        out[symbol] = {"w": base["w"], "s": base["s"] + [extra]}
    return out


def document() -> dict:
    glyphs = build()
    return {
        "version": 1,
        "about": "Hershey occidental single-stroke glyphs plus drawn symbols; see tools/handwriting/tutor_glyphs.py. Hershey licence: tools/handwriting/HERSHEY-LICENSE.txt",
        "cap_units": ink_synth.CAP_UNITS,
        "base_y": ink_synth.BASE_Y,
        "space_units": ink_synth.SPACE_UNITS,
        "superscripts": SUPERSCRIPTS,
        "subscripts": SUBSCRIPTS,
        "fractions": {k: list(v) for k, v in FRACTIONS.items()},
        "roots": ROOTS,
        "aliases": ALIASES,
        "glyphs": glyphs,
    }


def render(doc: dict) -> str:
    glyphs = doc["glyphs"]
    head = {k: v for k, v in doc.items() if k != "glyphs"}
    lines = ["{"]
    for key, value in head.items():
        lines.append(f"  {json.dumps(key)}: {json.dumps(value, ensure_ascii=False)},")
    lines.append('  "glyphs": {')
    items = list(glyphs.items())
    for i, (ch, glyph) in enumerate(items):
        comma = "," if i < len(items) - 1 else ""
        lines.append(f"    {json.dumps(ch, ensure_ascii=False)}: {json.dumps(glyph, ensure_ascii=False, separators=(',', ':'))}{comma}")
    lines.append("  }")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main() -> int:
    text = render(document())
    if "--check" in sys.argv:
        current = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if current != text:
            print("shared/tutor-ink/glyphs.json is out of date: run python3 tools/handwriting/tutor_glyphs.py", file=sys.stderr)
            return 1
        print("shared/tutor-ink/glyphs.json is up to date")
        return 0
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as handle:
        handle.write(text)
    print(f"wrote {OUT}: {len(json.loads(text)['glyphs'])} glyphs, {len(text)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
