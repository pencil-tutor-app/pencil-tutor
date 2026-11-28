"""The tutor's ink, as a reference the iPad code is ported from: math text in, single-stroke pen paths out.

What the tutor writes on the page (a step of a worked solution, the right term above a struck one) is laid out here exactly as
ios/PencilTutor/Core/TutorInkLayout.swift lays it out; tools/handwriting/tutor_ink_goldens.json holds numbers from this file that the
Swift unit tests must reproduce. Glyphs come from shared/tutor-ink/glyphs.json (tools/handwriting/tutor_glyphs.py).

Pipeline: text -> token tree (powers, subscripts, roots, a/b fractions, matrices, big-operator limits) -> boxes of polylines -> rows
(wrapped at spaces to a width) -> page-point polylines. No handwriting noise: the tutor's ink is neat. Standard library only.

A character with no glyph is drawn as a small open box and listed in the result's "fallbacks"; nothing is dropped and nothing throws.
"""
from __future__ import annotations

import json
import math
import os
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
GLYPH_FILE = os.path.join(HERE, "..", "..", "shared", "tutor-ink", "glyphs.json")
_DOC: dict | None = None


def doc() -> dict:
    global _DOC
    if _DOC is None:
        with open(GLYPH_FILE, encoding="utf-8") as handle:
            _DOC = json.load(handle)
    return _DOC


def glyph_for(ch: str) -> dict | None:
    d = doc()
    g = d["glyphs"].get(ch)
    if g is None and ch in d["aliases"]:
        g = d["glyphs"].get(d["aliases"][ch])
    return g


def can_draw(ch: str) -> bool:
    """True when the tutor can write this character as a glyph or through a construct (a space, a script or a root sign)."""
    d = doc()
    return (ch.isspace() or glyph_for(ch) is not None or ch in d["superscripts"] or ch in d["subscripts"]
            or ch in d["fractions"] or ch in d["roots"])


Poly = list


@dataclass
class Box:
    """Units in writing order; a unit is one glyph (or bar, radical, bracket) made of polylines. y is up-negative, baseline 0."""
    units: list = field(default_factory=list)
    w: float = 0.0

    def extent(self):
        pts = [p for unit in self.units for poly in unit for p in poly]
        if not pts:
            return 0.0, 0.0, 0.0, 0.0
        return min(p[0] for p in pts), max(p[0] for p in pts), -min(p[1] for p in pts), max(p[1] for p in pts)

    @property
    def asc(self) -> float:
        return max(self.extent()[2], 0.0)

    @property
    def desc(self) -> float:
        return max(self.extent()[3], 0.0)

    def shifted(self, dx: float, dy: float) -> "Box":
        return Box([[[(x + dx, y + dy) for x, y in poly] for poly in unit] for unit in self.units], self.w)


@dataclass
class Tok:
    kind: str                       # char | sup | sub | group | sqrt | matrix | frac | limits
    ch: str = ""
    kids: list = field(default_factory=list)
    paren: bool = False
    rows: list = field(default_factory=list)
    aug: int = -1
    index: str = ""                 # sqrt: "" square root, "3" cube root, "4" fourth root
    lower: list = field(default_factory=list)   # limits
    upper: list = field(default_factory=list)


BIG_OPERATORS = "Σ∑∏"


def _match(text: str, start: int, open_ch: str, close_ch: str) -> int:
    depth = 0
    for i in range(start, len(text)):
        if text[i] == open_ch:
            depth += 1
        elif text[i] == close_ch:
            depth -= 1
            if depth == 0:
                return i
    return -1


def _script_end(text: str, i: int) -> int:
    """After a ^ or _ at i-1: one signed number (digits with an optional decimal part) or one letter. Returns the end index or i if none."""
    j = i
    if j < len(text) and text[j] in "-−":
        j += 1
    if j < len(text) and text[j].isascii() and text[j].isdigit():
        while j < len(text) and text[j].isascii() and (text[j].isdigit() or (text[j] == "." and j + 1 < len(text) and text[j + 1].isdigit())):
            j += 1
        return j
    if j < len(text) and text[j].isalpha():
        return j + 1
    return i


