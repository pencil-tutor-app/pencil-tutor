import Combine
import Foundation
import PencilKit
import UIKit

/// What the tutor has written on the page in its own ink: Show me how's steps and answer, and a correction (a strike through the wrong
/// term with the right one written above it). It is a second drawing above the student's, never inside it: a snapshot of the page holds
/// the student's ink only, the student cannot erase or select it, and one button clears all of it.
///
/// Every line has a stable number (1, 2, 3 ...) for as long as the page stays; the numbers and the text go to consult and ask as
/// `tutor_wrote`, so "your second line" means something. Lines are written stroke by stroke at the pace their plan says, and a line
/// counts as on the page from the moment it starts (its box already counts for the page's size, so the page makes room before the pen
/// gets there).
///
/// Every coordinate here is in page points. A page re-anchor moves them with `translate(by:)`, the same shift the student's ink gets.
@MainActor
final class TutorInkPage: ObservableObject {
    enum Kind: String {
        case step
        case answer
        case correction
    }

    struct Line: Identifiable, Equatable {
        /// Stable while the page stays, 1-based.
        let id: Int
        let kind: Kind
        let text: String
        var plan: TutorInkPlan
    }

    enum Outcome: Equatable {
        case finished(milliseconds: Int)
        /// The page was cleared, or the screen closed, while the line was being written.
        case interrupted
    }

    /// The tutor's teal. Not one of the student's four pen colours, so the two hands never look alike.
    static let inkColour = UIColor(red: 0.0, green: 0.53, blue: 0.56, alpha: 1)
    static let penWidth: CGFloat = 3

    /// What the layer above the canvas draws.
    @Published private(set) var drawing = PKDrawing() {
        didSet { drawingVersion &+= 1 }
    }
    /// Counts every time `drawing` is set, so the layer sets its canvas only when there is something new (it is asked on every scroll frame).
    private(set) var drawingVersion = 0
    /// Changes whenever a line starts, finishes, moves or goes: for views and tests that follow the page.
    @Published private(set) var revision = 0
    private(set) var lines: [Line] = []
    /// True while a line is being written: the Next button waits for it.
    @Published private(set) var isWriting = false
    /// Called the moment a line is put on the page, before its first stroke: the session grows the page and scrolls to it.
    var onLineStarted: ((Line) -> Void)?

    /// A test runs the pen faster than a person writes: 50 means 50 times quicker.
    private let timeScale: Double
    private var generation = 0
    private var activeID: Int?
    private var finished: [Int: [PKStroke]] = [:]
    private let ink = PKInk(.pen, color: TutorInkPage.inkColour)

    init(timeScale: Double = 1) {
        self.timeScale = max(timeScale, 0.01)
    }

    // MARK: - What is on the page

    var isEmpty: Bool { lines.isEmpty }
    var strokeCount: Int { lines.reduce(0) { $0 + $1.plan.strokes.count } }
    var nextNumber: Int { (lines.last?.id ?? 0) + 1 }

    /// The box around all of it, planned boxes included (so the page grows before the pen arrives); nil when there is none.
    var bounds: CGRect? {
        guard let first = lines.first?.plan.box else { return nil }
        return lines.dropFirst().reduce(first) { $0.union($1.plan.box) }
    }

    /// A box round every stroke on the page, pen width included: what a new correction keeps clear of.
    var strokeBoxes: [CGRect] {
        lines.flatMap { line in
            line.plan.strokes.compactMap { stroke in
                let half = (stroke.width > 0 ? stroke.width : Self.penWidth) / 2
                return TutorInkScribe.bounds(of: [stroke.points])?.insetBy(dx: -half, dy: -half)
            }
        }
    }

    /// The boxes of the corrections on the page (strike, arrow and replacement together): a red callout stays off them.
    var correctionBoxes: [CGRect] { lines.filter { $0.kind == .correction }.map(\.plan.box) }

    /// The text of the lines on the page for a consult or an ask: at most the 24 newest (the server's limit), numbers unchanged, at most
    /// 200 characters each.
    func tutorWrote() -> [TutorWroteWire] {
        lines.suffix(24).map { TutorWroteWire(n: $0.id, kind: $0.kind.rawValue, text: String($0.text.prefix(200))) }
    }

    // MARK: - Writing

