import PencilKit
import XCTest
@testable import PencilTutor

/// The three defects of the first silent run on the iPad, as layout tests on the la-02 page:
///  1. tall steps overlapped (a step was placed one fixed pitch below the baseline of the step above, but a three-row matrix rises 64 pt above its
///     baseline): no two steps' ink boxes touch, and the gap is real;
///  2. a long step ran off the right edge (a step 937 pt wide in a 952 pt measure, then the page was scrolled sideways): nothing is past the right
///     edge at 1080 pt, 800 pt or 600 pt, a matrix goes to the next row when it does not fit, and a piece wider than the line is made smaller, never
///     below 16 pt;
///  3. corrections were too small: the replacement is as tall as the struck ink (80 to 120 percent), and the strike is as thick as the student's pen.
/// Pure arithmetic and layout: no canvas, no sound.
final class TutorInkFlowTests: XCTestCase {
    private var table: TutorGlyphTable!

    override func setUpWithError() throws {
        table = try XCTUnwrap(TutorGlyphTable.bundled)
    }

    /// The la-02 solution flowed down a page the way the session does it: left-aligned, each step's ink top a gap below the ink bottom above.
    private func flow(width: CGFloat, left: CGFloat = 3080) -> (plans: [TutorInkPlan], visible: CGRect) {
        let visible = CGRect(x: 3000, y: 3000, width: width, height: 810)
        var plans: [TutorInkPlan] = []
        var bottom: CGFloat?
        for line in La02Fixture.lines {
            let top = TutorInkFlow.top(after: bottom, firstTop: 3100, cap: 24)
            let plan = TutorInkFlow.step(text: line.text, prefix: line.prefix, cap: 24, left: left, top: top, visible: visible, table: table)
            plans.append(plan)
            bottom = max(bottom ?? 0, plan.box.maxY)
        }
        return (plans, visible)
    }

    // MARK: - 1. Tall steps do not overlap

    func testNoTwoLa02StepsOverlapAndEachStepStartsAGapBelowTheRealInkOfThePreviousOne() {
        for width in [CGFloat(1080), 800, 600] {
            let (plans, _) = flow(width: width)
            XCTAssertEqual(plans.count, 8)
            for i in 0..<plans.count {
                for j in (i + 1)..<plans.count {
                    XCTAssertFalse(plans[i].box.intersects(plans[j].box), "width \(width): step \(i + 1) and step \(j + 1) overlap: \(plans[i].box) \(plans[j].box)")
                }
            }
            for (above, below) in zip(plans, plans.dropFirst()) {
                XCTAssertGreaterThanOrEqual(below.box.minY - above.box.maxY, CGFloat(TutorInkFlow.gapShare * 24) - 0.5,
                                            "width \(width): a gap of real ink, not a pitch from a baseline")
            }
        }
    }

    func testTheMatrixStepsAreTallAndStillClearTheStepAboveWhichAFixedPitchDidNot() {
        let (plans, _) = flow(width: 1080)
        // Steps 1 to 4 hold a three-row matrix: their ink is much taller than a line of text, and that is what the old pitch ignored.
        for step in 0..<4 { XCTAssertGreaterThan(plans[step].box.height, 60, "step \(step + 1) holds a matrix") }
        XCTAssertGreaterThan(plans[3].box.minY, plans[2].box.maxY, "the last row of step 3's matrix is above the first row of step 4's")
        XCTAssertGreaterThan(plans[2].box.minY, plans[1].box.maxY, "and step 2's matrix does not hang down into step 3")
    }

    // MARK: - 2. Nothing runs off the right edge