def tokenize(text: str, in_script: bool = False) -> list:
    d = doc()
    out: list = []
    i = 0
    while i < len(text):
        c = text[i]
        if c in d["superscripts"] or c in d["subscripts"]:
            table = d["superscripts"] if c in d["superscripts"] else d["subscripts"]
            j = i
            chars = []
            while j < len(text) and text[j] in table:
                chars.append(table[text[j]])
                j += 1
            out.append(Tok("sup" if table is d["superscripts"] else "sub", kids=[Tok("char", ch=x) for x in chars]))
            i = j
        elif c in "^_" and i + 1 < len(text):
            kind = "sup" if c == "^" else "sub"
            nxt = text[i + 1]
            if nxt in "{(":
                close = "}" if nxt == "{" else ")"
                end = _match(text, i + 1, nxt, close)
                if end < 0:
                    out.append(Tok("char", ch=c))
                    i += 1
                    continue
                out.append(Tok(kind, kids=tokenize(text[i + 2:end], True)))
                i = end + 1
            else:
                end = _script_end(text, i + 1)
                if end == i + 1:
                    out.append(Tok("char", ch=c))
                    i += 1
                else:
                    out.append(Tok(kind, kids=tokenize(text[i + 1:end], True)))
                    i = end
        elif c in d["roots"]:
            index = d["roots"][c]
            if i + 1 < len(text) and text[i + 1] == "(":
                end = _match(text, i + 1, "(", ")")
                if end > 0:
                    out.append(Tok("sqrt", kids=tokenize(text[i + 2:end], True), index=index))
                    i = end + 1
                    continue
            j = i + 1
            while j < len(text) and (text[j].isalnum() or text[j] in d["superscripts"] or text[j] == "."):
                j += 1
            if j > i + 1:
                out.append(Tok("sqrt", kids=tokenize(text[i + 1:j], True), index=index))
                i = j
            else:
                out.append(Tok("char", ch=c))
                i += 1
        elif c in d["fractions"]:
            num, den = d["fractions"][c]
            out.append(Tok("frac", kids=[[Tok("char", ch=num)], [Tok("char", ch=den)]]))
            i += 1
        elif c == "[":
            end = _match(text, i, "[", "]")
            inner = text[i + 1:end] if end > 0 else ""
            if end > 0 and ";" in inner and "[" not in inner:
                rows, aug = [], -1
                for raw_row in inner.split(";"):
                    if "|" in raw_row:
                        left, right = raw_row.split("|", 1)
                        aug = len(left.split())
                        parts = left.split() + right.split()
                    else:
                        parts = raw_row.split()
                    if parts:
                        rows.append([tokenize(part, True) for part in parts])
                if rows:
                    out.append(Tok("matrix", rows=rows, aug=aug))
                    i = end + 1
                    continue
            out.append(Tok("char", ch="["))
            i += 1
        elif c == "(":
            end = _match(text, i, "(", ")")
            if end < 0:
                out.append(Tok("char", ch="("))
                i += 1
            else:
                out.append(Tok("group", kids=tokenize(text[i + 1:end], in_script), paren=True))
                i = end + 1
        else:
            out.append(Tok("char", ch=" " if c.isspace() else c))
            i += 1
    out = _limits(out)
    return out if in_script else _fractions(out)


def _limits(toks: list) -> list:
    """Σ_{k=1}^{20}: the bounds go above and below the operator."""
    out: list = []
    i = 0
    while i < len(toks):
        t = toks[i]
        if t.kind == "char" and t.ch in BIG_OPERATORS and i + 1 < len(toks) and toks[i + 1].kind in ("sub", "sup"):
            lower: list = []
            upper: list = []
            j = i + 1
            while j < len(toks) and toks[j].kind in ("sub", "sup") and len(toks[j].kids) > 0:
                if toks[j].kind == "sub" and not lower:
                    lower = toks[j].kids
                elif toks[j].kind == "sup" and not upper:
                    upper = toks[j].kids
                else:
                    break
                j += 1
            out.append(Tok("limits", ch=t.ch, lower=lower, upper=upper))
            i = j
            continue
        out.append(t)
        i += 1
    return out


PRODUCT_NEIGHBOURS = ("group", "frac", "matrix", "limits")


def _is_atom(t: Tok) -> bool:
    return t.kind in ("char", "sup", "sub", "sqrt") and (t.kind != "char" or t.ch.isalnum() or t.ch == ".")


