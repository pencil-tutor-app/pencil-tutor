import CoreGraphics
import Foundation

/// Lays maths text out as pen paths: powers, subscripts, roots, stacked `a/b` fractions, matrices and operator limits, wrapped between
/// words to a width. A port of `tools/handwriting/tutor_ink.py` (the reference); `tutor-ink-goldens.json` holds numbers from the Python
/// the unit tests must reproduce, so the two cannot drift apart unseen. Pure arithmetic with no UIKit.
///
/// What it reads is what `MathMarkup` reads (`^` and `_` with a group or one signed number or letter, Unicode scripts, `√` `∛` `∜`,
/// `[1 2; 3 4]`) plus `a/b` stacked into a fraction when both sides are a bracketed group or a plain run of letters and digits, and
/// not when only the last factor of a product would sit over the bar (`m(m + 1)(m + 2)/3`). A character with no glyph is drawn as a small
/// open box and listed in `fallbacks` as `glyph_missing`; nothing is dropped and nothing throws.
indirect enum InkToken: Equatable {
    case char(Character)
    case sup([InkToken])
    case sub([InkToken])
    case group([InkToken])
    case sqrt([InkToken], index: String)
    case matrix(rows: [[[InkToken]]], augmentedAt: Int)
    case frac([InkToken], [InkToken])
    case limits(symbol: Character, lower: [InkToken], upper: [InkToken])
}

/// Glyph units in writing order (a unit is one glyph, bar, radical or bracket made of polylines) and the advance width. y is up-negative
/// with the baseline at 0.
struct InkBox {
    var units: [[[CGPoint]]] = []
    var width: Double = 0

    private var points: [CGPoint] { units.flatMap { $0.flatMap { $0 } } }

    /// How far the ink rises above the baseline (never negative).
    var ascent: Double { max(-(points.map { Double($0.y) }.min() ?? 0), 0) }
    /// How far the ink drops below the baseline (never negative).
    var descent: Double { max(points.map { Double($0.y) }.max() ?? 0, 0) }

    func shifted(dx: Double, dy: Double) -> InkBox {
        InkBox(units: units.map { unit in unit.map { poly in poly.map { CGPoint(x: Double($0.x) + dx, y: Double($0.y) + dy) } } }, width: width)
    }
}

struct InkRow {
    var box: InkBox
    /// The baseline of this row below the first row's baseline.
    var baseline: Double
    /// The indent of this row.
    var x: Double
}

struct InkRows {
    var rows: [InkRow]
    var fallbacks: [String]
    var width: Double
    var height: Double
    /// How far the first row's ink rises above its baseline.
    var firstAscent: Double
}

enum TutorInkLayout {
    // MARK: - Tokens

    private static let bigOperators: Set<Character> = ["Σ", "∑", "∏"]
    private static let productNeighbours: (InkToken) -> Bool = { token in
        switch token {
        case .group, .frac, .matrix, .limits: return true
        default: return false
        }
    }

    static func tokenize(_ text: String, table: TutorGlyphTable, inScript: Bool = false) -> [InkToken] {
        tokenize(text.unicodeScalars.map { Character($0) }, table: table, inScript: inScript)
    }

