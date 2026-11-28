import XCTest
@testable import PencilTutor

/// The tutor's handwriting layout, checked against numbers computed by the Python reference it is ported from
/// (tools/handwriting/tutor_ink.py, written to Resources/tutor-ink-goldens.json by tutor_ink_goldens.py): rows, polylines, points, width,
/// height, bounding box and fallbacks for every construct, so the two cannot drift apart unseen. Pure arithmetic: no canvas, no sound.
final class TutorInkLayoutTests: XCTestCase {
    private var table: TutorGlyphTable!

    override func setUpWithError() throws {
        table = try XCTUnwrap(TutorGlyphTable.bundled, "the app bundle holds tutor-glyphs.json: \(TutorGlyphTable.loadFailure ?? "?")")
    }

    private func goldens() throws -> [[String: Any]] {
        let url = try XCTUnwrap(Bundle(for: TutorInkLayoutTests.self).url(forResource: "tutor-ink-goldens", withExtension: "json"))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap(object?["cases"] as? [[String: Any]])
    }

    func testEveryConstructLaysOutExactlyAsThePythonReferenceDoes() throws {
        let cases = try goldens()
        XCTAssertGreaterThanOrEqual(cases.count, 19)
        for golden in cases {
            let name = golden["name"] as! String
            let maxWidth = (golden["max_width"] as! NSNumber).doubleValue
            let result: InkRows
            if let minCap = (golden["min_cap"] as? NSNumber)?.doubleValue {
                // A step with a wide matrix is made smaller, never below min_cap, to fit the line: the cap it ends on is the reference's.
                let fitted = TutorInkLayout.writeRowsFitting(golden["text"] as! String, cap: golden["cap"] as! Double, maxWidth: maxWidth, minCap: minCap,
                                                             prefix: golden["prefix"] as? String ?? "", table: table)
                result = fitted.rows
                XCTAssertEqual(fitted.cap, (golden["cap_used"] as! NSNumber).doubleValue, accuracy: 0.011, "\(name): the cap it was fitted at")
            } else {
                result = TutorInkLayout.writeRows(golden["text"] as! String, cap: golden["cap"] as! Double, maxWidth: maxWidth,
                                                  prefix: golden["prefix"] as? String ?? "", table: table)
            }
            let paths = TutorInkLayout.paths(result, origin: .zero)
            XCTAssertEqual(result.rows.count, golden["rows"] as? Int, "\(name): rows")
            XCTAssertEqual(paths.count, golden["polylines"] as? Int, "\(name): polylines")
            XCTAssertEqual(paths.reduce(0) { $0 + $1.count }, golden["points"] as? Int, "\(name): points")
            XCTAssertEqual(result.width, (golden["width"] as! NSNumber).doubleValue, accuracy: 0.011, "\(name): width")
            XCTAssertEqual(result.height, (golden["height"] as! NSNumber).doubleValue, accuracy: 0.011, "\(name): height")
            let xs = paths.flatMap { $0.map { Double($0.x) } }, ys = paths.flatMap { $0.map { Double($0.y) } }
            let box = (golden["bbox"] as! [NSNumber]).map(\.doubleValue)
            XCTAssertEqual(xs.min()!, box[0], accuracy: 0.011, "\(name): left")
            XCTAssertEqual(ys.min()!, box[1], accuracy: 0.011, "\(name): top")
            XCTAssertEqual(xs.max()!, box[2], accuracy: 0.011, "\(name): right")
            XCTAssertEqual(ys.max()!, box[3], accuracy: 0.011, "\(name): bottom")
            XCTAssertEqual(result.fallbacks, golden["fallbacks"] as? [String], "\(name): fallbacks")
            // The pen path the iPad writes (leaned, resampled, smoothed) has the number of points the reference's does.
            let pen = TutorInkScribe.penPaths(result, origin: .zero)
            XCTAssertEqual(pen.reduce(0) { $0 + $1.count }, golden["pen_points"] as? Int, "\(name): pen points")
        }
    }