def _fractions(toks: list) -> list:
    """a/b becomes a stacked fraction when both sides are a bracketed group or a plain alphanumeric run."""
    out: list = []
    i = 0
    while i < len(toks):
        t = toks[i]
        if t.kind == "char" and t.ch == "/" and out and i + 1 < len(toks):
            num = None
            popped: list = []
            if out[-1].kind == "group" and out[-1].paren and not (len(out) >= 2 and _is_atom(out[-2]) and out[-2].kind == "char"):
                group = out.pop()
                popped = [group]
                num = group.kids
            elif _is_atom(out[-1]):
                run: list = []
                while out and _is_atom(out[-1]):
                    run.insert(0, out.pop())
                popped = list(run)
                num = run
            # a numerator that is only the last factor of a product (m(m + 1)(m + 2)/3) is not stacked: the bar would claim less than was meant
            if num is not None and out and out[-1].kind in PRODUCT_NEIGHBOURS:
                out.extend(popped)
                num = None
                popped = []
            den = None
            j = i + 1
            if num is not None:
                if toks[j].kind == "group" and toks[j].paren:
                    den = toks[j].kids
                    j += 1
                elif _is_atom(toks[j]):
                    run = []
                    while j < len(toks) and _is_atom(toks[j]):
                        run.append(toks[j])
                        j += 1
                    den = run
                # and a denominator that is only the first factor of a product (a/(b + c)d) is not stacked either
                if den is not None and j < len(toks) and (_is_atom(toks[j]) or toks[j].kind in PRODUCT_NEIGHBOURS):
                    den = None
            if num is not None and den is not None:
                out.append(Tok("frac", kids=[num, den]))
                i = j
                continue
            out.extend(popped)
        out.append(t)
        i += 1
    return out


