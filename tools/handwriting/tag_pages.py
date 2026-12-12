#!/usr/bin/env python3
"""Draws what the iPad's correct request draws on a page picture: a blue numbered tag under each piece of one line's ink, and the faint line
numbers in the left margin. The pieces are found the way ios/PencilTutor/Core/InkTags.swift finds them, but from pixels (the synthetic
fixtures are pictures, not strokes): a run of columns with ink, cut where the gap between runs is wider than max(7 px, 20% of the line's height).

  python3 tools/handwriting/tag_pages.py --manifest server/eval/fixtures/courses-messy/manifest.json --out-dir /tmp/tagged [--only id,id]
  (also writes <id>.tags.json beside each picture: the tags in picture pixels)

Reads 8-bit non-interlaced PNGs (what the fixtures are). Standard library only.
"""
from __future__ import annotations

import argparse
import json
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tutor_ink as ink  # noqa: E402

GAP_SHARE = 0.2
MIN_GAP = 7
MAX_TAGS = 12
BLUE = (13, 84, 242)


def read_png(path: str):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, chunks = 8, []
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        chunks.append((data[pos + 4:pos + 8], data[pos + 8:pos + 8 + length]))
        pos += 12 + length
    header = next(c for t, c in chunks if t == b"IHDR")
    width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", header)
    assert depth == 8 and interlace == 0 and colour in (0, 2, 6), f"unsupported PNG (depth {depth}, colour {colour}, interlace {interlace})"
    channels = {0: 1, 2: 3, 6: 4}[colour]
    raw = zlib.decompress(b"".join(c for t, c in chunks if t == b"IDAT"))
    stride = width * channels
    rows, prev = [], bytearray(stride)
    i = 0
    for _ in range(height):
        kind = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - channels] if x >= channels else 0
            b = prev[x]
            c = prev[x - channels] if x >= channels else 0
            if kind == 1:
                line[x] = (line[x] + a) & 255
            elif kind == 2:
                line[x] = (line[x] + b) & 255
            elif kind == 3:
                line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pred) & 255
        rows.append(line)
        prev = line
    # to RGB
    rgb = []
    for line in rows:
        out = bytearray(width * 3)
        for x in range(width):
            if channels == 1:
                out[x * 3:x * 3 + 3] = bytes((line[x],) * 3)
            else:
                out[x * 3:x * 3 + 3] = line[x * channels:x * channels + 3]
        rgb.append(out)
    return width, height, rgb


