import CoreGraphics
import Foundation

/// One numbered piece of a line of the student's work: a word, a number, an operator or a stacked fraction, cut where the ink has a gap.
/// The correct action draws these numbers under the ink in the picture it sends, and the server says which numbers are wrong.
struct InkTag: Equatable {
    /// 1-based, left to right.
    let id: Int
    /// In page points.
    let box: CGRect
    let strokeIDs: [Int]

    func moved(by shift: CGSize) -> InkTag {
        InkTag(id: id, box: box.offsetBy(dx: shift.width, dy: shift.height), strokeIDs: strokeIDs)
    }
}

/// Cuts one line of ink into tags at horizontal gaps (a HYPOTHESIS, like `LineGrouper`: a gap wider than a fraction of the line's height
/// separates two pieces; `docs/evals/2026-11-28-tutor-ink-correct-eval.md` has what it does on pages). A stacked fraction is one piece
/// because its strokes overlap horizontally. At most `maxTags` pieces: the two closest are joined until it fits.
enum InkTagger {
    static let maxTags = 12
    /// A gap wider than this share of the line's height starts a new piece.
    static let gapShare: CGFloat = 0.2
    /// But never narrower than this many points.
    static let minimumGap: CGFloat = 7

    static func tags(for line: InkLine, strokes: [InkStroke]) -> [InkTag] {
        let wanted = Set(line.strokeIDs)
        let own = strokes.filter { wanted.contains($0.id) && !$0.bounds.isNull && !$0.bounds.isInfinite }.sorted { $0.bounds.minX < $1.bounds.minX }
        guard !own.isEmpty else { return [] }
        let gap = max(minimumGap, line.box.height * gapShare)
        var clusters: [[InkStroke]] = []
        var reach = -CGFloat.infinity
        for stroke in own {
            if clusters.isEmpty || stroke.bounds.minX - reach > gap {
                clusters.append([stroke])
            } else {
                clusters[clusters.count - 1].append(stroke)
            }
            reach = max(reach, stroke.bounds.maxX)
        }
        func box(_ cluster: [InkStroke]) -> CGRect { cluster.map(\.bounds).reduce(CGRect.null) { $0.union($1) } }
        while clusters.count > maxTags {
            var best = 0
            var bestGap = CGFloat.infinity
            for i in 0..<(clusters.count - 1) {
                let between = box(clusters[i + 1]).minX - box(clusters[i]).maxX
                if between < bestGap { bestGap = between; best = i }
            }
            clusters[best] += clusters[best + 1]
            clusters.remove(at: best + 1)
        }
        return clusters.enumerated().map { index, cluster in InkTag(id: index + 1, box: box(cluster), strokeIDs: cluster.map(\.id)) }
    }
}
