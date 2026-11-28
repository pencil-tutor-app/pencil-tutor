import CoreGraphics
import Foundation

/// Where a correction's replacement went, relative to the ink it replaces.
enum CorrectionPlace: String {
    /// Just above the struck ink: the first choice, taken when nothing is in the way.
    case above
    /// On the struck ink's own line, to its right, joined to the strike by a short arrow.
    case right
    /// Past the last ink of that line, outside the red circle (the page grows to hold it), joined by an arrow when one can be drawn without crossing ink.
    case margin
}

/// The rest of the page's ink, for a correction to keep clear of: a box round every stroke of the student's and of the tutor's (pen width included),
/// with the ink being corrected left out; and the red circle round the line, which is a thin curve and not a box.
struct TutorInkGround: Equatable {
    var strokes: [CGRect]
    var circle: CGRect?

    static let empty = TutorInkGround(strokes: [], circle: nil)

    /// The red circle as small boxes along its outline: a replacement may not straddle it, an arrow may cross it.
    var circleOutline: [CGRect] {
        guard let circle, circle.width > 0, circle.height > 0 else { return [] }
        return (0..<72).map { step in
            let angle = Double(step) / 72 * 2 * Double.pi
            let x = Double(circle.midX) + Double(circle.width) / 2 * cos(angle)
            let y = Double(circle.midY) + Double(circle.height) / 2 * sin(angle)
            return CGRect(x: x - 2, y: y - 2, width: 4, height: 4)
        }
    }
}

struct CorrectionSpot {
    let place: CorrectionPlace
    /// The replacement, in place and written with the correction's pen.
    let writing: TutorInkPlan
    /// From the end of the strike to the replacement; nil above (no arrow needed) and when no arrow can be drawn without crossing ink.
    let arrow: TutorInkPlan?
    /// How tall the replacement is made compared with the full height it would have: 1, then 0.9 and 0.8 when a tight gap above asks for it.
    let share: Double
}

/// Where the replacement of a struck term goes, in this order (docs/ipad-teach-mode.md, "Where a correction goes"):
///  1. above the struck ink, at 100, then 90, then 82 percent of the struck height (never under 80), when the gap to the ink above fits it;
///  2. else to the right of the struck ink on the same line, its middle level with the struck ink's, with a short arrow from the strike;
///  3. else past the last ink on that line, with an arrow when one can be drawn without crossing ink.
/// The replacement never overlaps any other ink (every stroke of the student's and of the tutor's, not the line boxes); in 2 and 3 it also
/// keeps clear of the red circle. Pure arithmetic with no UIKit, so it is unit tested.
enum TutorInkPlacement {
    /// Blank paper kept between the tutor's ink and any other ink, on top of half the pen's width.
    static let clearance: CGFloat = 4
    static let heightShares: [Double] = [1.0, 0.9, 0.82]

    /// `write` lays the replacement out at a share of its full height. `strikeEnd` is where the strike's last stroke ends: the arrow leaves from there.
    static func spot(struck: CGRect, strikeEnd: CGPoint, target: CGFloat, penWidth: CGFloat, rightEdge: CGFloat, ground: TutorInkGround,
                     write: (Double) -> TutorInkPlan) -> CorrectionSpot {
        let margin = penWidth / 2 + clearance
        func inflated(_ box: CGRect) -> CGRect { box.insetBy(dx: -margin, dy: -margin) }

        for share in heightShares {
            let laidOut = write(share)
            let shift = CGSize(width: struck.minX - laidOut.box.minX, height: (struck.minY - TutorInkFlow.correctionGap - penWidth) - laidOut.box.maxY)
            let placed = laidOut.moved(by: shift)
            if !ground.strokes.contains(where: { $0.intersects(inflated(placed.box)) }) {
                return CorrectionSpot(place: .above, writing: placed.written(withPenWidth: penWidth), arrow: nil, share: share)
            }
        }

        let full = write(1)
        let size = full.box.size
        let top = struck.midY - size.height / 2
        let tipGap = margin + 2
        let nearLeft = strikeEnd.x + min(40, max(22, target * 0.9)) + tipGap
        let blockers = ground.strokes + ground.circleOutline
        func box(at left: CGFloat) -> CGRect { CGRect(x: left, y: top, width: size.width, height: size.height) }
        func tip(at left: CGFloat) -> CGPoint { CGPoint(x: left - tipGap, y: struck.midY) }
        func writing(at left: CGFloat) -> TutorInkPlan {
            full.moved(by: CGSize(width: left - full.box.minX, height: top - full.box.minY)).written(withPenWidth: penWidth)
        }
        /// The first spot at or after `start` where the replacement is clear of every blocker.
        func firstClear(from start: CGFloat) -> CGFloat {
            var left = start
            for _ in 0..<64 {
                let zone = inflated(box(at: left))
                guard let reach = blockers.filter({ $0.intersects(zone) }).map(\.maxX).max() else { return left }
                left = max(left + 1, reach + margin)
            }
            return left
        }
        /// True when no point of the route is within the pen of any stroke (the red circle may be crossed).
        func isClear(_ route: [CGPoint]) -> Bool {
            let pad = penWidth / 2 + clearance
            return !route.contains { point in ground.strokes.contains { $0.insetBy(dx: -pad, dy: -pad).contains(point) } }
        }
        func straight(to end: CGPoint) -> [CGPoint] {
            let steps = max(2, Int((hypot(end.x - strikeEnd.x, end.y - strikeEnd.y) / 4).rounded(.up)))
            return (0...steps).map { k in
                let f = CGFloat(k) / CGFloat(steps)
                return CGPoint(x: strikeEnd.x + (end.x - strikeEnd.x) * f, y: strikeEnd.y + (end.y - strikeEnd.y) * f)
            }
        }
        func arc(to end: CGPoint, lift: CGFloat) -> [CGPoint] {
            let control = CGPoint(x: (strikeEnd.x + end.x) / 2, y: (strikeEnd.y + end.y) / 2 + lift)
            return (0...24).map { k in
                let u = CGFloat(k) / 24
                let a = (1 - u) * (1 - u), b = 2 * (1 - u) * u, c = u * u
                return CGPoint(x: a * strikeEnd.x + b * control.x + c * end.x, y: a * strikeEnd.y + b * control.y + c * end.y)
            }
        }
        func placed(_ place: CorrectionPlace, left: CGFloat, route: [CGPoint]?) -> CorrectionSpot {
            CorrectionSpot(place: place, writing: writing(at: left), arrow: route.map { TutorInkScribe.arrow(along: $0, penWidth: penWidth) }, share: 1)
        }

        let nextTo = firstClear(from: nearLeft)
        let direct = straight(to: tip(at: nextTo))
        if nextTo + size.width <= rightEdge, isClear(direct) {
            return placed(.right, left: nextTo, route: direct)
        }

        let band = inflated(box(at: 0))
        let reach = blockers.filter { $0.maxY > band.minY && $0.minY < band.maxY && $0.maxX > strikeEnd.x }.map(\.maxX).max()
        let left = firstClear(from: max(nearLeft, (reach ?? 0) + margin))
        let end = tip(at: left)
        let routes = [straight(to: end)] + stride(from: 0.8, through: 3.0, by: 0.2).flatMap { [arc(to: end, lift: -target * $0), arc(to: end, lift: target * $0)] }
        let route = routes.first(where: isClear)
        return placed(.margin, left: left, route: route)
    }
}