import CoreGraphics
import Foundation

/// One pen stroke the tutor will make: points in page points, how hard the pen presses at each, and when each point is reached, in
/// seconds from the start of the line it belongs to.
struct TutorInkStroke: Equatable {
    var points: [CGPoint]
    var forces: [CGFloat]
    var times: [TimeInterval]
    /// The pen's width for this stroke; 0 means the tutor's normal pen (`TutorInkPage.penWidth`). A correction writes as thick as the
    /// student's own pen at that spot when that is thicker.
    var width: CGFloat = 0

    var start: TimeInterval { times.first ?? 0 }
    var end: TimeInterval { times.last ?? 0 }

    func moved(by shift: CGSize) -> TutorInkStroke {
        TutorInkStroke(points: points.map { CGPoint(x: $0.x + shift.width, y: $0.y + shift.height) }, forces: forces, times: times, width: width)
    }
}

/// Everything needed to write one line of the tutor's ink: the strokes in writing order, how long the writing takes, the box the ink
/// covers (page points), and any construct the layout could not draw (`fallbacks`, labels only).
struct TutorInkPlan: Equatable {
    var strokes: [TutorInkStroke]
    var duration: TimeInterval
    var box: CGRect
    var rows: Int
    var fallbacks: [String]
    /// The cap height the text was laid out at (smaller than asked when a wide matrix had to be made to fit); 0 for a strike.
    var cap: Double = 0
    /// True when the ink is wider than the width it was given even at the smallest cap: the page scrolls to show its left end.
    var overflows = false

    func moved(by shift: CGSize) -> TutorInkPlan {
        TutorInkPlan(strokes: strokes.map { $0.moved(by: shift) }, duration: duration, box: box.offsetBy(dx: shift.width, dy: shift.height),
                     rows: rows, fallbacks: fallbacks, cap: cap, overflows: overflows)
    }

    /// The same plan written with a pen of this width.
    func written(withPenWidth width: CGFloat) -> TutorInkPlan {
        var copy = self
        copy.strokes = strokes.map { stroke in
            var thick = stroke
            thick.width = width
            return thick
        }
        return copy
    }

    var pointCount: Int { strokes.reduce(0) { $0 + $1.points.count } }
}

/// Turns laid-out text, and strikes, into pen strokes with a pace. The leaning, resampling and smoothing are the Python reference's
/// (`tools/handwriting/tutor_ink.py` `pen_paths`), so the pictures made there show what the iPad writes.
///
/// Pace: a step takes `secondsPerCharacter` for each character (a 40-character step takes 3 s), never under `minSeconds` or over
/// `maxSeconds`. A tenth of that is the pauses between strokes; the rest is shared out by how long each stroke is. This is a value by
/// construction, not a measurement on a device: whether it feels right is for the iPad to say (`docs/ipad-teach-mode.md`).
enum TutorInkScribe {
    static let slant = 0.10
    static let spacing = 2.6
    static let secondsPerCharacter = 0.075
    static let minSeconds = 1.2
    static let maxSeconds = 8.0
    /// Share of a line's time spent between strokes, with the pen up.
    static let pauseShare = 0.1
    /// How far a strike runs past each end of the ink it crosses.
    static let strikeOverhang: CGFloat = 6

    static func resample(_ poly: [CGPoint], spacing: Double = spacing) -> [CGPoint] {
        guard poly.count >= 2 else { return poly }
        var out = [poly[0]]
        var carry = 0.0
        for (a, b) in zip(poly, poly.dropFirst()) {
            let seg = hypot(Double(b.x - a.x), Double(b.y - a.y))
            if seg == 0 { continue }
            var d = spacing - carry
            while d <= seg {
                let f = d / seg
                out.append(CGPoint(x: Double(a.x) + Double(b.x - a.x) * f, y: Double(a.y) + Double(b.y - a.y) * f))
                d += spacing
            }
            carry = seg - (d - spacing)
        }
        if let last = out.last, hypot(Double(last.x - poly[poly.count - 1].x), Double(last.y - poly[poly.count - 1].y)) > 0.4 {
            out.append(poly[poly.count - 1])
        }
        return out
    }