    func testACharacterWithNoGlyphIsDrawnAsABoxAndLabelledNeverThrownOrDropped() {
        let result = TutorInkLayout.writeRows("x ✱ y", cap: 24, maxWidth: 700, table: table)
        XCTAssertEqual(result.fallbacks, ["glyph_missing"])
        let withBox = TutorInkLayout.paths(result, origin: .zero).count
        let without = TutorInkLayout.paths(TutorInkLayout.writeRows("x  y", cap: 24, maxWidth: 700, table: table), origin: .zero).count
        XCTAssertEqual(withBox, without + 1, "one more polyline: the open box")
    }

    func testEveryCharacterOfARepresentativeSolutionCanBeWrittenAndNothingFallsBack() {
        let lines = [
            "R2 → R2 − 2R1 and R3 → R3 − R1: [1 1 1 | 6; 0 −3 −1 | −9; 0 1 −2 | −4]",
            "Σ_{k=1}^{20} k = 20·21/2 = 210 and √(x² + 1) ≥ ∛27 ≈ 3",
            "¬p ∧ q ≡ ¬(p ∨ ¬q), so ∀x ∃y: x ∈ ℝ ⇒ y ∉ ∅ ✓",
            "⌈x⌉ + ⌊y⌋ ≤ ‖v‖ ∠ABC = 30° (θ = π/6) A⁻¹ Mᵀ ½ ⟨u, v⟩ ∪ ∩ ⊆ ⊢ ∎"
        ]
        for line in lines {
            XCTAssertTrue(line.unicodeScalars.allSatisfy { table.canWrite(Character($0)) }, "a character of this line has no glyph: \(line)")
            XCTAssertEqual(TutorInkLayout.writeRows(line, cap: 24, maxWidth: 900, table: table).fallbacks, [], line)
        }
    }

    func testAStepLongerThanTheLineWrapsBetweenWordsAndNothingIsCut() {
        let words = (1...30).map { "word\($0)" }
        let text = words.joined(separator: " ")
        let narrow = TutorInkLayout.writeRows(text, cap: 24, maxWidth: 320, table: table)
        XCTAssertGreaterThan(narrow.rows.count, 4)
        for row in narrow.rows { XCTAssertLessThanOrEqual(row.x + row.box.width, 320 + 14, "a row is no wider than the line (plus its trailing space)") }
        let wide = TutorInkLayout.writeRows(text, cap: 24, maxWidth: 100_000, table: table)
        XCTAssertEqual(wide.rows.count, 1)
        // Every character is there: the same ink, however it is wrapped, apart from the spaces at a wrap that are not ink.
        let narrowPolylines = TutorInkLayout.paths(narrow, origin: .zero).count
        let widePolylines = TutorInkLayout.paths(wide, origin: .zero).count
        XCTAssertEqual(narrowPolylines, widePolylines, "wrapping loses no stroke")
    }

    func testOnlyTheLastFactorOfAProductIsNeverStackedOverABar() {
        let stacked = TutorInkLayout.tokenize("(a + b)/(c + d)", table: table)
        XCTAssertEqual(stacked.count, 1)
        if case .frac = stacked[0] {} else { XCTFail("a bracketed numerator and denominator stack") }
        let product = TutorInkLayout.tokenize("m(m + 1)(m + 2)/3", table: table)
        XCTAssertFalse(product.contains { if case .frac = $0 { return true } else { return false } }, "the bar would claim only (m + 2)")
    }

    func testAnUnbalancedBracketStaysAsTheCharactersItWas() {
        let tokens = TutorInkLayout.tokenize("(a + b", table: table)
        XCTAssertEqual(tokens.first, .char("("))
        XCTAssertFalse(tokens.contains { if case .group = $0 { return true } else { return false } })
    }

    func testTheGlyphTableHoldsWhatThePythonBuildMade() {
        XCTAssertGreaterThan(table.glyphs.count, 200)
        XCTAssertNotNil(table.glyph(for: "✓"))
        XCTAssertNotNil(table.glyph(for: "∧"), "a symbol the old synthesizer threw on")
        XCTAssertNotNil(table.glyph(for: "–"), "an alias: the en dash draws as a minus")
        XCTAssertTrue(table.canWrite("²") && table.canWrite("ₙ") && table.canWrite("½") && table.canWrite("∛"), "constructs count as writable")
        XCTAssertFalse(table.canWrite("✱"))
    }
}
