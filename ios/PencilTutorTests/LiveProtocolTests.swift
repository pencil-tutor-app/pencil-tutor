import XCTest
@testable import PencilTutor

/// The data-channel JSON. The server-event samples are shaped like the ones the deployed GPT-Live API sent on 2026-11-13
/// (session.started and session.closed also carry the full session snapshot, trimmed here).
final class LiveProtocolTests: XCTestCase {
    func testDecodesSessionStartedWithItsId() {
        let json = #"{"event_id":"e1","type":"session.started","session":{"id":"live_u1_abc","model":"gpt-live-1","expires_at":1794593476}}"#
        XCTAssertEqual(LiveServerEvent.decode(json), .started(sessionID: "live_u1_abc"))
    }

    func testDecodesTranscriptFragmentsKeepingSpaces() {
        let student = #"{"type":"session.input_transcript.delta","start_ms":1000,"end_ms":1200,"delta":" can you","event_id":"e2"}"#
        let tutor = #"{"type":"session.output_transcript.delta","start_ms":400,"end_ms":600,"delta":"Hey,","event_id":"e3"}"#
        XCTAssertEqual(LiveServerEvent.decode(student), .inputTranscript(" can you"))
        XCTAssertEqual(LiveServerEvent.decode(tutor), .outputTranscript("Hey,"))
    }

    func testDecodesAClientDelegation() {
        let json = #"{"type":"session.delegation.created","event_id":"e4","offset_ms":1000,"delegation":{"id":"item_9tA2bF3h7K9m2P5q8R1s4","type":"delegation","target":"client"}}"#
        XCTAssertEqual(LiveServerEvent.decode(json), .delegationCreated(id: "item_9tA2bF3h7K9m2P5q8R1s4", target: "client"))
    }

    func testADelegationWithoutAnIdIsNotActedOn() {
        let json = #"{"type":"session.delegation.created","delegation":{"type":"delegation"}}"#
        XCTAssertEqual(LiveServerEvent.decode(json), .other(type: "session.delegation.created"))
    }

