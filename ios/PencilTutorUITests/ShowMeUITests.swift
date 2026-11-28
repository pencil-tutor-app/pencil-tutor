import XCTest

/// Show me how, written on the page: the button on a bank problem makes the tutor write the first step in its own ink on the page (the
/// layer above the canvas, no side panel), Next writes the others and then the answer, Try one like it swaps the page to a checked practice
/// problem that takes ink and gets a look, Clear tutor ink takes it all off; a typed problem the tutor cannot check writes nothing and says
/// so; and on a circled line the same button strikes the wrong term and writes the right one above it.
/// Run on CI (ios.yml) against the scripted tutor, launched with --silent; they attach screenshots as receipts. Not run on the laptop.
final class ShowMeUITests: XCTestCase {
    private let course = "bc-math-9-unit-3"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--scripted-client", "--any-input", "--silent", "-lastCourseSlug", ""]
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(uniformTypeIdentifier: "public.png", name: name,
                                       payload: XCUIScreen.main.screenshot().pngRepresentation, userInfo: nil)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openCourse(_ app: XCUIApplication) {
        let row = element(app, "course-\(course)")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the course is on the picker")
        row.tap()
    }

    private func open(problem id: String, in app: XCUIApplication) {
        openCourse(app)
        let row = element(app, "problem-\(id)")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "problem \(id) is in the list")
        row.tap()
        XCTAssertTrue(element(app, "drawingCanvas").waitForExistence(timeout: 10))
    }

    private func waitForStatus(_ app: XCUIApplication, containing text: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element(app, "testStatus"))
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The tutor's layer says what it holds ("strokes=N lines=M") in its accessibility value.
    private func waitForTutorInk(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "value CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element(app, "tutorInkCanvas"))
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func tutorInkValue(_ app: XCUIApplication) -> String { (element(app, "tutorInkCanvas").value as? String) ?? "?" }

    private func drawLine(_ row: Int, on canvas: XCUIElement) {
        for stroke in 0..<4 {
            let x = 0.12 + 0.17 * Double(stroke)
            let y = 0.22 + 0.20 * Double(row)
            let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: x + 0.12, dy: y + 0.03))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
    }

    func testShowMeHowThenTryOneLikeItSwapsThePageToAPracticeProblemThatTakesInkAndGetsALook() throws {
        let app = launchApp()
        open(problem: "u3-01", in: app)
        XCTAssertTrue(element(app, "tutorInkCanvas").waitForExistence(timeout: 10), "the tutor's layer is on the page from the start")
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=0", timeout: 5), "and holds nothing yet: \(tutorInkValue(app))")

        let button = element(app, "showMeHowButton")
        XCTAssertTrue(button.waitForExistence(timeout: 10), "every problem page has Show me how in the action pill")
        XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "a tap target of at least 44 pt")
        screenshot("60-show-me-how-button")
        button.tap()

        XCTAssertTrue(waitForTutorInk(app, containing: "lines=1"), "the first step is written on the page; the layer says: \(tutorInkValue(app))")
        XCTAssertFalse(element(app, "showMeSidePanel").exists, "there is no side panel any more")
        let next = element(app, "showMeNextButton")
        XCTAssertTrue(next.waitForExistence(timeout: 10), "Next is in the pill while steps are still to come")
        XCTAssertGreaterThanOrEqual(next.frame.height, 43.5)
        XCTAssertFalse(element(app, "tryOneLikeItButton").exists, "Try one like it comes after the last line")
        screenshot("61-the-first-step-written-on-the-page")

        next.tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=2"), "Next writes the second line: \(tutorInkValue(app))")
        screenshot("62-the-second-step-written")
        XCTAssertTrue(element(app, "showMeNextButton").waitForExistence(timeout: 10))
        element(app, "showMeNextButton").tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=3"), "then the answer: \(tutorInkValue(app))")

        let tryOne = element(app, "tryOneLikeItButton")
        XCTAssertTrue(tryOne.waitForExistence(timeout: 10), "after the last line, Try one like it is in the pill")
        XCTAssertGreaterThanOrEqual(tryOne.frame.height, 43.5)
        XCTAssertFalse(element(app, "showMeNextButton").exists, "and Next has gone")
        screenshot("63-the-whole-solution-written")

        let clear = element(app, "clearTutorInkButton")
        XCTAssertTrue(clear.exists, "Clear tutor ink is in the pill once the tutor has written")
        XCTAssertGreaterThanOrEqual(clear.frame.height, 43.5)

        tryOne.tap()
        let prompt = element(app, "problemPrompt")
        let swapped = NSPredicate(format: "label CONTAINS %@", "3x + 2 = 14")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: swapped, object: prompt)], timeout: 20), .completed,
                       "the page becomes the practice problem; the card says: \(prompt.label)")
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=0", timeout: 10), "a new page starts without the old page's ink: \(tutorInkValue(app))")
        screenshot("64-practice-page-after-try-one-like-it")

        let page = element(app, "drawingCanvas")
        for line in 0..<2 { drawLine(line, on: page) }
        XCTAssertTrue(waitForStatus(app, containing: "strokes=8", timeout: 10), "status was: \(element(app, "testStatus").label)")
        XCTAssertTrue(waitForStatus(app, containing: "last=wait", timeout: 20), "the swapped page gets a look; status was: \(element(app, "testStatus").label)")
        screenshot("65-practice-page-took-ink-and-got-a-look")

        element(app, "showMeHowButton").tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=1"), "Show me how works on the practice page too: \(tutorInkValue(app))")
        XCTAssertTrue(waitForStatus(app, containing: "strokes=8", timeout: 5), "and the student's own strokes are still eight, none of the tutor's: \(element(app, "testStatus").label)")
    }

    func testClearTutorInkTakesEverythingOffAndShowMeHowStartsAgainFromTheFirstStep() throws {
        let app = launchApp()
        open(problem: "u3-01", in: app)
        element(app, "showMeHowButton").tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=1"))
        let clear = element(app, "clearTutorInkButton")
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Clear tutor ink is in the pill while the tutor has ink on the page")
        clear.tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=0", timeout: 10), "everything comes off: \(tutorInkValue(app))")
        XCTAssertFalse(element(app, "showMeNextButton").exists, "nothing is being shown any more")
        XCTAssertFalse(element(app, "clearTutorInkButton").exists, "and the button goes with the ink")
        element(app, "showMeHowButton").tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=1"), "Show me how starts again from the first step: \(tutorInkValue(app))")
    }

    func testATypedProblemTheTutorCannotCheckWritesNothingAndSaysSo() throws {
        let app = launchApp()
        openCourse(app)
        let ownRow = element(app, "ownProblemRow")
        XCTAssertTrue(ownRow.waitForExistence(timeout: 10))
        ownRow.tap()
        let field = element(app, "ownProblemField")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("x + 1 = 2, no confident answer")
        element(app, "ownProblemStartButton").tap()
        XCTAssertTrue(element(app, "drawingCanvas").waitForExistence(timeout: 15))

        let button = element(app, "showMeHowButton")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()

        let banner = element(app, "statusBanner")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "the tutor says it could not work this one out")
        XCTAssertTrue(banner.label.contains("couldn't work this one out"), "it said: \(banner.label)")
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=0", timeout: 3), "nothing unchecked is written: \(tutorInkValue(app))")
        XCTAssertFalse(element(app, "showMeNextButton").exists)
        XCTAssertFalse(element(app, "tryOneLikeItButton").exists, "and there is nothing to build a problem on")
        screenshot("66-show-me-how-not-checked")
    }

    func testOnACircledLineShowMeHowStrikesTheWrongTermAndWritesTheRightOneAboveIt() throws {
        let app = launchApp()
        open(problem: "u3-04", in: app)
        let canvas = element(app, "drawingCanvas")
        for row in 0..<3 { drawLine(row, on: canvas) }
        XCTAssertTrue(waitForStatus(app, containing: "strokes=12", timeout: 10), "status was: \(element(app, "testStatus").label)")
        let circle = element(app, "interruptEllipse")
        XCTAssertTrue(circle.waitForExistence(timeout: 20), "the scripted tutor circles line 2; status was: \(element(app, "testStatus").label)")
        screenshot("67-line-two-circled-before-the-correction")

        element(app, "showMeHowButton").tap()
        XCTAssertTrue(waitForTutorInk(app, containing: "lines=1"), "the correction is written on the page: \(tutorInkValue(app))")
        XCTAssertFalse(element(app, "showMeNextButton").exists, "a correction is one piece of writing, not a solution to step through")
        XCTAssertTrue(waitForStatus(app, containing: "strokes=12", timeout: 5), "the student's own strokes are untouched: \(element(app, "testStatus").label)")
        screenshot("68-the-wrong-term-struck-and-the-right-one-written-above")
    }
}
