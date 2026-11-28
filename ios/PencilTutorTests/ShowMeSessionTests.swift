import PencilKit
import XCTest
@testable import PencilTutor

/// Show me how, written on the page, through the real session on a real canvas with a fake tutor and a fake live connection: what the
/// request carries, what is written and where, what the voice is told and when (one step at a time, nothing while it loads, never
/// "written" for a refusal), Next by button and by voice, Clear tutor ink, the page's own ink staying the student's, and Try one like it.
/// The pen runs 200 times faster than a person writes. No sound: the live transport is a fake and the base voice is at volume 0.
@MainActor
final class ShowMeSessionTests: XCTestCase {
    private var directory: URL!
    private var log: SessionLog!
    private var client: FakeTutorClient!
    private var env: AppEnvironment!
    private var session: TutorSession!
    private var canvas: PKCanvasView!
    private var transport: FakeLiveTransport!

    private let statement = "Use Gaussian elimination and back-substitution: x + y + z = 6, 2x - y + z = 3, x + 2y - z = 2."
    private let steps = (1...7).map { "Row step number \($0): a line of the elimination" }
    private let answer = "(x, y, z) = (1, 2, 3)"
    private var bank: Problem { Problem(id: "la-02", promptPlain: statement) }
    private let epoch = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("show-me-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = SessionLog(directory: directory)
        client = FakeTutorClient()
        client.answerSolve(.success(FakeTutorClient.solved(steps: steps, finalAnswer: answer)))
    }

