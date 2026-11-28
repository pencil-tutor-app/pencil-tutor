import PencilKit
import XCTest
@testable import PencilTutor

/// The tutor's pen: how long a step takes, that the times run forward and end on the duration, the strike through tagged ink, the pieces a
/// line of the student's ink is cut into (the tags under it), and the tutor's page: stable numbers, clear, a move with the page, and
/// what a consult is told. Pure data plus a real PencilKit drawing; no canvas on screen, no sound.
@MainActor
final class TutorInkPlanTests: XCTestCase {
    private var table: TutorGlyphTable!

    override func setUpWithError() throws {
        table = try XCTUnwrap(TutorGlyphTable.bundled)
    }

    private func plan(_ text: String, at origin: CGPoint = CGPoint(x: 100, y: 100)) -> TutorInkPlan {
        TutorInkScribe.plan(text: text, cap: 24, maxWidth: 1000, origin: origin, table: table)
    }

    // MARK: - Pace

    func testAFortyCharacterStepTakesBetweenTwoAndFourSeconds() {
        let step = plan("Subtract 3 from both sides: 3x = 12")
        XCTAssertEqual("Subtract 3 from both sides: 3x = 12".count, 35)
        XCTAssertEqual(plan(String(repeating: "x", count: 40)).duration, 3.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(step.duration, 2)
        XCTAssertLessThanOrEqual(step.duration, 4)
        XCTAssertEqual(plan("x").duration, TutorInkScribe.minSeconds, "never under the floor")
        XCTAssertEqual(plan(String(repeating: "x", count: 400)).duration, TutorInkScribe.maxSeconds, "never over the ceiling")
    }

    func testTimesRunForwardAndTheLastStrokeEndsOnTheDuration() {
        let step = plan("2x + 3 = 11, so 2x = 8")
        var last = -1.0
        for stroke in step.strokes {
            XCTAssertEqual(stroke.points.count, stroke.times.count)
            XCTAssertEqual(stroke.points.count, stroke.forces.count)
            XCTAssertGreaterThanOrEqual(stroke.start, last, "a stroke starts after the one before it")
            for (a, b) in zip(stroke.times, stroke.times.dropFirst()) { XCTAssertGreaterThanOrEqual(b, a) }
            last = stroke.end
        }
        XCTAssertEqual(last, step.duration, accuracy: 0.001)
    }

    func testTheBoxCoversEveryPointAndStartsAtTheOrigin() {
        let step = plan("x^2 + [1 2; 3 4] = √(x + 1)", at: CGPoint(x: 300, y: 500))
        for stroke in step.strokes { for point in stroke.points { XCTAssertTrue(step.box.insetBy(dx: -0.01, dy: -0.01).contains(point)) } }
        XCTAssertEqual(step.box.minX, 300, accuracy: 6)
        XCTAssertLessThan(step.box.minY, 500, "the writing rises above its baseline")
    }

    func testAStrikeIsOneStrokeThroughEachBoxLeaningALittleAndOverrunningItOnBothSides() {
        let box = CGRect(x: 200, y: 300, width: 60, height: 40)
        let strike = TutorInkScribe.strike(through: [box, CGRect(x: 400, y: 300, width: 30, height: 40)])
        XCTAssertEqual(strike.strokes.count, 2)
        XCTAssertLessThan(strike.strokes[0].points.first!.x, box.minX)
        XCTAssertGreaterThan(strike.strokes[0].points.last!.x, box.maxX)
        XCTAssertTrue(strike.strokes[0].points.allSatisfy { $0.y > box.minY && $0.y < box.maxY }, "through the ink, not beside it")
        XCTAssertGreaterThanOrEqual(strike.strokes[1].start, strike.strokes[0].end, "left to right, one after the other")
    }

    func testASequenceWritesTheSecondPlanAfterTheFirstEnds() {
        let first = TutorInkScribe.strike(through: [CGRect(x: 0, y: 0, width: 50, height: 30)])
        let second = plan("x = 4")
        let both = TutorInkScribe.sequence(first, then: second)
        XCTAssertEqual(both.strokes.count, first.strokes.count + second.strokes.count)
        XCTAssertGreaterThan(both.strokes[first.strokes.count].start, first.duration)
        XCTAssertEqual(both.duration, first.duration + 0.15 + second.duration, accuracy: 0.001)
        XCTAssertEqual(both.strokes.last!.end, both.duration, accuracy: 0.001)
    }

    func testAPlanMovesAsAWholeWithoutChangingItsTimes() {
        let step = plan("x = 4")
        let moved = step.moved(by: CGSize(width: 2900, height: 0))
        XCTAssertEqual(moved.box.minX, step.box.minX + 2900, accuracy: 0.001)
        XCTAssertEqual(moved.strokes.first?.times, step.strokes.first?.times)
        XCTAssertEqual(moved.strokes.first!.points[0].x, step.strokes.first!.points[0].x + 2900, accuracy: 0.001)
    }

    // MARK: - Tags under a flagged line

    private func stroke(_ id: Int, _ x: CGFloat, _ w: CGFloat, y: CGFloat = 100, h: CGFloat = 40) -> InkStroke {
        InkStroke(id: id, bounds: CGRect(x: x, y: y, width: w, height: h), createdAt: Date(timeIntervalSince1970: 0))
    }

    private func line(_ ids: [Int], width: CGFloat = 200, height: CGFloat = 40) -> InkLine {
        InkLine(index: 1, box: CGRect(x: 0, y: 100, width: width, height: height), strokeIDs: ids, lastStrokeAt: Date(timeIntervalSince1970: 0), isSideCalculation: false)
    }

    func testALineIsCutAtItsGapsIntoNumberedPiecesLeftToRight() {
        let strokes = [stroke(0, 0, 10), stroke(1, 14, 10), stroke(2, 80, 10), stroke(3, 160, 20), stroke(4, 184, 8)]
        let tags = InkTagger.tags(for: line([0, 1, 2, 3, 4], width: 192), strokes: strokes)
        XCTAssertEqual(tags.map(\.id), [1, 2, 3])
        XCTAssertEqual(tags.map(\.strokeIDs), [[0, 1], [2], [3, 4]], "the digits of a number stay together, the words apart")
        XCTAssertEqual(tags[0].box, CGRect(x: 0, y: 100, width: 24, height: 40))
    }

    func testStrokesFromAnotherLineAreNotTaggedAndAFractionStaysOnePiece() {
        // A stacked fraction: three strokes over the same x range, at three heights.
        let strokes = [stroke(0, 0, 40, y: 100, h: 14), stroke(1, 0, 40, y: 118, h: 4), stroke(2, 4, 30, y: 126, h: 14), stroke(3, 60, 10), stroke(9, 20, 10, y: 300)]
        let tags = InkTagger.tags(for: line([0, 1, 2, 3]), strokes: strokes)
        XCTAssertEqual(tags.map(\.strokeIDs), [[0, 1, 2], [3]], "the fraction is one piece; the stroke of another line is not in either")
    }

    func testMoreThanTwelvePiecesAreJoinedWhereTheyAreClosestAndNothingIsDropped() {
        let strokes = (0..<30).map { stroke($0, CGFloat($0) * 30 + ($0 % 5 == 0 ? 0 : 6), 10) }
        let tags = InkTagger.tags(for: line(Array(0..<30), width: 900), strokes: strokes)
        XCTAssertEqual(tags.count, InkTagger.maxTags)
        XCTAssertEqual(tags.flatMap(\.strokeIDs).sorted(), Array(0..<30), "every stroke is in exactly one tag")
        XCTAssertEqual(tags.map(\.id), Array(1...12))
    }

    func testATagMovesWithThePageAndConvertsToPictureWholePixels() {
        let tag = InkTag(id: 2, box: CGRect(x: 3100, y: 3200, width: 60, height: 40), strokeIDs: [4])
        XCTAssertEqual(tag.moved(by: CGSize(width: 100, height: 0)).box.minX, 3200)
        let wire = tag.wire(region: CGRect(x: 3000, y: 3000, width: 1180, height: 820), scale: 0.5)
        XCTAssertEqual(wire, TeachTagWire(id: 2, x: 50, y: 100, w: 30, h: 20))
    }

    // MARK: - The tutor's page

    func testTheTutorsPageNumbersLinesStablyAndTellsAConsultTheirText() async {
        let page = TutorInkPage(timeScale: 500)
        XCTAssertTrue(page.isEmpty)
        XCTAssertEqual(page.nextNumber, 1)
        for (index, text) in ["one", "two", "three"].enumerated() {
            let outcome = await page.write(kind: index == 2 ? .answer : .step, text: text, plan: plan(text, at: CGPoint(x: 100, y: 100 + CGFloat(index) * 60)))
            if case .finished = outcome {} else { XCTFail("line \(index + 1) was not written: \(outcome)") }
        }
        XCTAssertEqual(page.lines.map(\.id), [1, 2, 3])
        XCTAssertEqual(page.tutorWrote(), [TutorWroteWire(n: 1, kind: "step", text: "one"), TutorWroteWire(n: 2, kind: "step", text: "two"),
                                           TutorWroteWire(n: 3, kind: "answer", text: "three")])
        XCTAssertGreaterThan(page.strokeCount, 5)
        XCTAssertEqual(page.drawing.strokes.count, page.strokeCount, "once written, every stroke is in the drawing")
        XCTAssertNotNil(page.bounds)
    }

    func testTheTutorWroteListKeepsTheNewest24AndTheirNumbersAndCapsEachAt200Characters() async {
        let page = TutorInkPage(timeScale: 5_000)
        for _ in 1...26 { await page.write(kind: .step, text: String(repeating: "y", count: 260), plan: plan("y")) }
        let wrote = page.tutorWrote()
        XCTAssertEqual(wrote.count, 24)
        XCTAssertEqual(wrote.first?.n, 3)
        XCTAssertEqual(wrote.last?.n, 26)
        XCTAssertTrue(wrote.allSatisfy { $0.text.count == 200 })
    }

    func testClearingWhileALineIsBeingWrittenStopsThePenAndLeavesNothing() async {
        let page = TutorInkPage(timeScale: 1)
        let writing = Task { await page.write(kind: .step, text: String(repeating: "x", count: 60), plan: plan(String(repeating: "x", count: 60))) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(page.isWriting)
        let was = page.clear()
        XCTAssertEqual(was.lines, 1)
        let outcome = await writing.value
        XCTAssertEqual(outcome, .interrupted)
        XCTAssertFalse(page.isWriting)
        XCTAssertTrue(page.isEmpty)
        XCTAssertEqual(page.drawing.strokes.count, 0)
        XCTAssertEqual(page.nextNumber, 1)
    }

    func testTheLineBeingWrittenMovesWithThePageSoThePenCarriesOnWhereItWas() async {
        let page = TutorInkPage(timeScale: 1)
        let step = plan(String(repeating: "x", count: 50), at: CGPoint(x: 200, y: 200))
        let writing = Task { await page.write(kind: .step, text: "xxxx", plan: step) }
        try? await Task.sleep(nanoseconds: 400_000_000)
        page.translate(by: CGSize(width: 2900, height: 100))
        let outcome = await writing.value
        if case .finished = outcome {} else { XCTFail("the line finished after the move: \(outcome)") }
        XCTAssertEqual(page.lines[0].plan.box.minX, step.box.minX + 2900, accuracy: 0.001)
        let drawn = page.drawing.strokes.map(\.renderBounds).reduce(CGRect.null) { $0.union($1) }
        XCTAssertGreaterThan(drawn.minX, 3000, "every stroke, the ones written before the move too, is at the new coordinates")
        XCTAssertEqual(page.drawing.strokes.count, step.strokes.count)
    }
}