    /// One three-point average pass, ends fixed: rounds the Hershey corners a little.
    static func smooth(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        var out = [points[0]]
        for k in 1..<(points.count - 1) {
            let a = points[k - 1], b = points[k], c = points[k + 1]
            out.append(CGPoint(x: (Double(a.x) + 2 * Double(b.x) + Double(c.x)) / 4, y: (Double(a.y) + 2 * Double(b.y) + Double(c.y)) / 4))
        }
        out.append(points[points.count - 1])
        return out
    }

    static func penPaths(_ rows: InkRows, origin: CGPoint) -> [[CGPoint]] {
        TutorInkLayout.paths(rows, origin: origin, slant: slant).map { smooth(resample($0)) }.filter { $0.count >= 2 }
    }

    /// The pen's pressure along a stroke: light at the ends, firmer in the middle.
    static func force(at fraction: Double) -> CGFloat {
        CGFloat(min(1, max(0.08, 0.18 + 0.62 * pow(sin(Double.pi * fraction), 0.55))))
    }

    static func duration(forCharacters characters: Int) -> TimeInterval {
        min(maxSeconds, max(minSeconds, Double(characters) * secondsPerCharacter))
    }

    /// Strokes with times: the line's `duration` is shared out between the strokes by length, with a short pause after each.
    static func timed(_ paths: [[CGPoint]], duration: TimeInterval) -> [TutorInkStroke] {
        let lengths = paths.map { path in zip(path, path.dropFirst()).reduce(0.0) { $0 + hypot(Double($1.1.x - $1.0.x), Double($1.1.y - $1.0.y)) } }
        let totalLength = max(lengths.reduce(0, +), 1)
        let pause = paths.count > 1 ? duration * pauseShare / Double(paths.count - 1) : 0
        let inking = duration - pause * Double(max(paths.count - 1, 0))
        var clock = 0.0
        var strokes: [TutorInkStroke] = []
        for (path, length) in zip(paths, lengths) {
            let span = inking * length / totalLength
            var times: [TimeInterval] = []
            var forces: [CGFloat] = []
            var travelled = 0.0
            for (k, point) in path.enumerated() {
                if k > 0 { travelled += hypot(Double(point.x - path[k - 1].x), Double(point.y - path[k - 1].y)) }
                let fraction = length > 0 ? travelled / length : 0
                times.append(clock + span * fraction)
                forces.append(force(at: fraction))
            }
            strokes.append(TutorInkStroke(points: path, forces: forces, times: times))
            clock += span + pause
        }
        return strokes
    }

    /// A step, an answer or a replacement as strokes. `origin` is the left end of the first baseline.
    /// With `minCap` the step is made smaller, down to that cap, when a row that cannot be broken is wider than `maxWidth`.
    static func plan(text: String, cap: Double, maxWidth: Double, origin: CGPoint, prefix: String = "", minCap: Double? = nil,
                     table: TutorGlyphTable) -> TutorInkPlan {
        let rows: InkRows
        var used = cap
        if let minCap {
            (rows, used) = TutorInkLayout.writeRowsFitting(text, cap: cap, maxWidth: maxWidth, minCap: minCap, prefix: prefix, table: table)
        } else {
            rows = TutorInkLayout.writeRows(text, cap: cap, maxWidth: maxWidth, prefix: prefix, table: table)
        }
        let paths = penPaths(rows, origin: origin)
        let seconds = duration(forCharacters: text.count + prefix.count)
        let strokes = timed(paths, duration: seconds)
        let box = bounds(of: paths) ?? CGRect(origin: origin, size: .zero)
        return TutorInkPlan(strokes: strokes, duration: seconds, box: box, rows: rows.rows.count, fallbacks: rows.fallbacks, cap: used,
                            overflows: rows.width > maxWidth + 0.5)
    }