    override func tearDown() async throws {
        session?.stop()
        session = nil
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Fixtures

    private func makeSession(problem: Problem? = nil, courseSlug: String? = "linear-algebra", live: Bool = false, width: CGFloat = 1180) async {
        transport = FakeLiveTransport()
        let liveTransport = transport!
        var factory: (@MainActor () -> LiveTransport)?
        if live { factory = { liveTransport } }
        env = AppEnvironment(forTesting: client, log: log, livePlan: live, makeLiveTransport: factory)
        env.settings.idleSeconds = 3600
        session = TutorSession(problem: problem ?? bank, env: env, courseSlug: courseSlug, inkSpeed: 200)
        canvas = PKCanvasView(frame: CGRect(x: 0, y: 0, width: width, height: 820))
        session.attach(canvas: canvas)
        if live {
            session.begin()
            await waitUntil("the live voice connects") { self.session.voice == .live(micOn: true) }
        }
    }

    private func logRecords(_ type: String) -> [[String: Any]] {
        _ = log.exportURL()
        let text = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { ($0["type"] as? String) == type }
    }

    /// Every log line this feature writes, as text: to prove none of them holds the statement, a step or an answer.
    private func showMeLogText() -> String {
        _ = log.exportURL()
        let text = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
        let kinds = ["show_me", "like_it", "problem_swapped", "tutor_ink", "correct", "scrolled_to_tutor"]
        return text.split(separator: "\n").filter { line in kinds.contains { line.contains("\"type\":\"\($0)") } }.joined(separator: "\n")
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 8, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), "timed out waiting for: \(what)")
    }

    private func isLoading() -> Bool { session.showMe.phase == .loading }

    private func commentary() -> [(content: String, delegation: String?)] {
        transport.sent(ofType: "session.commentary.append").map { ($0["content"] as? String ?? "", $0["delegation_id"] as? String) }
    }

    private func thinking() -> [String] {
        transport.sent(ofType: "session.thinking.append").compactMap { $0["content"] as? String }
    }

    private func sayAndDelegate(_ words: String, id: String = "item_1") {
        transport.deliver(#"{"type":"session.input_transcript.delta","delta":"\#(words)","start_ms":0,"end_ms":200}"#)
        transport.deliver(#"{"type":"session.delegation.created","delegation":{"id":"\#(id)","type":"delegation","target":"client"}}"#)
    }

    private func stepLine(_ number: Int) -> String {
        LiveContext.showMeStep(number: number, of: 8, text: steps[number - 1], isAnswer: false, isLast: false)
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

    /// Presses Show me how and waits until the first step is on the page.
    private func showFirstStep() async {
        session.showMeHow()
        await waitUntil("the first step is written") { self.session.showMe.written == 1 }
    }

    private func pressNext(untilWritten count: Int) async {
        await waitUntil("the pen is up") { !self.session.tutorInk.isWriting }
        session.showMeNext(source: "test")
        await waitUntil("\(count) lines are written") { self.session.showMe.written == count }
    }

    // MARK: - The button

    func testTheButtonWritesTheFirstStepOnTheTutorLayerAndTheRequestCarriesTheBankIdOnly() async {
        await makeSession()
        client.holdSolves(true)
        session.showMeHow()
        await waitUntil("loading") { self.isLoading() }
        XCTAssertTrue(session.tutorInk.isEmpty, "nothing is written until the server has answered")

        client.holdSolves(false)
        await waitUntil("the first step is written") { self.session.showMe.written == 1 }
        XCTAssertEqual(session.showMe.phase, .writing)
        XCTAssertEqual(session.showMe.total, 8, "7 steps and the answer")
        XCTAssertEqual(session.tutorInk.lines.count, 1)
        XCTAssertEqual(session.tutorInk.lines.first?.kind, .step)
        XCTAssertEqual(session.tutorInk.lines.first?.text, steps[0])
        XCTAssertGreaterThan(session.tutorInk.drawing.strokes.count, 20, "real pen strokes, not a text label")
        XCTAssertTrue(canvas.drawing.strokes.isEmpty, "the student's own canvas never holds the tutor's ink")

        let request = client.solveRequests.last
        XCTAssertEqual(request?.action, "solve")
        XCTAssertEqual(request?.course, "linear-algebra")
        XCTAssertEqual(request?.problemId, "la-02")
        XCTAssertNil(request?.problemText, "a bank problem is found by its id")
        XCTAssertNil(request?.problemRef)
        XCTAssertEqual(logRecords("show_me_requested").first?["source"] as? String, "button")
        XCTAssertEqual(logRecords("show_me_shown").first?["steps"] as? Int, 7)
        XCTAssertEqual(logRecords("show_me_shown").first?["stored"] as? Bool, true)
    }

    func testNextWritesOneLineAtATimeInOrderAndTheAnswerComesLast() async {
        await makeSession()
        await showFirstStep()
        XCTAssertEqual(session.tutorInk.lines.count, 1, "the second step waits for Next")
        await pressNext(untilWritten: 2)
        XCTAssertEqual(session.tutorInk.lines.map(\.id), [1, 2], "numbers are stable and in order")
        for count in 3...8 { await pressNext(untilWritten: count) }
        XCTAssertTrue(session.showMe.isFinished)
        XCTAssertEqual(session.tutorInk.lines.map(\.kind), Array(repeating: .step, count: 7) + [.answer])
        XCTAssertEqual(session.tutorInk.lines.map(\.text), steps + [answer])

        session.showMeNext(source: "test")
        XCTAssertEqual(session.tutorInk.lines.count, 8, "a ninth line is never written")
        XCTAssertEqual(logRecords("show_me_next_ignored").last?["why"] as? String, "all_lines_written")
        XCTAssertEqual(logRecords("tutor_ink_finished").count, 8)
        XCTAssertEqual(logRecords("tutor_ink_started").first?["purpose"] as? String, "show_me")
    }

    func testNextWhileALineIsBeingWrittenIsIgnoredAndLogged() async {
        await makeSession()
        session.showMeHow()
        await waitUntil("the solution arrives") { self.session.showMe.phase == .writing }
        await waitUntil("the pen is down on step 1") { self.session.tutorInk.isWriting || self.session.showMe.written == 1 }
        if session.tutorInk.isWriting {
            session.showMeNext(source: "test")
            XCTAssertEqual(logRecords("show_me_next_ignored").last?["why"] as? String, "still_writing")
        }
        await waitUntil("step 1 is written") { self.session.showMe.written == 1 }
        XCTAssertEqual(session.tutorInk.lines.count, 1)
    }

    func testOnABlankPageTheTutorStartsAtTheTopOfThePageAndOnAWrittenPageUnderTheStudentsLastLineLeftAlignedWithIt() async {
        await makeSession()
        await showFirstStep()
        let blank = session.tutorInk.lines[0].plan.box
        XCTAssertGreaterThanOrEqual(blank.minY, PageGeometry.homeReserve, "on the first screen, not above it")
        XCTAssertLessThan(blank.minY, PageGeometry.homeReserve + 200, "at the top of the page")
        XCTAssertGreaterThanOrEqual(blank.minX, PageGeometry.homeReserve + 70, "clear of the tool rail")
        session.stop()

        await makeSession()
        canvas.drawing = PKDrawing(strokes: [penStroke(x: 3100, y: 3100, at: 1), penStroke(x: 3100, y: 3200, at: 2), penStroke(x: 3100, y: 3300, at: 3)])
        session.drawingDidChange()
        let studentBottom = canvas.drawing.strokes.map { $0.renderBounds.maxY }.max() ?? 0
        await showFirstStep()
        let written = session.tutorInk.lines[0].plan.box
        XCTAssertGreaterThan(written.minY, studentBottom, "under the last line")
        XCTAssertEqual(written.minX, 3100, accuracy: 6, "left-aligned with the student's work")
        XCTAssertEqual(canvas.drawing.strokes.count, 3, "the student's ink is untouched")
        // The next step goes under the first, in the same column.
        await pressNext(untilWritten: 2)
        let second = session.tutorInk.lines[1].plan.box
        XCTAssertGreaterThan(second.minY, written.maxY - 1)
        XCTAssertEqual(second.minX, written.minX, accuracy: 8)
    }

    /// The page of the first silent run on the iPad (2026-11-29): la-02, four steps with a 3 x 4 matrix, on a 1080 pt wide screen. The steps overlapped and
    /// step 2 ran off the right edge because the page was scrolled sideways after the line was measured.
    func testTheLa02SolutionOnA1080PointPageNeverOverlapsNeverRunsOffTheRightEdgeAndNeverScrollsSideways() async {
        client.answerSolve(.success(FakeTutorClient.solved(steps: La02Fixture.steps, finalAnswer: La02Fixture.answer)))
        await makeSession(problem: Problem(id: "la-02", promptPlain: statement), width: 1080)
        let offsetBefore = canvas.contentOffset.x
        await showFirstStep()
        for count in 2...8 { await pressNext(untilWritten: count) }
        await waitUntil("the pen is up") { !self.session.tutorInk.isWriting }

        let boxes = session.tutorInk.lines.map(\.plan.box)
        XCTAssertEqual(boxes.count, 8)
        for i in 0..<boxes.count {
            for j in (i + 1)..<boxes.count { XCTAssertFalse(boxes[i].intersects(boxes[j]), "step \(i + 1) and step \(j + 1) overlap: \(boxes[i]) \(boxes[j])") }
        }
        let visible = PageGeometry.visibleRect(offset: canvas.contentOffset, viewport: canvas.bounds.size, zoom: canvas.zoomScale)
        XCTAssertEqual(canvas.contentOffset.x, offsetBefore, accuracy: 0.5, "the page was not scrolled sideways to show a line")
        for (index, box) in boxes.enumerated() {
            XCTAssertLessThanOrEqual(box.maxX, visible.maxX - TutorInkFlow.rightMargin + 0.5, "step \(index + 1) ends at \(box.maxX), screen edge \(visible.maxX)")
            XCTAssertGreaterThanOrEqual(box.minX, visible.minX, "step \(index + 1) starts on screen")
        }
        XCTAssertTrue(session.tutorInk.lines.allSatisfy { !$0.plan.overflows && $0.plan.cap >= TutorInkFlow.minimumCap })
    }

    func testThePageGrowsToHoldTheTutorsInkAndSnapshotsOfThePageHoldTheStudentsInkOnly() async {
        await makeSession()
        canvas.drawing = PKDrawing(strokes: [penStroke(x: 3100, y: 3100, at: 1)])
        session.drawingDidChange()
        await showFirstStep()
        for count in 2...8 { await pressNext(untilWritten: count) }
        let tutorBox = session.tutorInk.bounds!
        XCTAssertGreaterThan(canvas.contentSize.height, tutorBox.maxY * canvas.zoomScale, "a screen of paper is kept below the tutor's last line")

        let lines = LineGrouper().group(TutorSession.inkStrokes(from: canvas.drawing))
        XCTAssertEqual(lines.count, 1, "the line grouper sees the student's one line, not the eight of the tutor")
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        XCTAssertGreaterThan(session.tutorInk.drawing.strokes.count, 100)
    }

    // MARK: - What a consult and an ask know about the tutor's ink

    func testAConsultCarriesEveryTutorLineNumberedAndNothingBeforeTheTutorWrote() async {
        await makeSession(live: true)
        client.consultAnswersShowMe(false)
        sayAndDelegate("is my last line right", id: "item_1")
        await waitUntil("the first consult") { self.client.consultRequests.count == 1 }
        XCTAssertNil(client.consultRequests[0].tutorWrote, "nothing written yet, nothing sent")

        await showFirstStep()
        await pressNext(untilWritten: 2)
        sayAndDelegate("what did you mean by your second line", id: "item_2")
        await waitUntil("the second consult") { self.client.consultRequests.count == 2 }
        let wrote = client.consultRequests[1].tutorWrote
        XCTAssertEqual(wrote, [TutorWroteWire(n: 1, kind: "step", text: steps[0]), TutorWroteWire(n: 2, kind: "step", text: steps[1])])
    }

    func testTheTutorWroteListCoversEveryLineTheSchemaAllowsNotTheLastEight() async {
        await makeSession()
        await showFirstStep()
        for count in 2...8 { await pressNext(untilWritten: count) }
        let wrote = session.tutorInk.tutorWrote()
        XCTAssertEqual(wrote.count, 8, "all of them: seven steps and the answer")
        XCTAssertEqual(wrote.map(\.n), Array(1...8))
        XCTAssertEqual(wrote.last?.kind, "answer")
        XCTAssertTrue(wrote.allSatisfy { $0.text.count <= 200 })
    }

    // MARK: - Clear tutor ink

    func testClearTutorInkTakesEverythingOffStopsTheSolutionAndShowMeStartsAgainWithoutAskingAgain() async {
        await makeSession()
        await showFirstStep()
        await pressNext(untilWritten: 2)
        session.clearTutorInk()
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertEqual(session.tutorInk.drawing.strokes.count, 0)
        XCTAssertEqual(session.showMe.phase, .idle)
        XCTAssertEqual(logRecords("tutor_ink_cleared").first?["lines"] as? Int, 2)
        session.showMeNext(source: "test")
        XCTAssertTrue(session.tutorInk.isEmpty, "Next has nothing to continue")

        session.showMeHow()
        await waitUntil("step 1 again") { self.session.showMe.written == 1 }
        XCTAssertEqual(client.solveRequests.count, 1, "the same solution: no second request")
        XCTAssertEqual(session.tutorInk.lines.map(\.id), [1], "numbering starts again on a clear page")
    }

    func testErasingThePageAlsoClearsTheTutorsInk() async {
        await makeSession()
        await showFirstStep()
        session.erasePage()
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertEqual(logRecords("tutor_ink_cleared").first?["why"] as? String, "page_erased")
    }

    // MARK: - A page re-anchor moves the tutor's ink with the page

    func testAReanchorMovesTheTutorsInkByTheSameShiftAsTheStudents() async {
        await makeSession()
        canvas.drawing = PKDrawing(strokes: [penStroke(x: 3100, y: 3100, at: 1)])
        session.drawingDidChange()
        await showFirstStep()
        let before = session.tutorInk.lines[0].plan.box
        let drawingBefore = session.tutorInk.drawing.strokes.first?.renderBounds
        // Ink written far to the left is within a screen of the edge: the whole page moves right by a whole number of hundreds.
        canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes + [penStroke(x: 100, y: 3100, at: 2)])
        session.drawingDidChange()
        let after = session.tutorInk.lines[0].plan.box
        let shift = after.minX - before.minX
        XCTAssertGreaterThan(shift, 1_000, "the tutor's ink moved right with the page")
        XCTAssertEqual(shift.truncatingRemainder(dividingBy: 100), 0, accuracy: 0.001, "re-anchor shifts are whole hundreds")
        XCTAssertEqual(after.minY, before.minY, accuracy: 0.001)
        XCTAssertEqual(session.tutorInk.drawing.strokes.first?.renderBounds.minX ?? 0, (drawingBefore?.minX ?? 0) + shift, accuracy: 0.5, "the drawn strokes moved too")
        XCTAssertEqual(logRecords("page_reanchored").count, 1)
    }

    // MARK: - What the voice hears

    func testTheLiveVoiceHearsNothingWhileItLoadsThenOneStepAtATimeAndNeverTheWholeSolution() async {
        await makeSession(live: true)
        let before = commentary().count
        client.holdSolves(true)
        session.showMeHow()
        await waitUntil("loading") { self.isLoading() }
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(commentary().count, before, "nothing is said while the solution loads")

        client.holdSolves(false)
        await waitUntil("step one's line") { self.commentary().contains { $0.content == self.stepLine(1) } }
        XCTAssertEqual(commentary().filter { $0.content == self.stepLine(1) }.count, 1, "said once")
        XCTAssertNil(commentary().first { $0.content == self.stepLine(1) }?.delegation, "the button path is not an answer to a delegation")
        XCTAssertFalse(commentary().contains { $0.content.contains(steps[1]) }, "step two is not given to the voice before Next")
        XCTAssertTrue(thinking().filter { $0.contains("Worked solution now") || $0.contains(steps[3]) }.isEmpty, "the whole solution is never pushed")
        XCTAssertEqual(logRecords("show_me_voice").first?["via"] as? String, "live")

        await waitUntil("step 1 is written") { self.session.showMe.written == 1 }
        await pressNext(untilWritten: 2)
        await waitUntil("step two's line") { self.commentary().contains { $0.content == self.stepLine(2) } }
        XCTAssertFalse(commentary().contains { $0.content.contains(steps[2]) }, "and step three waits for its Next")
    }

    func testWithoutLiveTheBaseVoiceSaysOneShortLineForEachStepAndReadsNoMaths() async {
        await makeSession()
        client.holdSolves(true)
        session.showMeHow()
        await waitUntil("loading") { self.isLoading() }
        XCTAssertTrue(logRecords("show_me_voice").isEmpty, "nothing is said while it loads")
        client.holdSolves(false)
        await waitUntil("the line is said") { !self.logRecords("show_me_voice").isEmpty }
        XCTAssertEqual(logRecords("show_me_voice").first?["via"] as? String, "speech_output")
        XCTAssertEqual(logRecords("show_me_voice").first?["purpose"] as? String, "show_me_step")
    }

    func testASpokenRequestOnABlankPageReachesTheRouterWritesStepOneAndAnswersTheDelegationOnceWithIt() async {
        await makeSession(live: true)
        XCTAssertTrue(canvas.drawing.strokes.isEmpty, "the page is blank")
        client.consultAnswersShowMe(true)
        client.holdSolves(true)
        sayAndDelegate("I have no idea, show me")

        await waitUntil("the page reader is asked even though there is no ink") { self.client.consultRequests.count == 1 }
        let asked = client.consultRequests[0]
        XCTAssertEqual(asked.showMeOk, true, "only an app that can show says so")
        XCTAssertTrue(asked.question.contains("no idea"))
        XCTAssertFalse(asked.imagePngBase64.isEmpty, "a blank page is still a picture")
        XCTAssertEqual(logRecords("live_consult_blank_page").count, 1)

        await waitUntil("loading") { self.isLoading() }
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(commentary().filter { $0.delegation == "item_1" }.isEmpty, "the delegation waits while the steps load, and the voice says nothing")

        client.holdSolves(false)
        await waitUntil("the delegation is answered") { self.commentary().contains { $0.delegation == "item_1" } }
        await waitUntil("step one is written") { self.session.showMe.written == 1 }
        XCTAssertEqual(commentary().filter { $0.delegation == "item_1" }.map { $0.content }, [stepLine(1)], "answered once, with step one only")
        XCTAssertEqual(logRecords("show_me_requested").first?["source"] as? String, "voice")
        XCTAssertEqual(logRecords("show_me_voice_answered").first?["outcome"] as? String, "writing")
    }

    func testSayingNextToTheVoiceWritesTheNextStepAndAnswersTheDelegationWithIt() async {
        await makeSession(live: true)
        client.consultAnswersShowMe(true)
        sayAndDelegate("show me how", id: "item_1")
        await waitUntil("step one is written") { self.session.showMe.written == 1 }

        client.consultAnswersShowMe(false)
        client.consultAnswersShowMeNext(true)
        sayAndDelegate("next", id: "item_2")
        await waitUntil("step two is written") { self.session.showMe.written == 2 }
        XCTAssertEqual(commentary().filter { $0.delegation == "item_2" }.map { $0.content }, [stepLine(2)])
        XCTAssertEqual(client.consultRequests.last?.tutorWrote?.map(\.n), [1], "the page reader was told what is on the page when next was said")
        XCTAssertEqual(logRecords("show_me_next_routed").count, 1)
    }

    func testNextSaidWhileNothingIsShownIsAnsweredAsThatAndWritesNothing() async {
        await makeSession(live: true)
        client.consultAnswersShowMeNext(true)
        sayAndDelegate("next", id: "item_1")
        await waitUntil("answered") { self.commentary().contains { $0.delegation == "item_1" } }
        XCTAssertEqual(commentary().first { $0.delegation == "item_1" }?.content, LiveContext.showMeNothingToContinue)
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertTrue(client.solveRequests.isEmpty)
    }

    func testANotCheckedSolutionIsAnsweredAsThatAndNothingIsWritten() async {
        await makeSession(live: true)
        client.consultAnswersShowMe(true)
        client.answerSolve(.success(FakeTutorClient.notChecked()))
        sayAndDelegate("show me how")
        await waitUntil("the delegation is answered") { self.commentary().contains { $0.delegation == "item_1" } }
        XCTAssertEqual(session.showMe.phase, .notChecked)
        XCTAssertEqual(commentary().first { $0.delegation == "item_1" }?.content, LiveContext.showMeNotChecked)
        XCTAssertTrue(session.tutorInk.isEmpty, "nothing unchecked is ever written")
        XCTAssertEqual(session.statusMessage, LiveContext.showMeNotCheckedCaption)
    }

    func testAFailedSolveIsAnsweredAsFailedAndTheVoiceStillGetsOneAnswerOnly() async {
        await makeSession(live: true)
        client.consultAnswersShowMe(true)
        client.answerSolve(.failure(TutorError.offline(detail: "test")))
        sayAndDelegate("I give up, show me")
        await waitUntil("the delegation is answered") { self.commentary().contains { $0.delegation == "item_1" } }
        XCTAssertEqual(commentary().filter { $0.delegation == "item_1" }.map { $0.content }, [LiveContext.showMeFailed])
        if case .failed = session.showMe.phase {} else { XCTFail("the session says it failed: \(session.showMe.phase)") }
        XCTAssertTrue(session.tutorInk.isEmpty)
    }

    func testAnOrdinaryPageReportStillGoesToTheVoiceAsWordsAndNothingIsWritten() async {
        await makeSession(live: true)
        client.consultAnswersShowMe(false)
        sayAndDelegate("is my last line right")
        await waitUntil("the report is answered") { self.commentary().contains { $0.delegation == "item_1" } }
        XCTAssertEqual(commentary().first { $0.delegation == "item_1" }?.content, "Line two has a sign slip.")
        XCTAssertEqual(session.showMe.phase, .idle)
        XCTAssertTrue(session.tutorInk.isEmpty)
        XCTAssertTrue(client.solveRequests.isEmpty)
        XCTAssertEqual(client.consultRequests.first?.showMeOk, true)
    }

    // MARK: - Failure states and the log

    func testNotCheckedAndFailedAreTheirOwnStatesTheNextTryIsFreshAndNothingUncheckedIsWritten() async {
        await makeSession()
        client.answerSolve(.success(FakeTutorClient.notChecked()))
        session.showMeHow()
        await waitUntil("not checked") { self.session.showMe.phase == .notChecked }
        XCTAssertEqual(logRecords("show_me_not_checked").first?["reason"] as? String, "not_checked")

        client.answerSolve(.failure(TutorError.timedOut))
        session.showMeHow()
        await waitUntil("failed") { if case .failed = self.session.showMe.phase { return true } else { return false } }
        XCTAssertTrue(session.tutorInk.isEmpty)

        client.answerSolve(.success(FakeTutorClient.solved(steps: steps, finalAnswer: answer)))
        session.showMeHow()
        await waitUntil("step one") { self.session.showMe.written == 1 }
        XCTAssertEqual(client.solveRequests.count, 3, "a refusal and a failure are never cached")
    }

    func testTheLogHoldsLabelsAndCountsNeverTheStatementTheStepsOrTheAnswer() async {
        await makeSession()
        await showFirstStep()
        for count in 2...8 { await pressNext(untilWritten: count) }
        session.showMe.tryOneLikeIt()
        await waitUntil("the problem is made") { !self.logRecords("like_it_ready").isEmpty }
        let text = showMeLogText()
        XCTAssertFalse(text.isEmpty)
        for secret in ["Row step number", "a line of the elimination", "(1, 2, 3)", "Gaussian", "x + y + z", "Solve 5x"] {
            XCTAssertFalse(text.contains(secret), "the show-me log must not contain: \(secret)")
        }
        let finished = logRecords("tutor_ink_finished")
        XCTAssertEqual(finished.count, 8)
        for key in ["purpose", "steps", "strokes", "ms", "fallbacks"] { XCTAssertNotNil(finished.first?[key], "tutor_ink_finished has \(key)") }
    }

    func testAnOwnProblemSendsItsTypedTextAndAPracticeProblemItsReferenceAndItsStatement() async {
        let own = Problem.own(courseSlug: "bc-math-9-unit-3", text: "7x - 4 = 3x + 16")
        await makeSession(problem: own, courseSlug: nil)
        await showFirstStep()
        XCTAssertEqual(client.solveRequests.last?.course, "bc-math-9-unit-3", "an own problem's course is in its id")
        XCTAssertEqual(client.solveRequests.last?.problemId, "own:bc-math-9-unit-3")
        XCTAssertEqual(client.solveRequests.last?.problemText, "7x - 4 = 3x + 16")
        XCTAssertNil(client.solveRequests.last?.problemRef)
        session.stop()

        let practice = Problem.practice(courseSlug: "bc-math-9-unit-3", promptPlain: "Solve 3x + 2 = 14", ref: "sealed-ref-1")
        await makeSession(problem: practice, courseSlug: nil)
        await showFirstStep()
        XCTAssertEqual(client.solveRequests.last?.problemRef, "sealed-ref-1")
        XCTAssertEqual(client.solveRequests.last?.problemText, "Solve 3x + 2 = 14")
        XCTAssertEqual(logRecords("show_me_requested").last?["kind"] as? String, "teach")
    }

    // MARK: - Try one like it

    func testTryOneLikeItAsksForAProblemLikeTheOneShownWithNoExampleAndHandsItToTheScreen() async {
        await makeSession()
        await showFirstStep()
        var swapped: Problem?
        session.showMe.onPractice = { swapped = $0 }

        session.showMe.tryOneLikeIt()
        await waitUntil("the new problem arrives") { swapped != nil }

        let request = client.practiceRequests.last
        XCTAssertEqual(request?.action, "practice", "the existing practice action")
        XCTAssertEqual(request?.course, "linear-algebra")
        XCTAssertEqual(request?.concept, ShowMeSession.likeItConcept)
        XCTAssertNil(request?.example, "what was shown is already stored or checked: nothing to recheck")
        let lesson = request?.lessonText ?? ""
        XCTAssertTrue(lesson.contains(statement), "the generator is told what to differ from")
        XCTAssertTrue(lesson.contains("1. Row step number 1"))
        XCTAssertTrue(lesson.contains("Answer: (x, y, z) = (1, 2, 3)"))
        XCTAssertLessThanOrEqual(lesson.count, LessonText.maxCharacters)

        XCTAssertEqual(swapped?.promptPlain, "Solve 5x - 3 = 2x + 9")
        XCTAssertEqual(swapped?.problemRef, "sealed-like-it")
        XCTAssertEqual(swapped?.isPractice, true, "a normal practice page: sealed reference, watched like any page")
        XCTAssertEqual(swapped?.id, "own:linear-algebra")
        XCTAssertEqual(session.showMe.next, .idle)
    }

    func testTryOneLikeItNotCheckedAndFailedSayWhyKeepTheSolutionAndOfferAnotherTry() async {
        await makeSession()
        await showFirstStep()
        var swapped: Problem?
        session.showMe.onPractice = { swapped = $0 }

        client.answerPractice(.success(TeachPracticeResponse(problem: nil, reason: "not_checked", problemRef: nil, exampleChecked: nil,
                                                             requestId: "r", model: "m", latencyMs: 1)))
        session.showMe.tryOneLikeIt()
        await waitUntil("not checked") { self.session.showMe.next == .notChecked }
        XCTAssertNil(swapped, "an unchecked problem is never shown")
        XCTAssertEqual(session.showMe.phase, .writing, "the solution stays")

        client.answerPractice(.failure(TutorError.timedOut))
        session.showMe.tryOneLikeIt()
        await waitUntil("failed") { if case .failed = self.session.showMe.next { return true } else { return false } }
        XCTAssertNil(swapped)

        client.answerPractice(.success(FakeTutorClient.madeProblem()))
        session.showMe.tryOneLikeIt()
        await waitUntil("the problem arrives") { swapped != nil }
        XCTAssertEqual(client.practiceRequests.count, 3)
    }

    func testTryOneLikeItDoesNothingBeforeTheSolutionIsBeingWritten() async {
        await makeSession()
        session.showMe.tryOneLikeIt()
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(client.practiceRequests.isEmpty)
        XCTAssertEqual(session.showMe.next, .idle)
    }

    func testLeavingThePageWhileTheSolutionLoadsSettlesQuietly() async {
        await makeSession(live: true)
        client.holdSolves(true)
        session.showMeHow()
        await waitUntil("loading") { self.isLoading() }
        let before = commentary().count
        session.stop()
        client.holdSolves(false)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(commentary().count, before, "a page that was left says nothing")
        XCTAssertTrue(session.tutorInk.isEmpty)
    }
}
