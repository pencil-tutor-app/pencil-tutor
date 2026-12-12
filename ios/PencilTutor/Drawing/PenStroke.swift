import PencilKit
import UIKit

/// A PencilKit stroke from points, the one place a scripted path becomes a real stroke: the debug ink replay (`InkReplay`) makes the
/// student's strokes with it and the tutor's own ink (`TutorInkPage`) makes its strokes with it. Time offsets are seconds from the
/// first point and never go backwards; the nib grows with the pressure.
enum PenStroke {
    static func make(points: [CGPoint], forces: [CGFloat], times: [TimeInterval], ink: PKInk, width: CGFloat, createdAt: Date) -> PKStroke {
        let startTime = times.first ?? 0
        var lastOffset: TimeInterval = 0
        let controlPoints = points.enumerated().map { index, location -> PKStrokePoint in
            let offset = max(lastOffset, (index < times.count ? times[index] : startTime) - startTime)
            lastOffset = offset
            let force = min(1, max(0, index < forces.count ? forces[index] : 0.5))
            let nib = width * (0.7 + 0.6 * force)
            return PKStrokePoint(location: location, timeOffset: offset, size: CGSize(width: nib, height: nib), opacity: 1,
                                 force: force, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: controlPoints, creationDate: createdAt))
    }
}
