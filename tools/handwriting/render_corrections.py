#!/usr/bin/env python3
"""Draws what the iPad would draw for each accepted correction of an eval run: a teal strike through the tagged ink and the replacement
written just above it, on the original (untagged) page picture, with the layout, lean and smoothing of the tutor's pen
(ios/PencilTutor/Session/TutorSession.swift writeCorrection, tools/handwriting/tutor_ink.py). The pictures are how the strike and the
replacement are checked by eye.

  python3 tools/handwriting/render_corrections.py --details run-details.json --manifest server/eval/fixtures/courses-messy/manifest.json --out-dir /tmp/drawn [--only id,...]
Standard library only.
"""
from __future__ import annotations

import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tag_pages as tp  # noqa: E402
import tutor_ink as ink  # noqa: E402

TEAL = (0, 128, 128)
TUTOR_CAP = 24.0


def draw_correction(rgb, width, height, tags, chosen, line_box, previous_bottom, replacement):
    boxes = [t for t in tags if t["id"] in chosen]
    for t in boxes:
        left, right = t["x"] - 6, t["x"] + t["w"] + 6
        mid, h = t["y"] + t["h"] / 2, t["h"]
        tp.line_px(rgb, width, height, (left, mid + h * 0.08), (right, mid - h * 0.08), TEAL, 1.5)
    top = min(t["y"] for t in boxes)
    left = min(t["x"] for t in boxes)
    free = top - previous_bottom if previous_bottom is not None else 60
    cap = min(TUTOR_CAP, max(16.0, free * 0.85))
    result = ink.write_rows(replacement, cap, max(240, width - 48 - left))
    for path in ink.pen_paths(result, (left, top - 4)):
        for a, b in zip(path, path[1:]):
            tp.line_px(rgb, width, height, a, b, TEAL, 1.4)
    return cap


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--details", required=True)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--only", default="")
    args = parser.parse_args()
    manifest = json.load(open(args.manifest, encoding="utf-8"))
    entries = manifest if isinstance(manifest, list) else list(manifest.values())
    by_id = {e["id"]: e for e in entries}
    folder = os.path.dirname(os.path.abspath(args.manifest))
    os.makedirs(args.out_dir, exist_ok=True)
    only = [o for o in args.only.split(",") if o]
    made = 0
    for d in json.load(open(args.details, encoding="utf-8"))["details"]:
        if d["result"] != "applied" or (only and d["id"] not in only):
            continue
        e = by_id[d["id"]]
        width, height, rgb = tp.read_png(os.path.join(folder, e["file"]))
        line_box = e["lines"][d["flagged_line"] - 1]["box"]
        tags = tp.tags_for_line(rgb, line_box)
        above = [lb["box"] for lb in e["lines"][:d["flagged_line"] - 1]]
        previous_bottom = max((b["y"] + b["h"] for b in above), default=None)
        cap = draw_correction(rgb, width, height, tags, d["final_tags"], line_box, previous_bottom, d["final_replacement"])
        path = os.path.join(args.out_dir, d["id"] + ".png")
        tp.write_png(path, width, height, rgb)
        made += 1
        print(d["id"], "tags", d["final_tags"], "cap", round(cap, 1), path)
    print(made, "pictures")
    return 0


if __name__ == "__main__":
    sys.exit(main())