    func testNothingOfTheLa02PageIsPastTheRightEdgeAtAnyWidthAndMatricesMoveToTheNextRowWhenTheyDoNotFit() {
        for width in [CGFloat(1080), 800, 600] {
            let (plans, visible) = flow(width: width)
            let edge = visible.maxX - TutorInkFlow.rightMargin
            for (index, plan) in plans.enumerated() {
                XCTAssertLessThanOrEqual(plan.box.maxX, edge + 0.5, "width \(width): step \(index + 1) ends at \(plan.box.maxX), past \(edge)")
                XCTAssertGreaterThanOrEqual(plan.box.minX, visible.minX, "width \(width): step \(index + 1) starts on screen")
                XCTAssertFalse(plan.overflows, "width \(width): step \(index + 1) fits")
                XCTAssertGreaterThanOrEqual(plan.cap, TutorInkFlow.minimumCap, "never shrunk below a readable size")
                XCTAssertEqual(plan.cap, 24, accuracy: 0.001, "and these steps do not need shrinking, they wrap")
            }
        }
        let narrow = flow(width: 800).plans
        XCTAssertEqual(narrow[1].rows, 2, "step 2 (the long one) puts its matrix on the next row at 800 pt")
        XCTAssertEqual(flow(width: 1080).plans[1].rows, 1, "and keeps it on one row at 1080 pt, ending clear of the edge")
    }

    func testAMatrixWiderThanTheLineIsMadeSmallerNeverClippedAndNeverBelowSixteenPoints() {
        let wide = "Augmented matrix: [1 1 1 1 1 1 | 6; 2 −1 1 3 4 5 | 3; 1 2 −1 2 3 4 | 2]"
        let visible = CGRect(x: 3000, y: 3000, width: 420, height: 810)
        let fitted = TutorInkFlow.step(text: wide, prefix: "1.", cap: 24, left: 3040, top: 3100, visible: visible, table: table)
        XCTAssertLessThan(fitted.cap, 24, "made smaller to fit")
        XCTAssertGreaterThanOrEqual(fitted.cap, TutorInkFlow.minimumCap)
        XCTAssertFalse(fitted.overflows)
        XCTAssertLessThanOrEqual(fitted.box.maxX, visible.maxX - TutorInkFlow.rightMargin + 0.5)

        let tiny = CGRect(x: 3000, y: 3000, width: 300, height: 810)
        let floorHit = TutorInkFlow.step(text: wide, prefix: "1.", cap: 24, left: 3040, top: 3100, visible: tiny, table: table)
        XCTAssertEqual(floorHit.cap, TutorInkFlow.minimumCap, accuracy: 0.001, "not smaller than the floor")
        XCTAssertTrue(floorHit.overflows, "and said so when even the floor does not fit, so the page can scroll to show the left end")
    }

    func testTheRevealScrollsOnlyAsFarAsItMustAndNeverJumpsSideways() {
        let viewport = CGSize(width: 1080, height: 810)
        let content = CGSize(width: 8000, height: 8000)
        let offset = CGPoint(x: 3000, y: 3000)
        // A box inside the screen: nothing moves.
        XCTAssertNil(PageGeometry.offsetToRevealInk(box: CGRect(x: 3078, y: 3300, width: 900, height: 200), offset: offset, zoom: 1, viewport: viewport, contentSize: content))
        // One that starts 2 pt inside the old allowance (the case that re-centred the page): still nothing sideways.
        let touchingTheLeft = CGRect(x: 3078, y: 3300, width: 700, height: 100)
        XCTAssertNil(PageGeometry.offsetToRevealInk(box: touchingTheLeft, offset: offset, zoom: 1, viewport: viewport, contentSize: content))
        // Below the screen: scrolls down just far enough to show the bottom 24 pt clear of the edge, and not a point sideways.
        let below = PageGeometry.offsetToRevealInk(box: CGRect(x: 3078, y: 3700, width: 700, height: 300), offset: offset, zoom: 1, viewport: viewport, contentSize: content)
        XCTAssertEqual(below?.x, 3000)
        XCTAssertEqual(below?.y ?? 0, 4000 + 24 - 810, accuracy: 0.5)
        // Off the right edge: scrolls right just far enough; a box wider than the screen shows its left end.
        let rightward = PageGeometry.offsetToRevealInk(box: CGRect(x: 3500, y: 3300, width: 700, height: 100), offset: offset, zoom: 1, viewport: viewport, contentSize: content)
        XCTAssertEqual(rightward?.x ?? 0, 4200 + 24 - 1080, accuracy: 0.5)
        let tooWide = PageGeometry.offsetToRevealInk(box: CGRect(x: 3100, y: 3300, width: 1500, height: 100), offset: offset, zoom: 1, viewport: viewport, contentSize: content)
        XCTAssertEqual(tooWide?.x ?? 0, 3100 - 24, accuracy: 0.5)
    }

