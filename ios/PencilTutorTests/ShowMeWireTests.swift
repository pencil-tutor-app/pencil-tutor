import XCTest
@testable import PencilTutor

/// "Show me how" on the wire: the solve request and reply, and the two consult fields that let the page reader answer `show_me`.
final class ShowMeWireTests: XCTestCase {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    func testASolveRequestIsSnakeCaseAndLeavesOutWhatABankProblemDoesNotHave() throws {
        let bank = try json(TeachSolveRequest(sessionId: "s", course: "linear-algebra", problemId: "la-02"))
        XCTAssertEqual(bank["action"] as? String, "solve")
        XCTAssertEqual(bank["session_id"] as? String, "s")
        XCTAssertEqual(bank["course"] as? String, "linear-algebra")
        XCTAssertEqual(bank["problem_id"] as? String, "la-02")
        XCTAssertNil(bank["problem_text"])
        XCTAssertNil(bank["problem_ref"])
        XCTAssertNil(bank["sessionId"], "snake_case on the wire")

        let practice = Problem.practice(courseSlug: "bc-math-9-unit-3", promptPlain: "Solve 3x + 2 = 14", ref: "sealed-ref")
        let sent = try json(TeachSolveRequest(sessionId: "s", course: "bc-math-9-unit-3", problemId: practice.id,
                                              problemText: practice.problemTextForServer, problemRef: practice.problemRef))
        XCTAssertEqual(sent["problem_id"] as? String, "own:bc-math-9-unit-3")
        XCTAssertEqual(sent["problem_text"] as? String, "Solve 3x + 2 = 14", "the server opens the reference against this statement")
        XCTAssertEqual(sent["problem_ref"] as? String, "sealed-ref")
    }

    func testASolveReplyDecodesTheStepsAndANotCheckedReplyHasNone() throws {
        let stored = #"{"solution":{"steps":["a","b","c","d","e","f","g"],"final_answer":"x = 1"},"reason":null,"model":"stored","latency_ms":4,"request_id":"r1"}"#
        let decoded = try JSONDecoder().decode(TeachSolveResponse.self, from: Data(stored.utf8))
        XCTAssertEqual(decoded.solution?.steps.count, 7, "however many steps the bank has")
        XCTAssertEqual(decoded.solution?.finalAnswer, "x = 1")
        XCTAssertNil(decoded.reason)
        XCTAssertEqual(decoded.model, "stored")
        XCTAssertEqual(decoded.requestId, "r1")

        let refused = #"{"solution":null,"reason":"not_checked","model":"gpt-6.1-sol","latency_ms":9}"#
        let none = try JSONDecoder().decode(TeachSolveResponse.self, from: Data(refused.utf8))
        XCTAssertNil(none.solution)
        XCTAssertEqual(none.reason, "not_checked")
    }

    func testAConsultRequestSendsShowMeOkOnlyWhenSet() throws {
        let plain = ConsultRequest(sessionId: "s", problemId: "u3-01", drawingRevision: 1, imagePngBase64: "B", question: "q", recent: [])
        XCTAssertNil(try json(plain)["show_me_ok"], "left out unless the app can show")
        var able = plain
        able.showMeOk = true
        XCTAssertEqual(try json(able)["show_me_ok"] as? Bool, true)
        XCTAssertNil(try json(able)["showMeOk"], "snake_case on the wire")
    }

