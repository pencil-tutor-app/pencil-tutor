import XCTest
@testable import PencilTutor

/// Where a correction's replacement goes (TutorInkPlacement), on la-01's planted-slip page (the page where the "2" written above the struck "3" landed
/// on the "=" of "3x = 6", device QA 2026-11-29) and on the same page with the lines pressed closer or pulled apart:
///  1. above the struck ink when the gap to the ink above (every stroke, not the line boxes) fits it at 80 to 100 percent of the struck height;
///  2. else on the struck ink's line, to its right, level with it, with a short arrow from the strike;
///  3. else past the last ink of the line, with an arrow when one can be drawn without crossing ink;
/// and never on top of any other ink, the tutor's own included, nor astride the red circle. Pure arithmetic and layout: no canvas, no sound.
final class TutorInkPlacementTests: XCTestCase {
    private var table: TutorGlyphTable!
    private let visible = CGRect(x: 0, y: 0, width: 1080, height: 810)
    /// The least clear space between the tutor's ink and any other ink that counts as "not touching", in points (the real gaps are 5 and more).
    private let atLeast: CGFloat = 2

    override func setUpWithError() throws {
        table = try XCTUnwrap(TutorGlyphTable.bundled)
    }

    private func correct(_ page: La01Page, tag: Int? = nil, replacement: String = "2", ground: TutorInkGround? = nil) -> (correction: TutorInkFlow.Correction, struck: InkTag) {
        let struck = tag.map { page.tags[$0] } ?? page.tags[page.tags.count - 1]
        let correction = TutorInkFlow.correction(struck: [struck.box], typicalHeight: TutorInkFlow.typicalHeight(of: page.tags), replacement: replacement,
                                                 penWidth: La01Page.pen, visible: visible, ground: ground ?? page.ground(excluding: struck), table: table)
        return (correction, struck)
    }

    // MARK: - la-01 as planted

    func testOnLa01TheTwoGoesBesideTheStruckThreeWithAnArrowAndTouchesNoOtherStroke() throws {
        let page = try La01Page()
        XCTAssertEqual(page.tags.count, 3, "x, =, 3")
        let (correction, struck) = correct(page)

        // What the iPad showed: with nothing to check against, the "2" goes above the "3", onto the line above.
        let before = correct(page, ground: .empty)
        XCTAssertEqual(before.correction.place, .above)
        XCTAssertLessThan(page.clearance(of: before.correction.writing, excluding: struck), 0, "the old placement lands on the ink of the line above")

        XCTAssertEqual(correction.place, .right, "26 pt of room above the 39 pt \"3\": not enough for a \"2\" of 80 percent or more")
        XCTAssertGreaterThan(correction.writing.box.minX, struck.box.maxX, "to the right of the struck ink")
        XCTAssertEqual(correction.writing.box.midY, struck.box.midY, accuracy: 1.5, "level with it")
        let ratio = correction.writing.box.height / struck.box.height
        XCTAssertGreaterThanOrEqual(ratio, 0.8)
        XCTAssertLessThanOrEqual(ratio, 1.2)
        XCTAssertGreaterThanOrEqual(page.clearance(of: correction.writing, excluding: struck), atLeast, "no overlap with any other stroke")
        let arrow = try XCTUnwrap(correction.arrow, "a short arrow from the strike to it")
        XCTAssertGreaterThanOrEqual(page.clearance(of: arrow, excluding: struck), atLeast)
        let strikeEnd = try XCTUnwrap(correction.strike.strokes.compactMap(\.points.last).max { $0.x < $1.x })
        XCTAssertEqual(try XCTUnwrap(arrow.strokes.first?.points.first).x, strikeEnd.x, accuracy: 3, "it leaves from where the strike ends")
        XCTAssertLessThan(arrow.box.maxX, correction.writing.box.minX, "and stops short of the replacement")
        XCTAssertTrue(correction.plan.strokes.allSatisfy { $0.width == La01Page.pen }, "all in the student's pen width")
        XCTAssertEqual(correction.plan.strokes.count, correction.strike.strokes.count + arrow.strokes.count + correction.writing.strokes.count)

        // Not astride the red circle: its outline is nowhere near the replacement's ink.
        for ring in page.ground(excluding: struck).circleOutline {
            let point = [CGPoint(x: ring.midX, y: ring.midY)]
            for stroke in correction.writing.strokes {
                XCTAssertGreaterThan(La01Page.distance(point + point, stroke.points), La01Page.pen / 2 + 1.5)
            }
        }
    }

    // MARK: - Tight lines

    func testEveryGapBetweenTheLinesFromFourToOneTwentyPointsKeepsTheReplacementAndTheArrowOffAllOtherInk() throws {
        for gap in [4, 8, 12, 20, 32.3, 44, 52, 70, 120] as [CGFloat] {
            let page = try La01Page(gap: gap)
            XCTAssertEqual(page.tags.count, 3, "gap \(gap)")
            let (correction, struck) = correct(page)
            XCTAssertGreaterThanOrEqual(page.clearance(of: correction.writing, excluding: struck), atLeast, "gap \(gap): the \(correction.place.rawValue) placement touches ink")
            if let arrow = correction.arrow {
                XCTAssertGreaterThanOrEqual(page.clearance(of: arrow, excluding: struck), atLeast, "gap \(gap): the arrow crosses ink")
            }
            let ratio = correction.writing.box.height / struck.box.height
            XCTAssertGreaterThanOrEqual(ratio, 0.8, "gap \(gap)")
            XCTAssertLessThanOrEqual(ratio, 1.2, "gap \(gap)")
            if correction.place == .above {
                XCTAssertGreaterThanOrEqual(correction.heightShare, 0.8, "gap \(gap)")
                XCTAssertNil(correction.arrow, "above needs no arrow")
            }
        }
        let roomy = correct(try La01Page(gap: 120))
        XCTAssertEqual(roomy.correction.place, .above, "plenty of room: just above, as before")
        XCTAssertEqual(roomy.correction.heightShare, 1)
        let tight = correct(try La01Page(gap: 4))
        XCTAssertEqual(tight.correction.place, .right, "lines 4 pt apart: beside it")
        XCTAssertNotNil(tight.correction.arrow)
    }

