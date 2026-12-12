import PencilKit
import XCTest
@testable import PencilTutor

/// Show me how on a circled line, through the real session on a real canvas with a fake tutor: the picture and tags the request carries,
/// the strike and the right term written above the struck ink, and every way it must not draw: the page changed while it was asked
/// (decision 7), the tutor found no slip or could not check one, a bad answer, and a page re-anchor while it was being asked (decision 6).
/// The pen runs 200 times faster than a person writes. No sound.
@MainActor
final class CorrectionSessionTests: XCTestCase {
    private var directory: URL!
    private var log: SessionLog!
    private var client: FakeTutorClient!
    private var env: AppEnvironment!
    private var session: TutorSession!
    private var canvas: PKCanvasView!
    private var transport: FakeLiveTransport!
    private let epoch = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var clock = 10.0

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("correction-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = SessionLog(directory: directory)
        client = FakeTutorClient()
    }

    override func tearDown() async throws {
        session?.stop()
        session = nil
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Fixtures

    private func makeSession(live: Bool = false, width: CGFloat = 1180) async {
        transport = FakeLiveTransport()
        let liveTransport = transport!
        var factory: (@MainActor () -> LiveTransport)?
        if live { factory = { liveTransport } }
        env = AppEnvironment(forTesting: client, log: log, livePlan: live, makeLiveTransport: factory)
        env.settings.idleSeconds = 3600
        session = TutorSession(problem: Problem(id: "u3-01", promptPlain: "7x - 4 = 3x + 16"), env: env, courseSlug: "bc-math-9-unit-3", inkSpeed: 200)
        canvas = PKCanvasView(frame: CGRect(x: 0, y: 0, width: width, height: 820))
        session.attach(canvas: canvas)
        if live {
            session.begin()
            await waitUntil("the live voice connects") { self.session.voice == .live(micOn: true) }
        }
    }

    private func penStroke(x: CGFloat, y: CGFloat, at seconds: TimeInterval) -> PKStroke {
        var points: [PKStrokePoint] = []
        for step in 0..<12 {
            points.append(PKStrokePoint(location: CGPoint(x: x + CGFloat(step) * 20, y: y + CGFloat(step % 3) * 6),
                                        timeOffset: Double(step) * 0.01, size: CGSize(width: 4, height: 4),
                                        opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: epoch.addingTimeInterval(seconds)))
    }

    /// A big, thick stroke (a 7 pt pen, 36 pt tall: the size of the writing on the iPad in the first silent run), 200 pt wide.
    private func bigStroke(x: CGFloat, y: CGFloat, at seconds: TimeInterval) -> PKStroke {
        var points: [PKStrokePoint] = []
        for step in 0..<11 {
            points.append(PKStrokePoint(location: CGPoint(x: x + CGFloat(step) * 20, y: y + (step % 2 == 0 ? 0 : 36)),
                                        timeOffset: Double(step) * 0.01, size: CGSize(width: 7, height: 7), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: epoch.addingTimeInterval(seconds)))
    }

    /// Three lines: one stroke; two strokes 20 pt apart (two pieces to tag); one stroke.
    private func threeLinePage(x: CGFloat = 3100) -> [PKStroke] {
        [penStroke(x: x, y: 3100, at: 1), penStroke(x: x, y: 3200, at: 2), penStroke(x: x + 240, y: 3200, at: 3), penStroke(x: x, y: 3300, at: 4)]
    }

    private func setPage(_ strokes: [PKStroke]) {
        canvas.drawing = PKDrawing(strokes: strokes)
        session.drawingDidChange()
    }

    private func newStrokeTime() -> TimeInterval {
        clock += 1
        return clock
    }

    private func logRecords(_ type: String) -> [[String: Any]] {
        _ = log.exportURL()
        let text = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { ($0["type"] as? String) == type }
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 8, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), "timed out waiting for: \(what)")
    }

    /// The tutor circles line 2 after a look the student asked for.
    private func circleLineTwo() async {
        client.answerLooks { FakeTutorClient.interrupt(line: 2, $0) }
        session.checkMyWork()
        await waitUntil("the circle") { !self.session.marks.isEmpty }
        XCTAssertEqual(session.marks.first?.lineIndex, 2)
    }

    private func commentary() -> [(content: String, delegation: String?)] {
        transport.sent(ofType: "session.commentary.append").map { ($0["content"] as? String ?? "", $0["delegation_id"] as? String) }
    }

    // MARK: - Applied

    func testACircleMakesShowMeHowCorrectThatLineAndWriteTheStrikeAndTheRightTermAboveTheStruckInk() async throws {
        await makeSession()
        setPage(threeLinePage())
        await circleLineTwo()
        let firstPiece = canvas.drawing.strokes[1].renderBounds
        let revision = logRecords("ink_changed").count   // not read by the request; the request carries the session's own revision

        session.showMeHow()
        await waitUntil("a correct request") { self.client.correctRequests.count == 1 }
        let request = try XCTUnwrap(client.correctRequests.first)
        XCTAssertEqual(request.action, "correct")
        XCTAssertEqual(request.course, "bc-math-9-unit-3")
        XCTAssertEqual(request.problemId, "u3-01")
        XCTAssertEqual(request.flaggedLine, 2)
        XCTAssertEqual(request.tags.map(\.id), [1, 2], "one tag for each of the line's two pieces of ink")
        XCTAssertGreaterThanOrEqual(request.drawingRevision, revision)
        let picture = try XCTUnwrap(UIImage(data: try XCTUnwrap(Data(base64Encoded: request.imagePngBase64))))
        XCTAssertGreaterThan(picture.size.width, 100)
        for tag in request.tags {
            XCTAssertGreaterThanOrEqual(tag.x, 0)
            XCTAssertGreaterThanOrEqual(tag.y, 0)
            XCTAssertLessThanOrEqual(tag.x + tag.w, picture.size.width * picture.scale + 1, "tag \(tag.id) is inside the picture")
            XCTAssertLessThanOrEqual(tag.y + tag.h, picture.size.height * picture.scale + 1)
        }
        XCTAssertGreaterThan(request.tags[1].x, request.tags[0].x, "numbered left to right")

        await waitUntil("the correction is written") { self.session.tutorInk.lines.count == 1 && !self.session.tutorInk.isWriting }
        let written = try XCTUnwrap(session.tutorInk.lines.first)
        XCTAssertEqual(written.kind, .correction)
        XCTAssertEqual(written.text, "x = 4")
        XCTAssertLessThan(written.plan.box.minX, firstPiece.minX, "the strike runs past the struck ink on the left")
        XCTAssertLessThan(written.plan.box.minY, firstPiece.minY, "the right term is written above the struck ink")
        XCTAssertGreaterThan(written.plan.strokes.count, 3, "a strike and the strokes of the right term")
        XCTAssertEqual(canvas.drawing.strokes.count, 4, "the student's own ink is untouched")
        let answered = try XCTUnwrap(logRecords("correct_answered").first)
        XCTAssertEqual(answered["outcome"] as? String, "applied")
        XCTAssertEqual(answered["tags_struck"] as? Int, 1)
        XCTAssertEqual(logRecords("tutor_ink_started").first?["purpose"] as? String, "correction")
        XCTAssertEqual(client.solveRequests.count, 0, "a circled line is corrected, not solved from the top")
        XCTAssertEqual(session.tutorInk.tutorWrote(), [TutorWroteWire(n: 1, kind: "correction", text: "x = 4")])
    }

    /// The second silent run on the iPad (2026-11-29): with the lines this close the "2" written above the struck "3" landed on the "=" of the line above.
    /// Now the replacement goes beside the struck ink, with an arrow from the strike, and touches no other stroke.
    func testOnTightLinesTheReplacementIsWrittenBesideTheStruckInkWithAnArrowAndNeverOnOtherInk() async throws {
        await makeSession()
        setPage([bigStroke(x: 3100, y: 3100, at: 1), bigStroke(x: 3100, y: 3170, at: 2), bigStroke(x: 3100, y: 3240, at: 3)])
        await circleLineTwo()
        let above = canvas.drawing.strokes[0].renderBounds, struckBox = canvas.drawing.strokes[1].renderBounds, below = canvas.drawing.strokes[2].renderBounds
        XCTAssertLessThan(struckBox.minY - above.maxY, 50, "the lines are close (34 pt on CI): no room above for a replacement as tall as the struck ink")

        session.showMeHow()
        await waitUntil("the correction is written") { self.session.tutorInk.lines.count == 1 && !self.session.tutorInk.isWriting }
        let written = try XCTUnwrap(session.tutorInk.lines.first)
        let placed = try XCTUnwrap(logRecords("correction_placed").first)
        XCTAssertNotEqual(placed["place"] as? String, "above")
        XCTAssertTrue(["right", "margin"].contains(placed["place"] as? String ?? ""), "beside the struck ink: \(placed)")
        XCTAssertEqual(placed["arrow"] as? String, "drawn")
        XCTAssertEqual(placed["ink_boxes"] as? Int, 2, "the two lines that are not struck")
        XCTAssertEqual(placed["circle"] as? Bool, true)
        // The strike, the arrow's shaft and head, then the right term.
        let replacement = written.plan.strokes.dropFirst(3).map(\.points)
        let writing = try XCTUnwrap(TutorInkScribe.bounds(of: replacement))
        XCTAssertGreaterThan(writing.minX, struckBox.maxX, "to the right of the struck ink")
        XCTAssertFalse(writing.intersects(above), "not on the line above")
        XCTAssertFalse(writing.intersects(below), "not on the line below")
        let arrow = try XCTUnwrap(TutorInkScribe.bounds(of: written.plan.strokes.dropFirst(1).prefix(2).map(\.points)))
        XCTAssertFalse(arrow.intersects(above))
        XCTAssertFalse(arrow.intersects(below))
        XCTAssertLessThan(arrow.maxX, writing.minX, "the arrow stops short of the right term")
        let height = writing.height
        XCTAssertGreaterThanOrEqual(height / struckBox.height, 0.8)
        XCTAssertLessThanOrEqual(height / struckBox.height, 1.2)
        XCTAssertEqual(canvas.drawing.strokes.count, 3, "the student's own ink is untouched")
    }

    /// The silent run on the iPad (2026-11-29): the replacement "2" was a third of the height of the struck "3" and the strike was thin. Now the replacement
    /// is as tall as the struck ink (80 to 120 percent of the tag's height) and the strike and the writing are as thick as the student's pen.
    func testTheReplacementIsAsTallAsTheStruckInkAndTheStrikeIsAsThickAsTheStudentsPen() async throws {
        await makeSession()
        setPage([bigStroke(x: 3100, y: 3100, at: 1), bigStroke(x: 3100, y: 3300, at: 2), bigStroke(x: 3340, y: 3300, at: 3), bigStroke(x: 3100, y: 3500, at: 4)])
        await circleLineTwo()
        let struckHeight = canvas.drawing.strokes[1].renderBounds.height
        XCTAssertGreaterThan(struckHeight, 30, "a big hand: the ink is over twice the height of the tutor's normal 24 pt writing")

        session.showMeHow()
        await waitUntil("the correction is written") { self.session.tutorInk.lines.count == 1 && !self.session.tutorInk.isWriting }
        let written = try XCTUnwrap(session.tutorInk.lines.first)
        let strikeStrokes = written.plan.strokes.prefix(1)
        let replacement = written.plan.strokes.dropFirst(1).map(\.points)
        let height = try XCTUnwrap(TutorInkScribe.bounds(of: replacement)).height
        XCTAssertGreaterThanOrEqual(height / struckHeight, 0.8, "the replacement \(height) pt against the struck ink's \(struckHeight) pt")
        XCTAssertLessThanOrEqual(height / struckHeight, 1.2, "the replacement \(height) pt against the struck ink's \(struckHeight) pt")
        let placed = try XCTUnwrap(logRecords("correction_placed").first)
        XCTAssertEqual(placed["place"] as? String, "above", "room above: just above, as always")
        XCTAssertEqual(placed["arrow"] as? String, "none")
        XCTAssertEqual(placed["height_pct"] as? Int, 100)
        XCTAssertEqual(placed["ink_boxes"] as? Int, 3, "the three strokes that are not struck")
        XCTAssertGreaterThanOrEqual(strikeStrokes.first?.width ?? 0, 7, "the strike is as thick as the student's 7 pt pen")
        XCTAssertTrue(written.plan.strokes.allSatisfy { $0.width >= 7 }, "and so is the writing")
    }

    func testTheLiveVoiceIsToldWhatTheSlipWasOnceTheStrikeIsGoingOntoThePage() async {
        await makeSession(live: true)
        setPage(threeLinePage())
        await circleLineTwo()
        session.showMeHow()
        let expected = LiveContext.correctionWritten(line: 2, explanation: "The last number is not what the line before gives you.")
        await waitUntil("the voice is told") { self.commentary().contains { $0.content == expected } }
        XCTAssertEqual(commentary().filter { $0.content == expected }.count, 1)
        XCTAssertFalse(commentary().contains { $0.content.contains("Row step") }, "nothing of a solution")
    }

    // MARK: - Refused

    func testTheCorrectionIsNeverDrawnWhenThePageChangedWhileItWasBeingAskedFor() async {
        await makeSession()
        setPage(threeLinePage())
        await circleLineTwo()
        client.holdCorrects(true)
        session.showMeHow()
        await waitUntil("the request is out") { self.client.correctRequests.count == 1 }

        setPage(Array(canvas.drawing.strokes) + [penStroke(x: 3100, y: 3400, at: newStrokeTime())])
        client.holdCorrects(false)
        await waitUntil("the answer is judged") { !self.logRecords("correct_answered").isEmpty }

        XCTAssertTrue(session.tutorInk.isEmpty, "nothing is drawn at coordinates the student has since written over")
        XCTAssertEqual(logRecords("correct_answered").first?["outcome"] as? String, "discarded_page_changed")
        XCTAssertEqual(session.statusMessage, LiveContext.correctionPageChangedCaption)
    }

    func testNoSlipFoundAndNotCheckedWriteNothingAndExplainInWordsWithTheCirclesOwnHint() async {
        await makeSession()
        setPage(threeLinePage())
        await circleLineTwo()

        client.answerCorrect(.success(FakeTutorClient.notCorrected(reason: "no_slip_found")))
        session.showMeHow()
        await waitUntil("no slip") { self.logRecords("correct_answered").count == 1 }
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertEqual(session.statusMessage, LiveContext.correctionNoSlipCaption)
        XCTAssertEqual(logRecords("correct_answered").first?["outcome"] as? String, "no_slip_found")

        client.answerCorrect(.success(FakeTutorClient.notCorrected(reason: "not_checked")))
        session.showMeHow()
        await waitUntil("not checked") { self.logRecords("correct_answered").count == 2 }
        XCTAssertTrue(session.tutorInk.isEmpty, "an edit the second look did not accept is never drawn")
        XCTAssertEqual(session.statusMessage, LiveContext.correctionNotCheckedCaption(hint: "Check line 2"))
        XCTAssertEqual(logRecords("correct_fallback").first?["why"] as? String, "not_checked")
    }

    func testAnAnswerNamingATagThatWasNotDrawnIsRefused() async {
        await makeSession()
        setPage(threeLinePage())
        await circleLineTwo()
        client.answerCorrect(.success(FakeTutorClient.corrected(tags: [9])))
        session.showMeHow()
        await waitUntil("refused") { !self.logRecords("correct_answered").isEmpty }
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertEqual(logRecords("correct_answered").first?["outcome"] as? String, "refused_bad_answer")
    }

    func testAFailedRequestSaysSoAndDrawsNothing() async {
        await makeSession()
        setPage(threeLinePage())
        await circleLineTwo()
        client.answerCorrect(.failure(TutorError.timedOut))
        session.showMeHow()
        await waitUntil("the failure is logged") { !self.logRecords("correct_failed").isEmpty }
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertNotNil(session.statusMessage)
    }

    // MARK: - A re-anchor while it is being asked

    func testAReanchorWhileACorrectionIsBeingAskedForMovesItsTargetWithThePageSoItIsDrawnWhereTheInkIs() async throws {
        await makeSession()
        // x = 1190 is just outside the margin of a 1180 pt wide page and just inside that of a 1500 pt one: widening the view re-anchors the
        // page without the student writing anything, so the drawing revision does not move (the reviewer's trap).
        setPage(threeLinePage(x: 1190))
        XCTAssertTrue(logRecords("page_reanchored").isEmpty)
        await circleLineTwo()
        client.holdCorrects(true)
        session.showMeHow()
        await waitUntil("the request is out") { self.client.correctRequests.count == 1 }

        canvas.frame = CGRect(x: 0, y: 0, width: 1500, height: 820)
        session.syncPageSize(reason: "view_resized")
        XCTAssertEqual(logRecords("page_reanchored").count, 1, "the page was re-anchored while the request was out")
        let movedInk = canvas.drawing.strokes[1].renderBounds
        XCTAssertGreaterThan(movedInk.minX, 3000, "the student's ink moved right with the page")

        client.holdCorrects(false)
        await waitUntil("the correction is written") { self.session.tutorInk.lines.count == 1 }
        let written = try XCTUnwrap(session.tutorInk.lines.first)
        XCTAssertEqual(written.plan.box.minX, movedInk.minX - 6, accuracy: 4, "the strike starts at the moved ink, not at the old coordinates")
        XCTAssertEqual(logRecords("correct_answered").first?["outcome"] as? String, "applied")
    }
}