# ------------------------------------------------------------------------------------------------------------ layout
class Layout:
    def __init__(self, cap_pt: float):
        d = doc()
        self.cap = cap_pt
        self.s = cap_pt / d["cap_units"]
        self.base_y = d["base_y"]
        self.space = d["space_units"]
        self.fallbacks: list = []

    def glyph_box(self, ch: str, s: float) -> Box:
        if ch == " ":
            return Box([], self.space * s)
        g = glyph_for(ch)
        if g is None:
            self.fallbacks.append("glyph_missing")
            w = 10 * s
            return Box([[[(1.5 * s, -12 * s), (w - 1.5 * s, -12 * s), (w - 1.5 * s, 0.0), (1.5 * s, 0.0), (1.5 * s, -12 * s)]]], w + 3 * s)
        left, right = g["w"]
        polys = [[((x - left) * s, (y - self.base_y) * s) for x, y in line] for line in g["s"] if len(line) > 1]
        return Box([polys] if polys else [], (right - left) * s)

    def row(self, toks: list, size: float = 1.0) -> Box:
        box = Box([], 0.0)
        x = 0.0
        for t in toks:
            piece = self.token(t, size)
            box.units.extend(piece.shifted(x, 0.0).units)
            x += piece.w
        box.w = x
        return box

    def token(self, t: Tok, size: float) -> Box:
        s = self.s * size
        if t.kind == "char":
            return self.glyph_box(t.ch, s)
        if t.kind == "sup":
            return _raise(self.row(t.kids, size * 0.62), 0.5, -0.62 * self.cap * size)
        if t.kind == "sub":
            return _raise(self.row(t.kids, size * 0.62), 0.5, 0.22 * self.cap * size)
        if t.kind == "group":
            return self.parens(self.row(t.kids, size), size)
        if t.kind == "frac":
            return self.frac(t, size)
        if t.kind == "sqrt":
            return self.sqrt(t, size)
        if t.kind == "matrix":
            return self.matrix(t, size)
        if t.kind == "limits":
            return self.limits(t, size)
        self.fallbacks.append("unknown_token")
        return Box([], 0.0)

    def parens(self, inner: Box, size: float) -> Box:
        s = self.s * size
        tall = inner.asc + inner.desc > 1.45 * self.cap * size
        if not tall:
            left = self.glyph_box("(", s)
            right = self.glyph_box(")", s)
            box = Box(list(left.units), left.w)
            box.units.extend(inner.shifted(left.w, 0.0).units)
            box.units.extend(right.shifted(left.w + inner.w, 0.0).units)
            box.w = left.w + inner.w + right.w
            return box
        top, bottom = -(inner.asc + 3), inner.desc + 3
        height = bottom - top
        pad = 5.5 * size
        bulge = height * 0.06
        left_p = [(pad - bulge * math.sin(math.pi * k / 10), top + height * k / 10) for k in range(11)]
        right_p = [(pad * 3 + inner.w + bulge * math.sin(math.pi * k / 10), top + height * k / 10) for k in range(11)]
        box = Box([[left_p]], 0.0)
        box.units.extend(inner.shifted(pad * 2, 0.0).units)
        box.units.append([right_p])
        box.w = inner.w + pad * 4
        return box

    def frac(self, t: Tok, size: float) -> Box:
        fs = size * 0.82
        num = self.row(t.kids[0], fs)
        den = self.row(t.kids[1], fs)
        width = max(num.w, den.w) + 8 * self.s * size
        axis = 0.36 * self.cap * size
        gap = 4.0 * size
        box = Box([], width)
        box.units.extend(num.shifted((width - num.w) / 2, -(axis + gap + num.desc)).units)
        box.units.append([[(2.0, -axis), (width - 2.0, -axis)]])
        box.units.extend(den.shifted((width - den.w) / 2, -axis + gap + den.asc).units)
        return box

    def sqrt(self, t: Tok, size: float) -> Box:
        inner = self.row(t.kids, size)
        top = -(max(inner.asc, 0.8 * self.cap * size) + 4)
        bottom = max(inner.desc, 0.0) + 2
        k = size * (self.cap / 26)
        width_sign = 14.0 * k
        index_w = 0.0
        index_units: list = []
        if t.index:
            index = self.row([Tok("char", ch=c) for c in t.index], size * 0.5)
            index_w = index.w
            index_units = index.shifted(0.0, -0.42 * self.cap * size).units
        bar = [(index_w, -0.30 * self.cap * size), (index_w + 3.2 * k, -0.38 * self.cap * size), (index_w + 9.7 * k, bottom),
               (index_w + width_sign, top), (index_w + width_sign + inner.w + 4, top)]
        box = Box(list(index_units) + [[bar]], 0.0)
        box.units.extend(inner.shifted(index_w + width_sign + 2, 0.0).units)
        box.w = index_w + width_sign + inner.w + 6
        return box

    def matrix(self, t: Tok, size: float) -> Box:
        cells = [[self.row(cell, size) for cell in row] for row in t.rows]
        columns = max(len(r) for r in cells)
        col_w = [max((r[c].w for r in cells if c < len(r)), default=0.0) for c in range(columns)]
        gap = 16.0 * size
        pitch = 1.65 * self.cap * size
        rows = len(cells)
        height = pitch * (rows - 1) + self.cap * size
        axis = 0.36 * self.cap * size
        top = -axis - height / 2 - 4
        bottom = -axis + height / 2 + 4
        left_pad = 10.0
        box = Box([], 0.0)
        box.units.append([[(left_pad - 1, top), (2, top), (2, bottom), (left_pad - 1, bottom)]])
        x_cols, x = [], left_pad + 6
        for c in range(columns):
            x_cols.append(x)
            x += col_w[c] + gap
        for r, row in enumerate(cells):
            baseline = (-axis - height / 2) + self.cap * size + r * pitch
            for c, cell in enumerate(row):
                box.units.extend(cell.shifted(x_cols[c] + (col_w[c] - cell.w) / 2, baseline).units)
        right_x = x - gap + 10
        if 1 <= t.aug < columns:
            bar_x = x_cols[t.aug] - gap / 2
            box.units.append([[(bar_x, top + 2), (bar_x, bottom - 2)]])
        box.units.append([[(right_x - 9, top), (right_x, top), (right_x, bottom), (right_x - 9, bottom)]])
        box.w = right_x + 6
        return box

    def limits(self, t: Tok, size: float) -> Box:
        op = self.glyph_box(t.ch, self.s * size * 1.25)
        lower = self.row(t.lower, size * 0.6)
        upper = self.row(t.upper, size * 0.6)
        width = max(op.w, lower.w, upper.w) + 2.0
        axis = 0.36 * self.cap * size
        box = Box([], width)
        box.units.extend(op.shifted((width - op.w) / 2, 0.0).units)
        if t.upper:
            box.units.extend(upper.shifted((width - upper.w) / 2, -(op.asc + 3 + upper.desc)).units)
        if t.lower:
            box.units.extend(lower.shifted((width - lower.w) / 2, op.desc + 3 + lower.asc).units)
        return box


def _raise(inner: Box, dx: float, dy: float) -> Box:
    moved = inner.shifted(dx, dy)
    moved.w = inner.w + dx + 1.0
    return moved


# ------------------------------------------------------------------------------------------------------------- rows
@dataclass
class Row:
    box: Box
    baseline: float          # y of this row's baseline, from the first row's baseline (0)
    x: float                 # indent of this row


