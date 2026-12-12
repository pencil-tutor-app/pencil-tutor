"""A tiny pen-stroke rasterizer: polylines in, an antialiased PNG out. Standard library only.

Used to look at glyphs and at the tutor's ink without a graphics library (tools/handwriting/tutor_glyphs.py,
tutor_ink_gallery.py). Each polyline is drawn as a chain of round dots on a supersampled grid, then averaged down.
"""
from __future__ import annotations

import math
import struct
import zlib

SUPER = 3


class Raster:
    def __init__(self, width: int, height: int, background=(255, 255, 255)):
        self.w, self.h = width, height
        self.sw, self.sh = width * SUPER, height * SUPER
        self.bg = background
        # coverage per colour layer: a list of (colour, bytearray) painted in order
        self.layers: list = []

    def stroke(self, polylines, width: float, colour=(0, 0, 0)):
        """polylines: list of list of (x, y) in output pixels. Paints one colour layer."""
        cover = bytearray(self.sw * self.sh)
        radius = max(0.5, width * SUPER / 2.0)
        r = int(math.ceil(radius))
        disk = [(dx, dy) for dy in range(-r, r + 1) for dx in range(-r, r + 1) if dx * dx + dy * dy <= radius * radius]
        for poly in polylines:
            pts = [(x * SUPER, y * SUPER) for x, y in poly]
            if len(pts) == 1:
                pts = pts * 2
            for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
                length = math.hypot(x1 - x0, y1 - y0)
                steps = max(1, int(length / max(0.6, radius * 0.5)))
                for k in range(steps + 1):
                    t = k / steps
                    cx, cy = int(round(x0 + (x1 - x0) * t)), int(round(y0 + (y1 - y0) * t))
                    for dx, dy in disk:
                        px, py = cx + dx, cy + dy
                        if 0 <= px < self.sw and 0 <= py < self.sh:
                            cover[py * self.sw + px] = 255
        self.layers.append((colour, cover))

    def rows(self):
        n = SUPER * SUPER
        for y in range(self.h):
            row = bytearray()
            for x in range(self.w):
                r, g, b = self.bg
                for colour, cover in self.layers:
                    hits = 0
                    for sy in range(SUPER):
                        base = (y * SUPER + sy) * self.sw + x * SUPER
                        hits += sum(1 for v in cover[base:base + SUPER] if v)
                    if hits:
                        a = hits / n
                        r = r + (colour[0] - r) * a
                        g = g + (colour[1] - g) * a
                        b = b + (colour[2] - b) * a
                row.extend((int(r + 0.5), int(g + 0.5), int(b + 0.5)))
            yield bytes(row)

    def save(self, path: str):
        raw = b"".join(b"\x00" + row for row in self.rows())

        def chunk(tag: bytes, data: bytes) -> bytes:
            body = tag + data
            return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

        png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
        with open(path, "wb") as handle:
            handle.write(png)