    /// A pen stroke through each box, leaning a little and wobbling by half a point, so it reads as struck by hand (a wobble of a point or two read as a
    /// scribble on the CI screenshot of the first run). Boxes in page
    /// points; one stroke each, written left to right in the order given.
    static func strike(through boxes: [CGRect], penWidth: CGFloat = 0) -> TutorInkPlan {
        var paths: [[CGPoint]] = []
        for box in boxes {
            let left = Double(box.minX - strikeOverhang), right = Double(box.maxX + strikeOverhang)
            let startY = Double(box.midY) + Double(box.height) * 0.08, endY = Double(box.midY) - Double(box.height) * 0.08
            let raw = [CGPoint(x: left, y: startY), CGPoint(x: right, y: endY)]
            let samples = resample(raw)
            paths.append(samples.enumerated().map { k, p in CGPoint(x: p.x, y: p.y + 0.6 * CGFloat(sin(Double(k) * 0.3))) })
        }
        let length = paths.reduce(0.0) { sum, path in sum + zip(path, path.dropFirst()).reduce(0.0) { $0 + hypot(Double($1.1.x - $1.0.x), Double($1.1.y - $1.0.y)) } }
        let seconds = min(maxSeconds, max(0.3, length / 700))
        let strokes = timed(paths, duration: seconds)
        let plan = TutorInkPlan(strokes: strokes, duration: seconds, box: bounds(of: paths) ?? .zero, rows: 0, fallbacks: [])
        return penWidth > 0 ? plan.written(withPenWidth: penWidth) : plan
    }

    /// An arrow along `route` (at least two points; the last is the tip): the shaft, then a head of two short strokes leaning back from the tip.
    /// The head is sized from the pen, so it stays an arrow and not a blot at the student's thick pen. Written fast, like a strike.
    static func arrow(along route: [CGPoint], penWidth: CGFloat = 0) -> TutorInkPlan {
        let shaft = smooth(resample(route))
        guard shaft.count >= 2, let tip = shaft.last else {
            return TutorInkPlan(strokes: [], duration: 0, box: .zero, rows: 0, fallbacks: [])
        }
        let back = shaft[max(0, shaft.count - 4)]
        let heading = atan2(Double(tip.y - back.y), Double(tip.x - back.x))
        let length = zip(shaft, shaft.dropFirst()).reduce(0.0) { $0 + hypot(Double($1.1.x - $1.0.x), Double($1.1.y - $1.0.y)) }
        let headLength = min(max(9, Double(penWidth) * 2.2), length * 0.6)
        func wing(_ lean: Double) -> CGPoint {
            CGPoint(x: Double(tip.x) - cos(heading + lean) * headLength, y: Double(tip.y) - sin(heading + lean) * headLength)
        }
        let head = resample([wing(Double.pi / 6), tip, wing(-Double.pi / 6)])
        let paths = [shaft, head]
        let seconds = min(maxSeconds, max(0.25, (length + 2 * headLength) / 600))
        let plan = TutorInkPlan(strokes: timed(paths, duration: seconds), duration: seconds, box: bounds(of: paths) ?? .zero, rows: 0, fallbacks: [])
        return penWidth > 0 ? plan.written(withPenWidth: penWidth) : plan
    }

    /// Two plans written one after the other: the second starts when the first ends.
    static func sequence(_ first: TutorInkPlan, then second: TutorInkPlan, pause: TimeInterval = 0.15) -> TutorInkPlan {
        let offset = first.duration + pause
        let shifted = second.strokes.map { stroke in
            TutorInkStroke(points: stroke.points, forces: stroke.forces, times: stroke.times.map { $0 + offset }, width: stroke.width)
        }
        return TutorInkPlan(strokes: first.strokes + shifted, duration: offset + second.duration, box: first.box.union(second.box),
                            rows: first.rows + second.rows, fallbacks: first.fallbacks + second.fallbacks, cap: second.cap, overflows: second.overflows)
    }

    static func bounds(of paths: [[CGPoint]]) -> CGRect? {
        let points = paths.flatMap { $0 }
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