def words_of(toks: list) -> list:
    """Top-level tokens cut at spaces; a space belongs to the end of the word before it."""
    words: list = []
    current: list = []
    for t in toks:
        current.append(t)
        if t.kind == "char" and t.ch == " ":
            words.append(current)
            current = []
    if current:
        words.append(current)
    return words


def write_rows(text: str, cap_pt: float, max_width: float, prefix: str = "") -> dict:
    """Lays a step out as rows no wider than max_width (wrapped between words, never inside one). A prefix such as "1." is
    written small before the first row and the other rows are indented past it. Returns {"rows", "fallbacks", "width", "height"}."""
    layout = Layout(cap_pt)
    indent = 0.0
    prefix_box = None
    if prefix:
        prefix_box = layout.row(tokenize(prefix), 0.8)
        indent = prefix_box.w + layout.space * layout.s * 0.9
    toks = tokenize(text)
    rows_boxes: list = []
    line_toks: list = []
    line_w = 0.0
    avail = max(max_width - indent, cap_pt * 4)
    measure = Layout(cap_pt)     # measuring a word must not count its missing glyphs twice
    for word in words_of(toks):
        probe = measure.row(word)
        if line_toks and line_w + probe.w > avail + 0.001:
            rows_boxes.append(layout.row(line_toks))
            line_toks, line_w = [], 0.0
        line_toks.extend(word)
        line_w += probe.w
    if line_toks or not rows_boxes:
        rows_boxes.append(layout.row(line_toks))
    # trailing spaces are not ink; drop them from the measured width
    rows: list = []
    baseline = 0.0
    previous: Row | None = None
    for index, box in enumerate(rows_boxes):
        if previous is not None:
            baseline = previous.baseline + max(1.55 * cap_pt, previous.box.desc + box.asc + 0.45 * cap_pt)
        row = Row(box=box, baseline=baseline, x=indent)
        rows.append(row)
        previous = row
    if prefix_box is not None:
        rows[0].box = Box(list(prefix_box.units) + rows[0].box.shifted(indent, 0.0).units, indent + rows[0].box.w)
        rows[0].x = 0.0
        for later in rows[1:]:
            later.x = indent
    width = max(r.x + r.box.w for r in rows)
    last = rows[-1]
    height = last.baseline + last.box.desc
    return {"rows": rows, "fallbacks": layout.fallbacks, "width": width, "height": height,
            "first_asc": rows[0].box.asc}


def write_rows_fitting(text: str, cap_pt: float, max_width: float, prefix: str = "", min_cap: float = 16.0) -> tuple:
    """write_rows, made smaller when a row that cannot be broken (a wide matrix) is wider than max_width: the whole step is scaled down in
    proportion, never below min_cap. Returns (result, cap used). A step that is still wider at min_cap is left as it is (it overflows)."""
    cap = cap_pt
    result = write_rows(text, cap, max_width, prefix)
    for _ in range(6):
        if result["width"] <= max_width + 0.5 or cap <= min_cap:
            break
        cap = max(min_cap, cap * max_width / result["width"] * 0.995)
        result = write_rows(text, cap, max_width, prefix)
    return result, cap


def stroke_paths(result: dict, origin: tuple, slant: float = 0.0) -> list:
    """The polylines of a laid-out step in page points, in writing order. origin is the left end of the first baseline. slant leans the
    writing to the right: each point moves right by slant times its height above its own row's baseline."""
    ox, oy = origin
    paths = []
    for row in result["rows"]:
        for unit in row.box.units:
            for poly in unit:
                paths.append([(ox + row.x + x - y * slant, oy + row.baseline + y) for x, y in poly])
    return paths


PEN_SLANT = 0.10
PEN_SPACING = 2.6


def resample(poly: list, spacing: float = PEN_SPACING) -> list:
    """Points every `spacing` along the path (and its end), the way the iPad turns a polyline into pen samples."""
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


def smooth(points: list) -> list:
    """One three-point average pass, ends fixed: rounds the Hershey corners a little."""
    if len(points) < 3:
        return list(points)
    return [points[0]] + [((a[0] + 2 * b[0] + c[0]) / 4, (a[1] + 2 * b[1] + c[1]) / 4) for a, b, c in zip(points, points[1:], points[2:])] + [points[-1]]


def pen_paths(result: dict, origin: tuple, slant: float = PEN_SLANT) -> list:
    """What the iPad writes: the step's polylines leaned, resampled and lightly smoothed."""
    return [smooth(resample(path)) for path in stroke_paths(result, origin, slant)]