    // MARK: - 3. Corrections are as big as what they correct

    private func writingBox(of correction: TutorInkFlow.Correction) -> CGRect {
        TutorInkScribe.bounds(of: correction.writing.strokes.map(\.points)) ?? .null
    }

    func testTheReplacementIsAsTallAsTheStruckInkWhateverItsSize() {
        let visible = CGRect(x: 3000, y: 3000, width: 1080, height: 810)
        for height in [CGFloat(22), 38, 55, 70, 90] {
            let struck = CGRect(x: 3200, y: 3300, width: 40, height: height)
            // A fraction is 2.4 times as tall as its cap, so it only gets within range where the struck ink is tall enough for the 16 pt floor.
            for text in ["2", "x = 4", "144"] + (height >= 45 ? ["−3/2"] : []) {
                let correction = TutorInkFlow.correction(struck: [struck], typicalHeight: height, replacement: text, penWidth: 3, visible: visible, table: table)
                let ratio = writingBox(of: correction).height / max(height, TutorInkFlow.minimumCap)
                XCTAssertGreaterThanOrEqual(ratio, 0.8, "'\(text)' over a struck height of \(height): \(ratio)")
                XCTAssertLessThanOrEqual(ratio, 1.2, "'\(text)' over a struck height of \(height): \(ratio)")
                XCTAssertEqual(struck.minY - writingBox(of: correction).maxY, TutorInkFlow.correctionGap + 3, accuracy: 1.0, "written just above the struck ink, with a 3 pt pen's width and the gap between")
                XCTAssertEqual(writingBox(of: correction).minX, struck.minX, accuracy: 1.0, "starting over it")
            }
        }
    }

    func testASignOrADotIsAnsweredAtTheHeightOfTheLinesOwnWritingNotAsASpeck() {
        let visible = CGRect(x: 3000, y: 3000, width: 1080, height: 810)
        let minus = CGRect(x: 3200, y: 3318, width: 30, height: 5)
        let correction = TutorInkFlow.correction(struck: [minus], typicalHeight: 40, replacement: "+", penWidth: 3, visible: visible, table: table)
        XCTAssertGreaterThan(writingBox(of: correction).height, 25, "a plus the size of the line's digits, not of the 5 pt minus it replaces")
    }

    func testTheStrikeAndTheReplacementAreAsThickAsTheStudentsPenOrTheTutorsWhicheverIsLarger() {
        let visible = CGRect(x: 3000, y: 3000, width: 1080, height: 810)
        let struck = CGRect(x: 3200, y: 3300, width: 40, height: 38)
        let thick = TutorInkFlow.correction(struck: [struck], typicalHeight: 38, replacement: "2", penWidth: max(TutorInkPage.penWidth, 7), visible: visible, table: table)
        XCTAssertTrue(thick.plan.strokes.allSatisfy { $0.width == 7 }, "a student with a 7 pt pen: the tutor writes with 7 pt")
        XCTAssertEqual(thick.strike.strokes.first?.width, 7)
        let thin = TutorInkFlow.correction(struck: [struck], typicalHeight: 38, replacement: "2", penWidth: max(TutorInkPage.penWidth, 1.5), visible: visible, table: table)
        XCTAssertTrue(thin.plan.strokes.allSatisfy { $0.width == TutorInkPage.penWidth }, "a finer student pen: the tutor's normal width")
    }

    func testTheStrikeRunsFromJustLeftOfTheInkToJustRightOfItThroughTheMiddle() {
        let struck = CGRect(x: 3200, y: 3300, width: 40, height: 38)
        let strike = TutorInkScribe.strike(through: [struck], penWidth: 7)
        let points = strike.strokes[0].points
        XCTAssertLessThan(points.first!.x, struck.minX)
        XCTAssertGreaterThan(points.last!.x, struck.maxX)
        XCTAssertTrue(points.allSatisfy { abs($0.y - struck.midY) < struck.height * 0.2 }, "through the middle of the ink")
    }
}
