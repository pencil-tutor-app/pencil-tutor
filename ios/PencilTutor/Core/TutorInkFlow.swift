import CoreGraphics
import Foundation

/// Where the tutor's lines go on the page and how big they are written. Pure arithmetic with no UIKit, so it is unit tested:
///  - a step goes below the real ink of the line before it (the laid-out ink bounds, matrices and stacked fractions included) plus a gap,
///    never one fixed line pitch below its baseline (a three-row matrix rises 64 pt above its baseline and fell 23 pt into the step above);
///  - a step is laid out to the visible width of the page at the current zoom: between words, or on a new indented row before a matrix or
///    a fraction that would not fit; a step with one unbreakable piece wider than the line is made smaller, never below `minimumCap`, and
///    never clipped;
///  - a correction's replacement is written as tall as the ink it replaces, and with a pen as thick as the student's own at that spot;
///  - a correction's replacement never lands on other ink: above the struck ink when the gap fits it, else to its right with an arrow, else in the
///    margin of that line (`TutorInkPlacement`; the first silent run's second finding: the "2" above "3" covered the "=" of the line above).
/// (docs/tutor-ink-plan.md; the three defects came from the first silent run on the iPad, 2026-11-29.)
enum TutorInkFlow {
    /// The gap between one line's ink and the next, as a share of the cap height.
    static let gapShare = 0.8
    /// Blank paper kept between the end of a line and the right edge of what is on screen.
    static let rightMargin: CGFloat = 24
    /// The smallest cap a step or a replacement is made: below this it stops being readable.
    static let minimumCap = 16.0
    /// The largest a replacement is made, however tall the struck ink is.
    static let maximumCorrectionCap = 96.0
    /// Between the struck ink and the bottom of the replacement written above it, not counting the pen: the strokes are `penWidth` thick, so the
    /// gap that is left between the two inks is this much (a gallery picture showed a 6 pt pen's "2" touching the top of the struck "3").
    static let correctionGap: CGFloat = 4

    /// The top of the next line's ink: below `previousBottom` plus a gap, or `firstTop` when nothing is on the page.
    static func top(after previousBottom: CGFloat?, firstTop: CGFloat, cap: Double) -> CGFloat {
        previousBottom.map { $0 + CGFloat(gapShare * cap) } ?? firstTop
    }

    /// How wide a line may be from `left`: to the right edge of what is on screen, less the margin. Never under half the visible width (a
    /// page scrolled so that `left` is near the right edge is scrolled back by the reveal, not squeezed).
    static func width(from left: CGFloat, visible: CGRect) -> CGFloat {
        max(visible.width * 0.5, visible.maxX - rightMargin - left)
    }

    /// One step (or the answer) as strokes: laid out to fit `visible` from `left`, then moved so the top of its ink is at `top`.
    static func step(text: String, prefix: String, cap: Double, left: CGFloat, top: CGFloat, visible: CGRect, table: TutorGlyphTable) -> TutorInkPlan {
        let laidOut = TutorInkScribe.plan(text: text, cap: cap, maxWidth: Double(width(from: left, visible: visible)), origin: CGPoint(x: left, y: 0),
                                          prefix: prefix, minCap: minimumCap, table: table)
        return laidOut.moved(by: CGSize(width: 0, height: top - laidOut.box.minY))
    }

    struct Correction {
        /// The strike, then the arrow if there is one, then the replacement, written one after the other.
        let plan: TutorInkPlan
        let strike: TutorInkPlan
        let writing: TutorInkPlan
        let arrow: TutorInkPlan?
        let place: CorrectionPlace
        /// The replacement's height as a share of the struck ink's: 1, or 0.9 and 0.8 when the gap above was tight.
        let heightShare: Double
    }

    /// The typical height of a piece of ink of a line: the median of its tags' heights.
    static func typicalHeight(of tags: [InkTag]) -> CGFloat {
        let heights = tags.map { $0.box.height }.sorted()
        guard !heights.isEmpty else { return 0 }
        return heights[heights.count / 2]
    }

    /// A strike through `struck` and the replacement, above it or beside it (`TutorInkPlacement`: never on other ink in `ground`). The replacement is
    /// written as tall as the struck ink (the union of the tags' boxes; or the line's typical piece when the struck ink is only a sign or a dot, so a
    /// minus is not answered by a speck; 80 to 100 percent when the gap above is tight), within `minimumCap` and `maximumCorrectionCap`; `penWidth` is
    /// the pen for all of it, the student's own width when that is thicker than the tutor's.
    static func correction(struck: [CGRect], typicalHeight: CGFloat, replacement: String, penWidth: CGFloat, visible: CGRect,
                           ground: TutorInkGround = .empty, table: TutorGlyphTable) -> Correction {
        let union = struck.reduce(CGRect.null) { $0.union($1) }
        let target = max(union.height, typicalHeight)
        let maxWidth = Double(width(from: union.minX, visible: visible))
        func write(_ cap: Double) -> TutorInkPlan {
            TutorInkScribe.plan(text: replacement, cap: cap, maxWidth: maxWidth, origin: CGPoint(x: union.minX, y: 0), minCap: min(cap, minimumCap), table: table)
        }
        // A digit is as tall as the cap, so a replacement of digits gets cap = the struck height; a taller one (a fraction) gets a smaller cap so
        // that its ink is as tall as the struck ink; a shorter one (a sign, a lowercase letter) is not blown up to the height of a digit.
        var cap = min(maximumCorrectionCap, max(minimumCap, Double(target)))
        var writing = write(cap)
        for _ in 0..<4 {
            let inkOverCap = Double(writing.box.height) / writing.cap
            guard inkOverCap > 0.01 else { break }
            let next = min(maximumCorrectionCap, max(minimumCap, Double(target) / max(inkOverCap, 1)))
            if abs(next - cap) < 0.25 { break }
            cap = next
            writing = write(cap)
        }
        // Just above the struck ink, its left edge over the struck ink's left edge (the slant would otherwise start it a few points to the right); when
        // other ink is there, to its right (see `TutorInkPlacement`). `cap` is the full-height size; the shares of it are the tight-gap sizes.
        let strike = TutorInkScribe.strike(through: struck, penWidth: penWidth)
        let strikeEnd = strike.strokes.compactMap(\.points.last).max { $0.x < $1.x } ?? CGPoint(x: union.maxX + TutorInkScribe.strikeOverhang, y: union.midY)
        let spot = TutorInkPlacement.spot(struck: union, strikeEnd: strikeEnd, target: target, penWidth: penWidth, rightEdge: visible.maxX - rightMargin, ground: ground) { share in
            share >= 1 ? writing : write(max(minimumCap, cap * share))
        }
        let withArrow = spot.arrow.map { TutorInkScribe.sequence(strike, then: $0) } ?? strike
        return Correction(plan: TutorInkScribe.sequence(withArrow, then: spot.writing), strike: strike, writing: spot.writing, arrow: spot.arrow,
                          place: spot.place, heightShare: spot.share)
    }
}