    func testAConsultReplyDecodesShowMeAndAnOlderReplyHasNone() throws {
        let show = try JSONDecoder().decode(ConsultResponse.self, from: Data(#"{"answer_text":"","show_me":true,"model":"m","request_id":"r"}"#.utf8))
        XCTAssertEqual(show.showMe, true)
        XCTAssertEqual(show.answerText, "")
        let words = try JSONDecoder().decode(ConsultResponse.self, from: Data(#"{"answer_text":"Line two has a slip.","model":"m"}"#.utf8))
        XCTAssertNil(words.showMe)
        XCTAssertEqual(words.answerText, "Line two has a slip.")
    }

    func testACorrectRequestIsSnakeCaseAndCarriesTheTagsInPicturePixels() throws {
        let request = TeachCorrectRequest(
            sessionId: "s", course: "bc-math-9-unit-3", problemId: "u3-04", drawingRevision: 12, imagePngBase64: "B", flaggedLine: 2,
            tags: [TeachTagWire(id: 1, x: 10, y: 20, w: 30, h: 40), TeachTagWire(id: 2, x: 60, y: 20, w: 30, h: 40)]
        )
        let sent = try json(request)
        XCTAssertEqual(sent["action"] as? String, "correct")
        XCTAssertEqual(sent["drawing_revision"] as? Int, 12)
        XCTAssertEqual(sent["flagged_line"] as? Int, 2)
        XCTAssertEqual(sent["image_png_base64"] as? String, "B")
        XCTAssertNil(sent["problem_text"])
        XCTAssertNil(sent["problem_ref"])
        let tags = try XCTUnwrap(sent["tags"] as? [[String: Any]])
        XCTAssertEqual(tags.map { $0["id"] as? Int }, [1, 2])
        XCTAssertEqual(tags[0]["w"] as? Double, 30)
        XCTAssertNil(sent["drawingRevision"], "snake_case on the wire")
    }

    func testACorrectReplyDecodesTheCorrectionAndARefusalHasNone() throws {
        let applied = #"{"correction":{"tags":[2],"replacement":"144","explanation":"Four times thirty-six is 144."},"reason":null,"drawing_revision":12,"model":"m","latency_ms":9,"request_id":"r"}"#
        let decoded = try JSONDecoder().decode(TeachCorrectResponse.self, from: Data(applied.utf8))
        XCTAssertEqual(decoded.correction, TeachCorrection(tags: [2], replacement: "144", explanation: "Four times thirty-six is 144."))
        XCTAssertEqual(decoded.drawingRevision, 12)
        let refused = try JSONDecoder().decode(TeachCorrectResponse.self, from: Data(#"{"correction":null,"reason":"not_checked","drawing_revision":12}"#.utf8))
        XCTAssertNil(refused.correction)
        XCTAssertEqual(refused.reason, "not_checked")
    }

    func testTheTutorsInkTravelsAsTutorWroteOnAConsultAndAnAskAndIsLeftOutWhenThereIsNone() throws {
        let wrote = [TutorWroteWire(n: 1, kind: "step", text: "2x = 8"), TutorWroteWire(n: 2, kind: "correction", text: "144")]
        var consult = ConsultRequest(sessionId: "s", problemId: "u3-01", drawingRevision: 1, imagePngBase64: "B", question: "q", recent: [])
        XCTAssertNil(try json(consult)["tutor_wrote"])
        consult.tutorWrote = wrote
        let sent = try XCTUnwrap(try json(consult)["tutor_wrote"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["n"] as? Int }, [1, 2])
        XCTAssertEqual(sent[1]["kind"] as? String, "correction")
        XCTAssertEqual(sent[0]["text"] as? String, "2x = 8")
        var ask = AskRequest(sessionId: "s", problemId: "u3-01", drawingRevision: 1, audioBase64: "A", imagePngBase64: "B")
        XCTAssertNil(try json(ask)["tutor_wrote"])
        ask.tutorWrote = wrote
        XCTAssertEqual((try json(ask)["tutor_wrote"] as? [[String: Any]])?.count, 2)
    }

    func testAConsultReplyDecodesShowMeNextAndAnOlderReplyHasNone() throws {
        let next = try JSONDecoder().decode(ConsultResponse.self, from: Data(#"{"answer_text":"","show_me_next":true,"model":"m"}"#.utf8))
        XCTAssertEqual(next.showMeNext, true)
        XCTAssertNil(next.showMe)
        let words = try JSONDecoder().decode(ConsultResponse.self, from: Data(#"{"answer_text":"Line two has a slip."}"#.utf8))
        XCTAssertNil(words.showMeNext)
    }

    func testTheScriptedTutorStrikesTheFirstTagAndWritesTheRightTermWhateverThePageHolds() async throws {
        let reply = try await ScriptedTutorClient().teachCorrect(TeachCorrectRequest(
            sessionId: "s", course: "c", problemId: "u3-04", drawingRevision: 7, imagePngBase64: "B", flaggedLine: 2, tags: [TeachTagWire(id: 1, x: 0, y: 0, w: 1, h: 1)]))
        XCTAssertEqual(reply.correction, ScriptedTutorClient.scriptedCorrection)
        XCTAssertEqual(reply.drawingRevision, 7, "the answer says which page it is for")
    }

    func testTheScriptedTutorSolvesAnythingAndIsNotSureAboutOneStatement() async throws {
        let scripted = ScriptedTutorClient()
        let sure = try await scripted.teachSolve(TeachSolveRequest(sessionId: "s", course: "c", problemId: "u3-01"))
        XCTAssertEqual(sure.solution, ScriptedTutorClient.scriptedSolution)
        let unsure = try await scripted.teachSolve(TeachSolveRequest(sessionId: "s", course: "c", problemId: "own:c", problemText: "x + 1 = 2, No Confident Answer"))
        XCTAssertNil(unsure.solution)
        XCTAssertEqual(unsure.reason, "not_checked")
    }
}