    private static func matching(_ text: [Character], from start: Int, open: Character, close: Character) -> Int {
        var depth = 0
        var index = start
        while index < text.count {
            if text[index] == open { depth += 1 } else if text[index] == close {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return -1
    }

    /// After a `^` or `_`: one signed number (digits with an optional decimal part) or one letter. Returns `start` when there is none.
    private static func scriptEnd(_ text: [Character], _ start: Int) -> Int {
        var j = start
        if j < text.count, text[j] == "-" || text[j] == "−" { j += 1 }
        if j < text.count, text[j].isASCII, text[j].isNumber {
            while j < text.count, text[j].isASCII,
                  text[j].isNumber || (text[j] == "." && j + 1 < text.count && text[j + 1].isASCII && text[j + 1].isNumber) {
                j += 1
            }
            return j
        }
        if j < text.count, text[j].isLetter { return j + 1 }
        return start
    }

    private static func tokenize(_ text: [Character], table: TutorGlyphTable, inScript: Bool) -> [InkToken] {
        var out: [InkToken] = []
        var i = 0
        func slice(_ from: Int, _ to: Int) -> [Character] { from < to ? Array(text[from..<to]) : [] }
        while i < text.count {
            let c = text[i]
            if table.superscripts[c] != nil || table.subscripts[c] != nil {
                let raised = table.superscripts[c] != nil
                var j = i
                var kids: [InkToken] = []
                while j < text.count, let mapped = raised ? table.superscripts[text[j]] : table.subscripts[text[j]] {
                    kids.append(.char(mapped))
                    j += 1
                }
                out.append(raised ? .sup(kids) : .sub(kids))
                i = j
            } else if (c == "^" || c == "_") && i + 1 < text.count {
                let raised = c == "^"
                let next = text[i + 1]
                if next == "{" || next == "(" {
                    let end = matching(text, from: i + 1, open: next, close: next == "{" ? "}" : ")")
                    if end < 0 {
                        out.append(.char(c))
                        i += 1
                        continue
                    }
                    let kids = tokenize(slice(i + 2, end), table: table, inScript: true)
                    out.append(raised ? .sup(kids) : .sub(kids))
                    i = end + 1
                } else {
                    let end = scriptEnd(text, i + 1)
                    if end == i + 1 {
                        out.append(.char(c))
                        i += 1
                    } else {
                        let kids = tokenize(slice(i + 1, end), table: table, inScript: true)
                        out.append(raised ? .sup(kids) : .sub(kids))
                        i = end
                    }
                }
            } else if let index = table.roots[c] {
                if i + 1 < text.count, text[i + 1] == "(" {
                    let end = matching(text, from: i + 1, open: "(", close: ")")
                    if end > 0 {
                        out.append(.sqrt(tokenize(slice(i + 2, end), table: table, inScript: true), index: index))
                        i = end + 1
                        continue
                    }
                }
                var j = i + 1
                while j < text.count, text[j].isLetter || text[j].isNumber || table.superscripts[text[j]] != nil || text[j] == "." { j += 1 }
                if j > i + 1 {
                    out.append(.sqrt(tokenize(slice(i + 1, j), table: table, inScript: true), index: index))
                    i = j
                } else {
                    out.append(.char(c))
                    i += 1
                }
            } else if let parts = table.fractions[c] {
                out.append(.frac([.char(parts.numerator)], [.char(parts.denominator)]))
                i += 1
            } else if c == "[" {
                let end = matching(text, from: i, open: "[", close: "]")
                let inner = end > 0 ? slice(i + 1, end) : []
                if end > 0, inner.contains(";"), !inner.contains("[") {
                    var rows: [[[InkToken]]] = []
                    var augmented = -1
                    for rawRow in inner.split(separator: ";", omittingEmptySubsequences: false) {
                        let row = Array(rawRow)
                        var parts: [[Character]]
                        if let bar = row.firstIndex(of: "|") {
                            let left = whitespaceSplit(Array(row[..<bar]))
                            let right = whitespaceSplit(Array(row[(bar + 1)...]))
                            augmented = left.count
                            parts = left + right
                        } else {
                            parts = whitespaceSplit(row)
                        }
                        if !parts.isEmpty { rows.append(parts.map { tokenize($0, table: table, inScript: true) }) }
                    }
                    if !rows.isEmpty {
                        out.append(.matrix(rows: rows, augmentedAt: augmented))
                        i = end + 1
                        continue
                    }
                }
                out.append(.char("["))
                i += 1
            } else if c == "(" {
                let end = matching(text, from: i, open: "(", close: ")")
                if end < 0 {
                    out.append(.char("("))
                    i += 1
                } else {
                    out.append(.group(tokenize(slice(i + 1, end), table: table, inScript: inScript)))
                    i = end + 1
                }
            } else {
                out.append(.char(c.isWhitespace ? " " : c))
                i += 1
            }
        }
        out = limits(out)
        return inScript ? out : fractions(out)
    }

    private static func whitespaceSplit(_ text: [Character]) -> [[Character]] {
        text.split(whereSeparator: { $0.isWhitespace }).map { Array($0) }
    }

    /// Σ_{k=1}^{20}: the bounds go above and below the operator.
    private static func limits(_ tokens: [InkToken]) -> [InkToken] {
        var out: [InkToken] = []
        var i = 0
        while i < tokens.count {
            if case .char(let symbol) = tokens[i], bigOperators.contains(symbol), i + 1 < tokens.count, isScript(tokens[i + 1]) {
                var lower: [InkToken] = []
                var upper: [InkToken] = []
                var j = i + 1
                scan: while j < tokens.count {
                    switch tokens[j] {
                    case .sub(let kids) where !kids.isEmpty && lower.isEmpty: lower = kids
                    case .sup(let kids) where !kids.isEmpty && upper.isEmpty: upper = kids
                    default: break scan
                    }
                    j += 1
                }
                out.append(.limits(symbol: symbol, lower: lower, upper: upper))
                i = j
                continue
            }
            out.append(tokens[i])
            i += 1
        }
        return out
    }

    private static func isScript(_ token: InkToken) -> Bool {
        switch token {
        case .sub, .sup: return true
        default: return false
        }
    }

    private static func isAtom(_ token: InkToken) -> Bool {
        switch token {
        case .char(let c): return c.isLetter || c.isNumber || c == "."
        case .sup, .sub, .sqrt: return true
        default: return false
        }
    }

    private static func isParenGroup(_ token: InkToken) -> [InkToken]? {
        if case .group(let kids) = token { return kids }
        return nil
    }

    /// a/b becomes a stacked fraction when both sides are a bracketed group or a plain alphanumeric run, and neither side is only one
    /// factor of a longer product.
    private static func fractions(_ tokens: [InkToken]) -> [InkToken] {
        var out: [InkToken] = []
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            if case .char("/") = token, !out.isEmpty, i + 1 < tokens.count {
                var numerator: [InkToken]?
                var popped: [InkToken] = []
                if let last = out.last, let kids = isParenGroup(last), !(out.count >= 2 && isAtom(out[out.count - 2]) && isCharToken(out[out.count - 2])) {
                    out.removeLast()
                    popped = [last]
                    numerator = kids
                } else if let last = out.last, isAtom(last) {
                    var run: [InkToken] = []
                    while let tail = out.last, isAtom(tail) {
                        run.insert(out.removeLast(), at: 0)
                    }
                    popped = run
                    numerator = run
                }
                // A numerator that is only the last factor of a product is not stacked: the bar would claim less than was meant.
                if numerator != nil, let before = out.last, productNeighbours(before) {
                    out.append(contentsOf: popped)
                    numerator = nil
                    popped = []
                }
                var denominator: [InkToken]?
                var j = i + 1
                if numerator != nil {
                    if let kids = isParenGroup(tokens[j]) {
                        denominator = kids
                        j += 1
                    } else if isAtom(tokens[j]) {
                        var run: [InkToken] = []
                        while j < tokens.count, isAtom(tokens[j]) {
                            run.append(tokens[j])
                            j += 1
                        }
                        denominator = run
                    }
                    // Nor a denominator that is only the first factor of a product (a/(b + c)d).
                    if denominator != nil, j < tokens.count, isAtom(tokens[j]) || productNeighbours(tokens[j]) {
                        denominator = nil
                    }
                }
                if let numerator, let denominator {
                    out.append(.frac(numerator, denominator))
                    i = j
                    continue
                }
                out.append(contentsOf: popped)
            }
            out.append(token)
            i += 1
        }
        return out
    }

    private static func isCharToken(_ token: InkToken) -> Bool {
        if case .char = token { return true }
        return false
    }

    // MARK: - Layout

    /// One layout pass at one cap height. `fallbacks` collects a `glyph_missing` for every character drawn as a box.
    final class Pass {
        let table: TutorGlyphTable
        let cap: Double
        let scale: Double
        private(set) var fallbacks: [String] = []

        init(table: TutorGlyphTable, cap: Double) {
            self.table = table
            self.cap = cap
            self.scale = cap / table.capUnits
        }

        func glyphBox(_ character: Character, scale s: Double) -> InkBox {
            if character == " " { return InkBox(units: [], width: table.spaceUnits * s) }
            guard let glyph = table.glyph(for: character) else {
                fallbacks.append("glyph_missing")
                let w = 10 * s
                let box: [CGPoint] = [(1.5 * s, -12 * s), (w - 1.5 * s, -12 * s), (w - 1.5 * s, 0), (1.5 * s, 0), (1.5 * s, -12 * s)]
                    .map { CGPoint(x: $0.0, y: $0.1) }
                return InkBox(units: [[box]], width: w + 3 * s)
            }
            let polys = glyph.strokes.map { line in
                line.map { CGPoint(x: (Double($0.x) - glyph.left) * s, y: (Double($0.y) - table.baseY) * s) }
            }
            return InkBox(units: polys.isEmpty ? [] : [polys], width: (glyph.right - glyph.left) * s)
        }

        func row(_ tokens: [InkToken], size: Double = 1.0) -> InkBox {
            var box = InkBox()
            var x = 0.0
            for token in tokens {
                let piece = self.token(token, size: size)
                box.units.append(contentsOf: piece.shifted(dx: x, dy: 0).units)
                x += piece.width
            }
            box.width = x
            return box
        }

        func token(_ token: InkToken, size: Double) -> InkBox {
            let s = scale * size
            switch token {
            case .char(let c): return glyphBox(c, scale: s)
            case .sup(let kids): return raise(row(kids, size: size * 0.62), dx: 0.5, dy: -0.62 * cap * size)
            case .sub(let kids): return raise(row(kids, size: size * 0.62), dx: 0.5, dy: 0.22 * cap * size)
            case .group(let kids): return parens(row(kids, size: size), size: size)
            case .frac(let numerator, let denominator): return frac(numerator, denominator, size: size)
            case .sqrt(let kids, let index): return sqrt(kids, index: index, size: size)
            case .matrix(let rows, let augmentedAt): return matrix(rows, augmentedAt: augmentedAt, size: size)
            case .limits(let symbol, let lower, let upper): return limits(symbol, lower: lower, upper: upper, size: size)
            }
        }

        private func raise(_ inner: InkBox, dx: Double, dy: Double) -> InkBox {
            var moved = inner.shifted(dx: dx, dy: dy)
            moved.width = inner.width + dx + 1.0
            return moved
        }

        private func parens(_ inner: InkBox, size: Double) -> InkBox {
            let s = scale * size
            let tall = inner.ascent + inner.descent > 1.45 * cap * size
            if !tall {
                let left = glyphBox("(", scale: s)
                let right = glyphBox(")", scale: s)
                var box = InkBox(units: left.units, width: left.width)
                box.units.append(contentsOf: inner.shifted(dx: left.width, dy: 0).units)
                box.units.append(contentsOf: right.shifted(dx: left.width + inner.width, dy: 0).units)
                box.width = left.width + inner.width + right.width
                return box
            }
            let top = -(inner.ascent + 3)
            let bottom = inner.descent + 3
            let height = bottom - top
            let pad = 5.5 * size
            let bulge = height * 0.06
            let leftPath = (0...10).map { k in CGPoint(x: pad - bulge * sin(Double.pi * Double(k) / 10), y: top + height * Double(k) / 10) }
            let rightPath = (0...10).map { k in CGPoint(x: pad * 3 + inner.width + bulge * sin(Double.pi * Double(k) / 10), y: top + height * Double(k) / 10) }
            var box = InkBox(units: [[leftPath]], width: 0)
            box.units.append(contentsOf: inner.shifted(dx: pad * 2, dy: 0).units)
            box.units.append([rightPath])
            box.width = inner.width + pad * 4
            return box
        }

        private func frac(_ numerator: [InkToken], _ denominator: [InkToken], size: Double) -> InkBox {
            let fs = size * 0.82
            let num = row(numerator, size: fs)
            let den = row(denominator, size: fs)
            let width = max(num.width, den.width) + 8 * scale * size
            let axis = 0.36 * cap * size
            let gap = 4.0 * size
            var box = InkBox(units: [], width: width)
            box.units.append(contentsOf: num.shifted(dx: (width - num.width) / 2, dy: -(axis + gap + num.descent)).units)
            box.units.append([[CGPoint(x: 2.0, y: -axis), CGPoint(x: width - 2.0, y: -axis)]])
            box.units.append(contentsOf: den.shifted(dx: (width - den.width) / 2, dy: -axis + gap + den.ascent).units)
            return box
        }

        private func sqrt(_ kids: [InkToken], index: String, size: Double) -> InkBox {
            let inner = row(kids, size: size)
            let top = -(max(inner.ascent, 0.8 * cap * size) + 4)
            let bottom = max(inner.descent, 0.0) + 2
            let k = size * (cap / 26)
            let widthSign = 14.0 * k
            var indexWidth = 0.0
            var indexUnits: [[[CGPoint]]] = []
            if !index.isEmpty {
                let box = row(index.unicodeScalars.map { InkToken.char(Character($0)) }, size: size * 0.5)
                indexWidth = box.width
                indexUnits = box.shifted(dx: 0, dy: -0.42 * cap * size).units
            }
            let bar: [CGPoint] = [
                CGPoint(x: indexWidth, y: -0.30 * cap * size), CGPoint(x: indexWidth + 3.2 * k, y: -0.38 * cap * size),
                CGPoint(x: indexWidth + 9.7 * k, y: bottom), CGPoint(x: indexWidth + widthSign, y: top),
                CGPoint(x: indexWidth + widthSign + inner.width + 4, y: top)
            ]
            var box = InkBox(units: indexUnits + [[bar]], width: 0)
            box.units.append(contentsOf: inner.shifted(dx: indexWidth + widthSign + 2, dy: 0).units)
            box.width = indexWidth + widthSign + inner.width + 6
            return box
        }

        private func matrix(_ rows: [[[InkToken]]], augmentedAt: Int, size: Double) -> InkBox {
            let cells = rows.map { row in row.map { self.row($0, size: size) } }
            let columns = cells.map(\.count).max() ?? 0
            var columnWidth = [Double](repeating: 0, count: columns)
            for r in cells { for (c, cell) in r.enumerated() { columnWidth[c] = max(columnWidth[c], cell.width) } }
            let gap = 16.0 * size
            let pitch = 1.65 * cap * size
            let height = pitch * Double(cells.count - 1) + cap * size
            let axis = 0.36 * cap * size
            let top = -axis - height / 2 - 4
            let bottom = -axis + height / 2 + 4
            let leftPad = 10.0
            var box = InkBox(units: [], width: 0)
            box.units.append([[CGPoint(x: leftPad - 1, y: top), CGPoint(x: 2, y: top), CGPoint(x: 2, y: bottom), CGPoint(x: leftPad - 1, y: bottom)]])
            var columnX: [Double] = []
            var x = leftPad + 6
            for c in 0..<columns {
                columnX.append(x)
                x += columnWidth[c] + gap
            }
            for (r, row) in cells.enumerated() {
                let baseline = (-axis - height / 2) + cap * size + Double(r) * pitch
                for (c, cell) in row.enumerated() {
                    box.units.append(contentsOf: cell.shifted(dx: columnX[c] + (columnWidth[c] - cell.width) / 2, dy: baseline).units)
                }
            }
            let rightX = x - gap + 10
            if augmentedAt >= 1, augmentedAt < columns {
                let barX = columnX[augmentedAt] - gap / 2
                box.units.append([[CGPoint(x: barX, y: top + 2), CGPoint(x: barX, y: bottom - 2)]])
            }
            box.units.append([[CGPoint(x: rightX - 9, y: top), CGPoint(x: rightX, y: top), CGPoint(x: rightX, y: bottom), CGPoint(x: rightX - 9, y: bottom)]])
            box.width = rightX + 6
            return box
        }

        private func limits(_ symbol: Character, lower: [InkToken], upper: [InkToken], size: Double) -> InkBox {
            let op = glyphBox(symbol, scale: scale * size * 1.25)
            let lowerBox = row(lower, size: size * 0.6)
            let upperBox = row(upper, size: size * 0.6)
            let width = max(op.width, lowerBox.width, upperBox.width) + 2.0
            var box = InkBox(units: [], width: width)
            box.units.append(contentsOf: op.shifted(dx: (width - op.width) / 2, dy: 0).units)
            if !upper.isEmpty {
                box.units.append(contentsOf: upperBox.shifted(dx: (width - upperBox.width) / 2, dy: -(op.ascent + 3 + upperBox.descent)).units)
            }
            if !lower.isEmpty {
                box.units.append(contentsOf: lowerBox.shifted(dx: (width - lowerBox.width) / 2, dy: op.descent + 3 + lowerBox.ascent).units)
            }
            return box
        }
    }

    // MARK: - Rows

    /// Top-level tokens cut at spaces; a space belongs to the end of the word before it.
    private static func words(of tokens: [InkToken]) -> [[InkToken]] {
        var words: [[InkToken]] = []
        var current: [InkToken] = []
        for token in tokens {
            current.append(token)
            if case .char(" ") = token {
                words.append(current)
                current = []
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// Lays a step out as rows no wider than `maxWidth`, wrapped between words and never inside one. A `prefix` such as "1." is written
    /// small before the first row and the other rows are indented past it.
    static func writeRows(_ text: String, cap: Double, maxWidth: Double, prefix: String = "", table: TutorGlyphTable) -> InkRows {
        let pass = Pass(table: table, cap: cap)
        var indent = 0.0
        var prefixBox: InkBox?
        if !prefix.isEmpty {
            let box = pass.row(tokenize(prefix, table: table), size: 0.8)
            prefixBox = box
            indent = box.width + table.spaceUnits * pass.scale * 0.9
        }
        let tokens = tokenize(text, table: table)
        var rowBoxes: [InkBox] = []
        var lineTokens: [InkToken] = []
        var lineWidth = 0.0
        let available = max(maxWidth - indent, cap * 4)
        let measure = Pass(table: table, cap: cap)
        for word in words(of: tokens) {
            let probe = measure.row(word)
            if !lineTokens.isEmpty, lineWidth + probe.width > available + 0.001 {
                rowBoxes.append(pass.row(lineTokens))
                lineTokens = []
                lineWidth = 0
            }
            lineTokens.append(contentsOf: word)
            lineWidth += probe.width
        }
        if !lineTokens.isEmpty || rowBoxes.isEmpty { rowBoxes.append(pass.row(lineTokens)) }

        var rows: [InkRow] = []
        var baseline = 0.0
        for (index, box) in rowBoxes.enumerated() {
            if index > 0, let previous = rows.last {
                baseline = previous.baseline + max(1.55 * cap, previous.box.descent + box.ascent + 0.45 * cap)
            }
            rows.append(InkRow(box: box, baseline: baseline, x: indent))
        }
        if let prefixBox {
            var first = prefixBox
            first.units.append(contentsOf: rows[0].box.shifted(dx: indent, dy: 0).units)
            first.width = indent + rows[0].box.width
            rows[0].box = first
            rows[0].x = 0
        }
        let width = rows.map { $0.x + $0.box.width }.max() ?? 0
        let last = rows[rows.count - 1]
        return InkRows(rows: rows, fallbacks: pass.fallbacks, width: width, height: last.baseline + last.box.descent, firstAscent: rows[0].box.ascent)
    }

    /// `writeRows`, made smaller when a row that cannot be broken (a wide matrix) is still wider than `maxWidth`: the whole step is scaled
    /// down in proportion, never below `minCap`. Returns the rows and the cap used. A step still wider at `minCap` is left as it is (it
    /// overflows, and the page scrolls to show its left end). Ported from `write_rows_fitting` in tools/handwriting/tutor_ink.py.
    static func writeRowsFitting(_ text: String, cap: Double, maxWidth: Double, minCap: Double, prefix: String = "",
                                 table: TutorGlyphTable) -> (rows: InkRows, cap: Double) {
        var used = cap
        var result = writeRows(text, cap: used, maxWidth: maxWidth, prefix: prefix, table: table)
        for _ in 0..<6 {
            if result.width <= maxWidth + 0.5 || used <= minCap { break }
            used = max(minCap, used * maxWidth / result.width * 0.995)
            result = writeRows(text, cap: used, maxWidth: maxWidth, prefix: prefix, table: table)
        }
        return (result, used)
    }

    /// The step's polylines in page points, in writing order. `origin` is the left end of the first baseline. `slant` leans the writing to
    /// the right: each point moves right by `slant` times its height above its own row's baseline.
    static func paths(_ result: InkRows, origin: CGPoint, slant: Double = 0) -> [[CGPoint]] {
        var out: [[CGPoint]] = []
        for row in result.rows {
            for unit in row.box.units {
                for poly in unit {
                    out.append(poly.map { CGPoint(x: Double(origin.x) + row.x + Double($0.x) - Double($0.y) * slant, y: Double(origin.y) + row.baseline + Double($0.y)) })
                }
            }
        }
        return out
    }
}