    func testDecodesUsageAndClose() {
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.usage.updated","usage":{"seconds":15.0},"context_window":{"usage_ratio":0.017}}"#), .usage(seconds: 15))
        XCTAssertEqual(
            LiveServerEvent.decode(#"{"type":"session.closed","reason":"close_requested","usage":{"seconds":22.0},"session":{"id":"live_1"}}"#),
            .closed(reason: "close_requested", seconds: 22)
        )
    }

    func testDecodesAcknowledgementsWithTheirClientEventId() {
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.input_audio.muted","client_event_id":"mute_1","event_id":"e"}"#), .muted(clientEventID: "mute_1"))
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.input_audio.unmuted","client_event_id":"u_1"}"#), .unmuted(clientEventID: "u_1"))
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.thinking.appended","client_event_id":"app_2","start_ms":600,"end_ms":800}"#), .appended(kind: "thinking", clientEventID: "app_2"))
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.commentary.appended","client_event_id":"app_3"}"#), .appended(kind: "commentary", clientEventID: "app_3"))
    }

    func testDecodesAnErrorWithItsCodeAndTheCommandItBelongsTo() {
        let json = #"{"type":"error","event_id":"e","error":{"type":"server_error","code":"context_injection_incomplete","message":"The session closed before the estimated context injection completed.","param":null,"client_event_id":"probe_1"}}"#
        XCTAssertEqual(
            LiveServerEvent.decode(json),
            .failure(type: "server_error", code: "context_injection_incomplete",
                     message: "The session closed before the estimated context injection completed.", clientEventID: "probe_1")
        )
    }

    func testUnknownTypesStillComeThroughByName() {
        XCTAssertEqual(LiveServerEvent.decode(#"{"type":"session.notice","detail":"x"}"#), .other(type: "session.notice"))
    }

    func testNonJsonAndTypelessJsonDecodeToNil() {
        XCTAssertNil(LiveServerEvent.decode("hello"))
        XCTAssertNil(LiveServerEvent.decode(#"{"delta":"x"}"#))
        XCTAssertNil(LiveServerEvent.decode(#"["type"]"#))
    }

    // MARK: - What the app sends

    private func object(_ event: LiveClientEvent) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.json().utf8)) as? [String: Any])
    }

    func testCommentaryForADelegationCarriesItsId() throws {
        let sent = try object(.commentary(eventID: "app_1", delegationID: "item_1", text: "Line two is wrong."))
        XCTAssertEqual(sent["type"] as? String, "session.commentary.append")
        XCTAssertEqual(sent["event_id"] as? String, "app_1")
        XCTAssertEqual(sent["delegation_id"] as? String, "item_1")
        XCTAssertEqual(sent["content"] as? String, "Line two is wrong.")
    }

    func testSessionWideCommentaryAndThinkingSendAnExplicitNullDelegationId() throws {
        for event in [LiveClientEvent.commentary(eventID: "a", delegationID: nil, text: "hint"), .thinking(eventID: "b", text: "fact")] {
            let sent = try object(event)
            XCTAssertTrue(sent["delegation_id"] is NSNull, "the API requires delegation_id; null means session wide")
        }
        XCTAssertEqual(try object(.thinking(eventID: "b", text: "fact"))["type"] as? String, "session.thinking.append")
    }

    func testMuteUnmuteAndCloseHaveNoPayload() throws {
        XCTAssertEqual(try object(.mute(eventID: "m"))["type"] as? String, "session.input_audio.mute")
        XCTAssertEqual(try object(.unmute(eventID: "u"))["type"] as? String, "session.input_audio.unmute")
        let close = try object(.close(eventID: "c"))
        XCTAssertEqual(close["type"] as? String, "session.close")
        XCTAssertNil(close["content"])
        XCTAssertNil(close["delegation_id"])
    }

    func testLongTextIsClippedUnderTheFiveHundredTokenLimit() throws {
        let sent = try object(.thinking(eventID: "b", text: String(repeating: "x", count: 5_000)))
        XCTAssertEqual((sent["content"] as? String)?.count, LiveClientEvent.maxTextCharacters)
    }

    /// The server lets exactly these five through (server/lib/live.ts ALLOWED_CLIENT_EVENTS). A new client event type
    /// added here without the server allow-list would be refused by OpenAI.
    func testTheAppOnlyEverSendsTheFiveAllowListedEventTypes() {
        let events: [LiveClientEvent] = [
            .thinking(eventID: "1", text: "t"),
            .commentary(eventID: "2", delegationID: nil, text: "t"),
            .mute(eventID: "3"), .unmute(eventID: "4"), .close(eventID: "5")
        ]
        let types = Set(events.map(\.eventType))
        XCTAssertEqual(types, [
            "session.thinking.append", "session.commentary.append", "session.input_audio.mute",
            "session.input_audio.unmute", "session.close"
        ])
    }

    // MARK: - Context wording

    func testVerdictForACleanLookSaysNoProblem() {
        let text = LiveContext.verdict(lineCount: 3, flaggedLine: nil, hintWritten: nil)
        XCTAssertTrue(text.contains("3 lines"))
        XCTAssertTrue(text.contains("looks fine so far"))
    }

    func testVerdictForAFlaggedLineNamesTheLineAndTheNote() {
        let text = LiveContext.verdict(lineCount: 1, flaggedLine: 2, hintWritten: "Check the signs here")
        XCTAssertTrue(text.contains("1 line"))
        XCTAssertTrue(text.contains("line 2"))
        XCTAssertTrue(text.contains("Check the signs here"))
    }

    /// The voice spoke of "the page watcher" and "the page reader" to a student (session 844b4264, 2026-11-28). No line the app hands
    /// it may name either, in any state.
    func testNoContextLineEverNamesAWatcherOrAPageReader() {
        let long = (1...12).map { _ in String(repeating: "x", count: 190) }
        var lines = [
            LiveContext.verdict(lineCount: 1, flaggedLine: nil, hintWritten: nil),
            LiveContext.verdict(lineCount: 4, flaggedLine: nil, hintWritten: nil),
            LiveContext.verdict(lineCount: 3, flaggedLine: 2, hintWritten: "Check the signs here"),
            LiveContext.verdict(lineCount: 3, flaggedLine: 2, hintWritten: nil),
            LiveContext.checkLooksGood, LiveContext.checkNothingNew,
            LiveContext.notAMistake(line: 2), LiveContext.disputedNote(lines: [2]), LiveContext.disputedNote(lines: [1, 3]),
            LiveContext.consultFailed(reason: "it took too long"),
            LiveContext.practice(attempted: false), LiveContext.practice(attempted: true),
            LiveContext.outOfDateNote,
            LiveContext.showMeNotChecked, LiveContext.showMeFailed, LiveContext.showMeStillWriting, LiveContext.showMeAllWritten,
            LiveContext.showMeNothingToContinue, LiveContext.showMeBaseVoiceStep(number: 1, isLast: false),
            LiveContext.correctionStarting(hint: "Check the signs here"), LiveContext.correctionWritten(line: 2, explanation: "A sign changed."),
            LiveContext.correctionNotChecked(hint: ""), LiveContext.correctionNoSlip
        ]
        lines += long.enumerated().map { LiveContext.showMeStep(number: $0.offset + 1, of: long.count + 1, text: $0.element, isAnswer: false, isLast: false) }
        for line in lines {
            XCTAssertFalse(line.lowercased().contains("watcher"), "names a watcher: \(line.prefix(80))")
            XCTAssertFalse(line.lowercased().contains("page reader"), "names a page reader: \(line.prefix(80))")
        }
    }

    func testAnUnchangedPageIsNeverToldLooksGood() {
        XCTAssertNotEqual(LiveContext.checkNothingNew, LiveContext.checkLooksGood)
        XCTAssertFalse(LiveContext.checkNothingNew.contains("Looks good"))
        XCTAssertEqual(LiveContext.checkNothingNew, "Nothing new since I last looked. Want me to show you how?")
    }

    func testThePracticeLineKeepsTheNoAnswerRuleAndNamesTheWalkthroughException() {
        let text = LiveContext.practice(attempted: false)
        XCTAssertTrue(text.contains("Do not state the final answer"))
        XCTAssertTrue(text.contains("a step of the worked solution is being written on the student's page, say what that step does"))
    }

    // MARK: - Show me how, written on the page: what the voice is given (one step at a time)

    func testAStepLineNamesOnlyThatStepAndTellsTheVoiceNotToGetAhead() {
        let text = LiveContext.showMeStep(number: 2, of: 8, text: "R_2 → R_2 - 2R_1: [1 1 1 | 6; 0 -3 -1 | -9]", isAnswer: false, isLast: false)
        XCTAssertTrue(text.contains("Step 2 of 7"), "the answer is not a step: 7 steps and the answer make 8 lines")
        XCTAssertTrue(text.contains("being written on the student's page now"))
        XCTAssertTrue(text.contains("R_2 → R_2 - 2R_1"), "the step's own text is what it says")
        XCTAssertTrue(text.contains("Do not mention any later step"))
        XCTAssertTrue(text.contains("they say next, or tap Next"))
        XCTAssertFalse(text.contains("similar problem"), "that is for the end")
    }

    func testTheAnswerLineAndTheLastLineOfferASimilarProblem() {
        let answer = LiveContext.showMeStep(number: 8, of: 8, text: "(x, y, z) = (1, 2, 3)", isAnswer: true, isLast: true)
        XCTAssertTrue(answer.hasPrefix("The answer is being written"))
        XCTAssertTrue(answer.contains("offer a similar problem"))
        XCTAssertFalse(answer.contains("tap Next"))
    }

    func testAStepLineStaysUnderTheClipForTheLongestStepTheServerAllows() {
        let text = LiveContext.showMeStep(number: 1, of: 13, text: String(repeating: "x", count: 200), isAnswer: false, isLast: false)
        XCTAssertLessThanOrEqual(text.count, LiveClientEvent.maxTextCharacters)
    }

    func testTheBaseVoiceSaysOneShortPlainLineAndReadsNoMaths() {
        XCTAssertEqual(LiveContext.showMeBaseVoiceStep(number: 3, isLast: false), "Step 3 is on the page. Read along, then tap Next.")
        XCTAssertTrue(LiveContext.showMeBaseVoiceStep(number: 8, isLast: true).contains("Try one like it"))
    }

    func testTheRefusalAndFailureLinesNeverSayAnythingWasWritten() {
        for text in [LiveContext.showMeNotChecked, LiveContext.showMeFailed] {
            XCTAssertFalse(text.contains("is being written"), text)
        }
        XCTAssertTrue(LiveContext.showMeNotChecked.contains("nothing was written on the student's page"))
    }

    func testTheCorrectionLinesNameTheSlipInWordsAndNeverClaimWhatWasNotDone() {
        let done = LiveContext.correctionWritten(line: 3, explanation: "The sign changed when the three moved across.")
        XCTAssertTrue(done.contains("line 3"))
        XCTAssertTrue(done.contains("The sign changed when the three moved across."))
        XCTAssertTrue(done.contains("without reading symbols out"))
        let refused = LiveContext.correctionNotChecked(hint: "Check the signs here")
        XCTAssertTrue(refused.contains("nothing was struck out or written"), "the refusal never says it pointed")
        XCTAssertTrue(refused.contains("Check the signs here"))
        XCTAssertTrue(LiveContext.correctionNoSlip.contains("cannot find a slip"))
        XCTAssertTrue(LiveContext.showMeStillWriting.contains("still writing"))
        XCTAssertTrue(LiveContext.showMeAllWritten.contains("similar problem"))
    }
}