    func testAGapJustBigEnoughGetsASlightlySmallerReplacementAboveNotAnArrow() throws {
        var shares: Set<Double> = []
        for gap in stride(from: 36.0, through: 70.0, by: 2.0) {
            let (correction, _) = correct(try La01Page(gap: CGFloat(gap)))
            if correction.place == .above { shares.insert(correction.heightShare) }
        }
        XCTAssertTrue(shares.contains(1), "a roomy gap takes the full height")
        XCTAssertTrue(shares.contains(where: { $0 < 1 && $0 >= 0.8 }), "a gap in between takes 90 or 80 percent: \(shares.sorted())")
    }

    // MARK: - Beside, and in the margin

    func testAStrikeInTheMiddleOfATightLineGoesPastTheLastInkAndNeverCrossesInkToGetThere() throws {
        let page = try La01Page(gap: 4)
        let (correction, struck) = correct(page, tag: 1, replacement: "5")   // the "=" of "x = 3": the "3" is in the way on its right
        XCTAssertEqual(correction.place, .margin)
        XCTAssertGreaterThan(correction.writing.box.minX, page.line.box.maxX, "past the end of the line's ink")
        XCTAssertGreaterThanOrEqual(page.clearance(of: correction.writing, excluding: struck), atLeast)
        if let arrow = correction.arrow {
            XCTAssertGreaterThanOrEqual(page.clearance(of: arrow, excluding: struck), atLeast, "an arrow that goes round the \"3\", or none")
        }
    }

    func testAStrikeAtTheStartOfATightLineIsAnsweredInTheMarginWithoutOverlap() throws {
        let page = try La01Page(gap: 4)
        let (correction, struck) = correct(page, tag: 0, replacement: "y")
        XCTAssertEqual(correction.place, .margin)
        XCTAssertGreaterThan(correction.writing.box.minX, page.line.box.maxX)
        XCTAssertGreaterThanOrEqual(page.clearance(of: correction.writing, excluding: struck), atLeast)
        if let arrow = correction.arrow { XCTAssertGreaterThanOrEqual(page.clearance(of: arrow, excluding: struck), atLeast) }
    }

    func testTheTutorsOwnInkIsInTheWayToo() throws {
        let page = try La01Page(gap: 120)
        let struck = page.tags[page.tags.count - 1]
        XCTAssertEqual(correct(page).correction.place, .above)
        // A step the tutor wrote earlier sits right over the "3".
        let step = CGRect(x: struck.box.minX - 10, y: struck.box.minY - 70, width: 120, height: 40)
        let (correction, _) = correct(page, ground: page.ground(excluding: struck, extra: [step]))
        XCTAssertNotEqual(correction.place, .above)
        XCTAssertFalse(correction.writing.box.intersects(step))
        XCTAssertGreaterThan(correction.writing.box.minX, page.circle.maxX, "outside the red circle, not astride it")
    }

    func testWithNothingElseOnThePageTheReplacementIsJustAboveAsItAlwaysWas() throws {
        let struck = CGRect(x: 3200, y: 3300, width: 40, height: 38)
        let correction = TutorInkFlow.correction(struck: [struck], typicalHeight: 38, replacement: "2", penWidth: 3, visible: CGRect(x: 3000, y: 3000, width: 1080, height: 810), table: table)
        XCTAssertEqual(correction.place, .above)
        XCTAssertEqual(correction.heightShare, 1)
        XCTAssertNil(correction.arrow)
        XCTAssertEqual(correction.plan.strokes.count, correction.strike.strokes.count + correction.writing.strokes.count)
    }

    // MARK: - The arrow

    func testAnArrowIsAShaftAndAHeadLeaningBackFromTheTipInThePensWidth() {
        let arrow = TutorInkScribe.arrow(along: [CGPoint(x: 100, y: 200), CGPoint(x: 140, y: 200)], penWidth: 6)
        XCTAssertEqual(arrow.strokes.count, 2, "shaft and head")
        let shaft = arrow.strokes[0].points
        let head = arrow.strokes[1].points
        XCTAssertEqual(shaft.first?.x ?? 0, 100, accuracy: 0.5)
        XCTAssertEqual(shaft.last?.x ?? 0, 140, accuracy: 0.5)
        XCTAssertEqual(head[head.count / 2].x, 140, accuracy: 1.5, "the head's point is the tip")
        XCTAssertLessThan(head.first?.x ?? 0, 138, "its wings lean back")
        XCTAssertLessThan(head.last?.x ?? 0, 138)
        XCTAssertNotEqual(head.first?.y ?? 0, head.last?.y ?? 0, "one wing each side")
        XCTAssertTrue(arrow.strokes.allSatisfy { $0.width == 6 })
        XCTAssertGreaterThan(arrow.duration, 0.2)
        XCTAssertLessThan(arrow.duration, 1, "a quick flick, like a strike")
    }
}
