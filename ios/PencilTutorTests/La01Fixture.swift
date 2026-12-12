import CoreGraphics
import Foundation
import XCTest
@testable import PencilTutor

private final class La01BundleToken {}

/// The la-01 page of the planted-slip replay (tools/handwriting/cases/la-01-planted-slip.json, copied to Resources/la-01-planted-slip.json):
/// six lines of synthetic handwriting at the size of the iPad run, in a 6 pt pen, the second line "x = 3" being the slip. It is the page where
/// the "2" written above the struck "3" covered the "=" of "3x = 6" (device QA, 2026-11-29). Synthetic ink; no one's real handwriting is in the repo.
struct La01Page {
    static let pen: CGFloat = 6
    /// The space between the ink of line 1 and the ink of line 2 as the case file has it.
    static let plantedGap: CGFloat = 32.3

    /// Every stroke of the page as a polyline, in page points, in the order written.
    let polylines: [[CGPoint]]
    let strokes: [InkStroke]
    /// The line with the slip.
    let line: InkLine
    /// Its pieces, left to right: "x", "=", "3".
    let tags: [InkTag]

    /// `gap` is the space between lines 1 and 2; lines 2 to 6 move up or down together to make it.
    init(gap: CGFloat = plantedGap) throws {
        let url = try XCTUnwrap(Bundle(for: La01BundleToken.self).url(forResource: "la-01-planted-slip", withExtension: "json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try XCTUnwrap(root["lines"] as? [[String: Any]])
        let shift = Double(gap - Self.plantedGap)
        var made: [[CGPoint]] = []
        for line in lines {
            let moved = (line["index"] as? Int ?? 0) >= 2
            for stroke in line["strokes"] as? [[String: Any]] ?? [] {
                made.append((stroke["points"] as? [[Double]] ?? []).map { CGPoint(x: $0[0], y: $0[1] + (moved ? shift : 0)) })
            }
        }
        polylines = made
        strokes = made.enumerated().map { index, points in
            InkStroke(id: index, bounds: (TutorInkScribe.bounds(of: [points]) ?? .null).insetBy(dx: -Self.pen / 2, dy: -Self.pen / 2),
                      createdAt: Date(timeIntervalSince1970: Double(index)))
        }
        let grouped = LineGrouper().group(strokes)
        line = try XCTUnwrap(grouped.count > 1 ? grouped[1] : nil)
        tags = InkTagger.tags(for: line, strokes: strokes)
    }

    /// The red circle the tutor draws round the slip's line.
    var circle: CGRect { line.box.insetBy(dx: -22, dy: -14) }

    /// What a correction must keep clear of: every stroke but the struck ones, any extra boxes (the tutor's own ink), and the circle.
    func ground(excluding struck: InkTag, circle withCircle: Bool = true, extra: [CGRect] = []) -> TutorInkGround {
        let skipped = Set(struck.strokeIDs)
        return TutorInkGround(strokes: strokes.filter { !skipped.contains($0.id) }.map(\.bounds) + extra, circle: withCircle ? circle : nil)
    }

    /// How far the plan's ink is from the nearest ink of the page that was not struck, edge to edge (pen widths taken off): under 0 means they overlap.
    func clearance(of plan: TutorInkPlan, excluding struck: InkTag) -> CGFloat {
        let skipped = Set(struck.strokeIDs)
        var nearest = CGFloat.greatestFiniteMagnitude
        for stroke in plan.strokes {
            let half = (stroke.width > 0 ? stroke.width : TutorInkPage.penWidth) / 2
            for (index, other) in polylines.enumerated() where !skipped.contains(index) {
                nearest = min(nearest, Self.distance(stroke.points, other) - half - Self.pen / 2)
            }
        }
        return nearest
    }

    /// The least distance between two polylines (both sampled every few points, so point to segment both ways is enough).
    static func distance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        func toSegments(_ p: CGPoint, _ line: [CGPoint]) -> CGFloat {
            var best = CGFloat.greatestFiniteMagnitude
            for (s, e) in zip(line, line.dropFirst()) {
                let dx = e.x - s.x, dy = e.y - s.y
                let length2 = dx * dx + dy * dy
                let t = length2 == 0 ? 0 : max(0, min(1, ((p.x - s.x) * dx + (p.y - s.y) * dy) / length2))
                best = min(best, hypot(p.x - (s.x + t * dx), p.y - (s.y + t * dy)))
            }
            return best
        }
        return min(a.map { toSegments($0, b) }.min() ?? .greatestFiniteMagnitude, b.map { toSegments($0, a) }.min() ?? .greatestFiniteMagnitude)
    }
}
