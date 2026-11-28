#!/usr/bin/env python3
"""Pictures of the tutor's ink, one per construct in the inventory, so legibility can be judged by eye.

  python3 tools/handwriting/tutor_ink_gallery.py --out-dir /tmp/gallery            every construct class (needs ~1 minute)
  python3 tools/handwriting/tutor_ink_gallery.py --out-dir /tmp/gallery --only matrix,frac

Each picture is lines of real worked-solution text from the bank (the shortest long-enough example and the longest that fits), written
with the same layout, slant and smoothing the iPad uses (ios/PencilTutor/Core/TutorInkPlan.swift), in the tutor's teal. The iPad's own
renderer is PencilKit; this one is a plain antialiased line renderer (tools/handwriting/raster.py), so pen width and taper differ.
Standard library only.
"""
from __future__ import annotations

import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tutor_ink as ink  # noqa: E402
import tutor_ink_inventory as inv  # noqa: E402
from raster import Raster  # noqa: E402

TEAL = (0, 128, 128)
GREY = (150, 150, 150)
CAP = 24.0
WIDTH = 900.0
SLANT = 0.10
SCALE = 1.5          # output pixels per page point
LINE_GAP = 26.0


def smooth(points: list) -> list:
    if len(points) < 3:
        return points
    return [points[0]] + [((a[0] + 2 * b[0] + c[0]) / 4, (a[1] + 2 * b[1] + c[1]) / 4) for a, b, c in zip(points, points[1:], points[2:])] + [points[-1]]


def resample(poly: list, spacing: float = 2.6) -> list:
    import math
    if len(poly) < 2:
        return list(poly)
    out = [poly[0]]
    carry = 0.0
    for a, b in zip(poly, poly[1:]):
        seg = math.dist(a, b)
        if seg == 0:
            continue
        d = spacing - carry
        while d <= seg:
            f = d / seg
            out.append((a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f))
            d += spacing
        carry = seg - (d - spacing)
    if math.dist(out[-1], poly[-1]) > 0.4:
        out.append(poly[-1])
    return out


def pen_paths(result: dict, origin: tuple) -> list:
    """Page-point polylines with the tutor's slant, resampled and lightly smoothed (what the iPad turns into strokes)."""
    paths = []
    ox, oy = origin
    for path in ink.stroke_paths(result, (ox, oy)):
        slanted = [(x - (y - oy) * SLANT, y) for x, y in path]
        paths.append(smooth(resample(slanted)))
    return paths


def render(items: list, out_path: str, title: str) -> tuple:
    """items: (label, text). Returns (width, height) in pixels."""
    layouts = []
    y = 34.0
    for label, text in items:
        result = ink.write_rows(text, CAP, WIDTH, prefix="")
        top = y + result["first_asc"] + 18
        layouts.append((label, text, result, top))
        y = top + result["height"] + 40
    height = int((y + 16) * SCALE)
    width = int((WIDTH + 80) * SCALE)
    raster = Raster(width, height)
    label_paths = []
    ink_paths = []
    for label, text, result, top in layouts:
        label_result = ink.write_rows(label, 9.0, WIDTH, prefix="")
        for path in ink.stroke_paths(label_result, (24, top - result["first_asc"] - 14)):
            label_paths.append([(x * SCALE, yy * SCALE) for x, yy in path])
        for path in pen_paths(result, (40, top)):
            ink_paths.append([(x * SCALE, yy * SCALE) for x, yy in path])
    title_result = ink.write_rows(title, 11.0, WIDTH, prefix="")
    title_paths = [[(x * SCALE, yy * SCALE) for x, yy in p] for p in ink.stroke_paths(title_result, (24, 20))]
    raster.stroke(label_paths, 1.0, GREY)
    raster.stroke(title_paths, 1.2, (60, 60, 60))
    raster.stroke(ink_paths, 2.1, TEAL)
    raster.save(out_path)
    return width, height


def pick(lines: list, key_test, count: int = 2) -> list:
    """The shortest example of at least 18 characters and the longest example of at most 90, among the lines that pass key_test."""
    pool = sorted({text for _, text in lines if key_test(text)}, key=len)
    if not pool:
        return []
    short = next((t for t in pool if len(t) >= 18), pool[-1])
    long_ = [t for t in pool if len(t) <= 90][-1:] or [pool[-1]]
    out = [short] + [t for t in long_ if t != short]
    return out[:count]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--only", default="")
    args = parser.parse_args()
    os.makedirs(args.out_dir, exist_ok=True)
    lines = inv.bank_lines()

    def has_kind(kind):
        def test(text):
            counts = inv.collections.Counter()
            inv.walk(ink.tokenize(text), counts)
            return counts.get(kind, 0) > 0
        return test

    def has_any(chars):
        return lambda text: any(c in chars for c in text)

    groups = {
        "plain": ("plain equation", lambda t: all(ord(c) < 128 and c not in "^_/[" for c in t) and "=" in t),
        "powers": ("powers: x^2, e^(-3x)", has_kind("sup")),
        "subscripts": ("subscripts", has_kind("sub")),
        "fractions": ("a/b stacked fractions", has_kind("frac")),
        "roots": ("square roots", has_kind("sqrt")),
        "cuberoots": ("cube and fourth roots", lambda t: has_kind("root3")(t) or has_kind("root4")(t)),
        "matrices": ("matrices", has_kind("matrix")),
        "limits": ("sums with limits", has_kind("limits")),
        "greek": ("Greek", has_any(inv.GREEK)),
        "arrows": ("arrows", has_any(inv.ARROWS)),
        "logic": ("logic signs", has_any(inv.LOGIC)),
        "sets": ("sets", has_any(inv.SETS)),
        "marks": ("marks and brackets", has_any(inv.MARKS)),
        "parens": ("tall brackets", lambda t: has_kind("group")(t) and ("/" in t or "[" in t)),
    }
    only = [o for o in args.only.split(",") if o]
    made = []
    for key, (title, test) in groups.items():
        if only and key not in only:
            continue
        chosen = pick(lines, test, 2)
        if not chosen:
            continue
        items = [(f"{key} {i + 1}", text) for i, text in enumerate(chosen)]
        path = os.path.join(args.out_dir, f"tutor-ink-{key}.png")
        w, h = render(items, path, title)
        made.append((key, path, w, h))
        print(f"{key}: {w}x{h} {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