def write_png(path: str, width: int, height: int, rgb: list) -> None:
    raw = b"".join(b"\x00" + bytes(row) for row in rgb)

    def chunk(tag: bytes, body: bytes) -> bytes:
        block = tag + body
        return struct.pack(">I", len(body)) + block + struct.pack(">I", zlib.crc32(block) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as handle:
        handle.write(png)


def ink_columns(rgb: list, box: dict, threshold: int = 150) -> list:
    """For each column of the line's box, whether it holds ink (a dark pixel)."""
    x0, y0, x1, y1 = int(box["x"]), int(box["y"]), int(box["x"] + box["w"]), int(box["y"] + box["h"])
    cols = []
    for x in range(x0, x1):
        dark = False
        for y in range(y0, y1):
            r, g, b = rgb[y][x * 3:x * 3 + 3]
            if (r + g + b) / 3 < threshold:
                dark = True
                break
        cols.append(dark)
    return cols


def tags_for_line(rgb: list, box: dict) -> list:
    """Pieces of the line, left to right: [{id, x, y, w, h}] in pixels. y and h are the ink's own extent within the piece."""
    x0, y0, y1 = int(box["x"]), int(box["y"]), int(box["y"] + box["h"])
    cols = ink_columns(rgb, box)
    gap = max(MIN_GAP, box["h"] * GAP_SHARE)
    runs, start, blank = [], None, 0
    for i, dark in enumerate(cols):
        if dark:
            if start is None:
                start = i
            blank = 0
            last = i
        elif start is not None:
            blank += 1
            if blank > gap:
                runs.append((start, last))
                start, blank = None, 0
    if start is not None:
        runs.append((start, last))
    while len(runs) > MAX_TAGS:
        spans = [(runs[k + 1][0] - runs[k][1], k) for k in range(len(runs) - 1)]
        _, k = min(spans)
        runs[k] = (runs[k][0], runs[k + 1][1])
        del runs[k + 1]
    out = []
    for n, (a, b) in enumerate(runs, 1):
        ys = [y for y in range(y0, y1) for x in range(x0 + a, x0 + b + 1) if sum(rgb[y][x * 3:x * 3 + 3]) / 3 < 150]
        top, bottom = (min(ys), max(ys)) if ys else (y0, y1)
        out.append({"id": n, "x": x0 + a, "y": top, "w": b - a + 1, "h": bottom - top + 1})
    return out


def disk(rgb, width, height, cx, cy, r, colour):
    for y in range(int(cy - r) - 1, int(cy + r) + 2):
        for x in range(int(cx - r) - 1, int(cx + r) + 2):
            if 0 <= x < width and 0 <= y < height and (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                rgb[y][x * 3:x * 3 + 3] = bytes(colour)


def line_px(rgb, width, height, a, b, colour, thickness=1.2):
    import math
    steps = max(1, int(math.dist(a, b)))
    for k in range(steps + 1):
        t = k / steps
        disk(rgb, width, height, a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, thickness, colour)


def digits(rgb, width, height, text: str, left: float, top: float, cap: float, colour, thickness=1.0):
    result = ink.write_rows(text, cap, 400)
    for path in ink.stroke_paths(result, (left, top + cap)):
        for a, b in zip(path, path[1:]):
            line_px(rgb, width, height, a, b, colour, thickness)


def draw_tags(rgb: list, width: int, height: int, tags: list, line_boxes: list) -> None:
    for i, lb in enumerate(line_boxes, 1):
        digits(rgb, width, height, str(i), 6, lb["y"] + lb["h"] / 2 - 8, 11, (150, 150, 150), 0.9)
    for tag in tags:
        cx = tag["x"] + tag["w"] / 2
        base = tag["y"] + tag["h"]
        line_px(rgb, width, height, (tag["x"], base + 3), (tag["x"] + tag["w"], base + 3), BLUE, 1.0)
        diameter = 17
        cy = base + 6 + diameter / 2 + (diameter * 0.95 if tag["id"] % 2 == 0 else 0)
        disk(rgb, width, height, cx, cy, diameter / 2, BLUE)
        digits(rgb, width, height, str(tag["id"]), cx - 3.2 * (len(str(tag["id"]))), cy - 5.5, 10, (255, 255, 255), 0.9)


def tag_page(png_path: str, line_boxes: list, flagged: int, out_png: str) -> list:
    """Tags the flagged line and writes the picture the correct request would carry: lines 1 to flagged only, so everything below the
    flagged line (and the room the tags need) is cut off, as PageSnapshotter.makeAimed leaves it out."""
    width, height, rgb = read_png(png_path)
    box = line_boxes[flagged - 1]["box"]
    tags = tags_for_line(rgb, box)
    # Nothing below the flagged line goes in the picture (the iPad leaves those strokes out): paint it with the paper's own colour.
    paper = bytes(rgb[4][(width - 12) * 3:(width - 12) * 3 + 3])
    for y in range(int(box["y"] + box["h"]) + 8, height):
        rgb[y] = bytearray(paper * width)
    draw_tags(rgb, width, height, tags, [lb["box"] for lb in line_boxes[:flagged]])
    keep = min(height, int(box["y"] + box["h"]) + 46)
    write_png(out_png, width, keep, rgb[:keep])
    return tags


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--only", default="")
    parser.add_argument("--annotations", default="", help="tag the pages listed in this annotations file, each at its own flagged_line (correct pages too)")
    args = parser.parse_args()
    manifest = json.load(open(args.manifest, encoding="utf-8"))
    entries = manifest if isinstance(manifest, list) else list(manifest.values())
    folder = os.path.dirname(os.path.abspath(args.manifest))
    os.makedirs(args.out_dir, exist_ok=True)
    only = [o for o in args.only.split(",") if o]
    flagged_by_id = {}
    if args.annotations:
        flagged_by_id = {a["id"]: a["flagged_line"] for a in json.load(open(args.annotations, encoding="utf-8"))["entries"]}
    for entry in entries:
        if only and entry["id"] not in only:
            continue
        if args.annotations and entry["id"] not in flagged_by_id:
            continue
        flagged = flagged_by_id.get(entry["id"]) or entry.get("wrong_line")
        if not flagged:
            continue
        out_png = os.path.join(args.out_dir, entry["id"] + ".png")
        tags = tag_page(os.path.join(folder, entry["file"]), entry["lines"], flagged, out_png)
        with open(os.path.join(args.out_dir, entry["id"] + ".tags.json"), "w", encoding="utf-8") as handle:
            json.dump({"id": entry["id"], "flagged_line": flagged, "tags": tags}, handle)
        print(entry["id"], "line", flagged, "tags", len(tags))
    return 0


if __name__ == "__main__":
    sys.exit(main())