    /// Puts a line on the page and writes it stroke by stroke. Returns when the last stroke is down, or `interrupted` if the page was
    /// cleared first. The caller picks the line's origin and builds its plan.
    @discardableResult
    func write(kind: Kind, text: String, plan: TutorInkPlan) async -> Outcome {
        let number = nextNumber
        let line = Line(id: number, kind: kind, text: text, plan: plan)
        lines.append(line)
        activeID = number
        isWriting = true
        revision += 1
        onLineStarted?(line)
        let mine = generation
        let clock = ContinuousClock()
        let began = clock.now
        let createdAt = Date()
        var finishNow = false
        while true {
            guard mine == generation, let current = lines.first(where: { $0.id == number }) else { return .interrupted }
            let elapsed = finishNow ? current.plan.duration : min(current.plan.duration, Double((clock.now - began) / .milliseconds(1)) / 1000 * timeScale)
            drawing = PKDrawing(strokes: strokesOfFinishedLines(except: number) + strokes(of: current.plan, upTo: elapsed, createdAt: createdAt))
            if elapsed >= current.plan.duration {
                finished[number] = strokes(of: current.plan, upTo: .infinity, createdAt: createdAt)
                break
            }
            try? await Task.sleep(for: .milliseconds(33))
            // A cancelled task would spin through the rest of the line without waiting: put the line down at once instead.
            if Task.isCancelled { finishNow = true }
        }
        activeID = nil
        isWriting = false
        revision += 1
        drawing = PKDrawing(strokes: strokesOfFinishedLines(except: nil))
        return .finished(milliseconds: Int((clock.now - began) / .milliseconds(1)))
    }

    /// Takes every line off the page and stops the pen. Returns how many lines and strokes there were.
    @discardableResult
    func clear() -> (lines: Int, strokes: Int) {
        let was = (lines.count, strokeCount)
        generation += 1
        lines = []
        finished = [:]
        activeID = nil
        isWriting = false
        drawing = PKDrawing()
        revision += 1
        return was
    }

    /// The page was re-anchored: everything moves by `shift`, the line being written included, so the pen carries on where it was.
    func translate(by shift: CGSize) {
        guard !lines.isEmpty, shift != .zero else { return }
        lines = lines.map { Line(id: $0.id, kind: $0.kind, text: $0.text, plan: $0.plan.moved(by: shift)) }
        finished = [:]
        drawing = PKDrawing(strokes: strokesOfFinishedLines(except: activeID))
        revision += 1
    }

    // MARK: - Strokes

    private func strokesOfFinishedLines(except skipped: Int?) -> [PKStroke] {
        lines.filter { $0.id != skipped }.flatMap { line -> [PKStroke] in
            if let cached = finished[line.id] { return cached }
            let made = strokes(of: line.plan, upTo: .infinity, createdAt: Date())
            finished[line.id] = made
            return made
        }
    }

    /// The strokes of a plan as far as the pen has got at `elapsed` seconds: whole strokes that are done, and the part of the one the pen is
    /// on.
    private func strokes(of plan: TutorInkPlan, upTo elapsed: TimeInterval, createdAt: Date) -> [PKStroke] {
        var out: [PKStroke] = []
        for stroke in plan.strokes {
            guard stroke.start <= elapsed else { break }
            if stroke.end <= elapsed {
                out.append(PenStroke.make(points: stroke.points, forces: stroke.forces, times: stroke.times, ink: ink, width: stroke.width > 0 ? stroke.width : Self.penWidth, createdAt: createdAt))
                continue
            }
            // The pen is on this one: every point it has passed, and the spot it is at now.
            var points: [CGPoint] = [], forces: [CGFloat] = [], times: [TimeInterval] = []
            for (k, time) in stroke.times.enumerated() where time <= elapsed {
                points.append(stroke.points[k]); forces.append(stroke.forces[k]); times.append(time)
            }
            if let last = times.last, points.count < stroke.points.count {
                let next = points.count
                let span = stroke.times[next] - last
                let f = span > 0 ? CGFloat((elapsed - last) / span) : 0
                let a = stroke.points[next - 1], b = stroke.points[next]
                points.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
                forces.append(stroke.forces[next]); times.append(elapsed)
            }
            if points.count >= 2 {
                out.append(PenStroke.make(points: points, forces: forces, times: times, ink: ink, width: stroke.width > 0 ? stroke.width : Self.penWidth, createdAt: createdAt))
            }
            break
        }
        return out
    }
}
