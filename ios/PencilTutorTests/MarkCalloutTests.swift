import XCTest
@testable import PencilTutor

/// The hint callout grew from about 64 pt (words only) to about 120 pt (words, a gap, a 44 pt "Not a mistake" button, padding).
/// Placement must still keep all of it, button included, on screen and out of the strip the home-indicator swipe uses.
final class MarkCalloutTests: XCTestCase {
    private let size = CGSize(width: 260, height: 10 + 48 + 8 + 44 + 10)
    private let screen = CGRect(x: 0, y: 0, width: 1080, height: 810)
    private let keepOut: CGFloat = 24

    private var usable: CGRect { CGRect(x: 0, y: 0, width: screen.width, height: screen.height - keepOut) }

    func testTheTallCalloutStaysWhollyOnScreenWhateverRowTheCircleIsOn() {
        for y in stride(from: CGFloat(60), through: 780, by: 40) {
            for width in [CGFloat(200), 500, 1000] {
                let circle = CGRect(x: 40, y: y, width: width, height: 56)
                let origin = CalloutPlacement.origin(circle: circle, visible: usable, size: size)
                XCTAssertGreaterThanOrEqual(origin.x, 2, "circle at y \(y), width \(width)")
                XCTAssertGreaterThanOrEqual(origin.y, 2, "circle at y \(y), width \(width)")
                XCTAssertLessThanOrEqual(origin.x + size.width, usable.maxX - 2, "circle at y \(y), width \(width)")
                XCTAssertLessThanOrEqual(origin.y + size.height, usable.maxY - 2,
                                         "the button's bottom edge stays above the home-indicator strip (circle at y \(y), width \(width))")
            }
        }
    }

    func testAWideCircleNearTheBottomPutsTheCalloutAboveItSoTheButtonIsNotUnderTheSwipeZone() {
        let circle = CGRect(x: 300, y: 740, width: 760, height: 60)
        let origin = CalloutPlacement.origin(circle: circle, visible: usable, size: size)
        XCTAssertLessThan(origin.y + size.height, circle.minY, "above the circle")
        XCTAssertLessThanOrEqual(origin.y + size.height, screen.maxY - keepOut)
    }

    /// A wide circled line with 240 pt left on its right: the callout narrows to fit beside it rather than dropping onto the next line.
    func testANarrowGapBesideTheCircleBeatsCoveringTheNextLine() {
        let usable = CGRect(x: 0, y: 0, width: 810, height: 1000)
        let circle = CGRect(x: 60, y: 400, width: 500, height: 80)
        let placed = CalloutPlacement.frame(circle: circle, visible: usable, height: 120)
        XCTAssertGreaterThanOrEqual(placed.minX, circle.maxX, "beside the circle, not below it")
        XCTAssertGreaterThanOrEqual(placed.width, 200)
        XCTAssertLessThan(placed.width, 260, "narrowed to fit")
        XCTAssertLessThanOrEqual(placed.maxX, usable.maxX - 2, "still wholly on screen")
    }

    /// No room beside it: below the circle, hugging the right edge, where lines usually end.
    func testWithNoRoomBesideItTheCalloutGoesBelowAgainstTheRightEdge() {
        let usable = CGRect(x: 0, y: 0, width: 810, height: 1000)
        let circle = CGRect(x: 60, y: 400, width: 680, height: 80)
        let placed = CalloutPlacement.frame(circle: circle, visible: usable, height: 120)
        XCTAssertGreaterThan(placed.minY, circle.maxY, "below the circle")
        XCTAssertEqual(placed.maxX, usable.maxX - 2, accuracy: 0.5, "against the right edge")
        XCTAssertEqual(placed.width, 260)
    }

    /// A correction's replacement sits just outside the circle, where the callout goes (the card is drawn over the tutor's ink): the card starts to the
    /// right of it instead.
    func testTheCalloutStartsRightOfACorrectionBesideTheCircleSoItNeverCoversIt() {
        let usable = CGRect(x: 0, y: 0, width: 1180, height: 820)
        let circle = CGRect(x: 200, y: 400, width: 300, height: 90)
        let plain = CalloutPlacement.frame(circle: circle, visible: usable, height: 120)
        XCTAssertEqual(plain.minX, circle.maxX + 8, accuracy: 0.01)
        let correction = CGRect(x: 380, y: 410, width: 170, height: 60)   // strike, arrow and replacement, reaching past the circle's right edge
        let moved = CalloutPlacement.frame(circle: circle, visible: usable, height: 120, avoiding: [correction])
        XCTAssertGreaterThanOrEqual(moved.minX, correction.maxX + 8)
        XCTAssertFalse(moved.intersects(correction))
        XCTAssertGreaterThanOrEqual(moved.width, 200)
        XCTAssertLessThanOrEqual(moved.maxX, usable.maxX - 2, "still wholly on screen")
        let elsewhere = CalloutPlacement.frame(circle: circle, visible: usable, height: 120, avoiding: [CGRect(x: 100, y: 100, width: 50, height: 50)])
        XCTAssertEqual(elsewhere, plain, "ink that is not under the card changes nothing")
    }

    func testWhenACorrectionLeavesNoRoomBesideTheCircleTheCalloutGoesWhereItWentBefore() {
        let usable = CGRect(x: 0, y: 0, width: 810, height: 1000)
        let circle = CGRect(x: 60, y: 400, width: 500, height: 80)
        let correction = CGRect(x: 500, y: 410, width: 150, height: 60)   // the card would have 150 pt left of it: under the 200 pt minimum
        let moved = CalloutPlacement.frame(circle: circle, visible: usable, height: 120, avoiding: [correction])
        XCTAssertGreaterThan(moved.minY, circle.maxY, "the old no-room rule: below the circle")
        XCTAssertEqual(moved.maxX, usable.maxX - 2, accuracy: 0.5, "against the right edge")
        XCTAssertEqual(moved.width, 260)
    }

    func testAMarkKeepsItsIdentityAndInkWhenThePageMoves() {
        let ink = InkIdentity(strokes: [InkStroke(id: 0, bounds: CGRect(x: 10, y: 10, width: 100, height: 20),
                                                  createdAt: Date(timeIntervalSinceReferenceDate: 5))])
        let mark = Mark(lineIndex: 2, box: CGRect(x: 0, y: 0, width: 200, height: 50), hint: "h", inkSignature: "10,10,100,20",
                        inkIdentity: ink, requestID: "r1", model: "m1")
        let moved = mark.moved(by: CGSize(width: 2700, height: 0))
        XCTAssertEqual(moved.id, mark.id, "the on-screen button and the voice bookkeeping follow the same mark")
        XCTAssertEqual(moved.inkIdentity, ink)
        XCTAssertEqual(moved.requestID, "r1")
        XCTAssertEqual(moved.model, "m1")
    }
}
