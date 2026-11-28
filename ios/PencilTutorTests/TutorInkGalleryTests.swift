import PencilKit
import XCTest
@testable import PencilTutor

/// The tutor's ink for every construct in the inventory (docs/evals/2026-11-28-tutor-ink-inventory.md), drawn with PencilKit's own pen
/// renderer exactly as the tutor's layer shows it, into PNG pictures a person can judge for legibility. Every picture is attached to the
/// test result; with TUTOR_INK_GALLERY_DIR set (CI does: TEST_RUNNER_TUTOR_INK_GALLERY_DIR) the files are written there and uploaded as
/// the "tutor-ink-gallery" artifact. The lines are real worked-solution lines from the problem bank (the shortest long-enough example and
/// the longest that fits, per construct). Each must lay out with no character falling back to a box. No sound, no app launch.
@MainActor
final class TutorInkGalleryTests: XCTestCase {
    private static let items: [(group: String, title: String, lines: [String])] = [
        ("plain", "plain equation", ["4.75 + 3.60 = 8.35",
            "But x = 4 is the non-permissible value (it makes the denominators 0), so it is extraneous."]),
        ("powers", "powers", ["Product: 4x⁴y^(−2)",
            "After folding, the base is (30 − 2x) by (30 − 2x) and the height is x, so V = x(30 − 2x)²."]),
        ("subscripts", "subscripts", ["[p]_B = (2, 1, −1)",
            "Only 2 pivots for 3 unknowns, so c₃ is free and there are nonzero solutions: dependent"]),
        ("fractions", "stacked fractions", ["P(not blue) = 7/10",
            "Let x = distance from the post and s = shadow length. Similar triangles: s/1.8 = (x + s)/5"]),
        ("roots", "square roots", ["25^(1/2) = √25 = 5",
            "x = 0 gives √4 = 2 but 0 − 2 = −2, so reject. x = 5 gives √9 = 3 and 5 − 2 = 3, so y = 3."]),
        ("cuberoots", "cube and fourth roots", ["∛54 = ∛27 · ∛2 = 3∛2",
            "(a) The index 3 goes in the denominator and the power 2 in the numerator: ∛(x²) = x^(2/3)."]),
        ("matrices", "matrices", ["A⁻¹ = [3 −1; −5 2]",
            "AB = [1(2) + 0(0) + 2(3), 1(1) + 0(−1) + 2(4); −1(2) + 3(0) + 1(3), −1(1) + 3(−1) + 1(4)]"]),
        ("limits", "sums with limits", ["Σ_{k=1}^{20} k = 20·21/2 = 210",
            "Inductive hypothesis: assume Σ_{k=1}^{m} k(k + 1) = m(m + 1)(m + 2)/3 for some m ≥ 1"]),
        ("greek", "Greek", ["cos θ = x/r = −3/5",
            "The rider starts at the minimum, so use a reflected cosine: h(t) = −10 cos(πt/20) + 12"]),
        ("arrows", "arrows", ["As x → 0⁺, −2√x → 0",
            "As x → ∞, x e^(−x) = x/eˣ → 0 (the exponential wins), so y = 0 is a horizontal asymptote"]),
        ("logic", "logic signs", ["≡ ¬p   (identity law)",
            "Inverse ¬p → ¬q: if not divisible by 6 then not divisible by 3. False: 3 again"]),
        ("sets", "sets", ["W is a subspace of ℝ³",
            "Write 1 if the element is in the set and 0 if not; columns A B C | A−(B∩C) | (A−B)∪(A−C)"]),
        ("marks", "marks", ["∠B = 73°, ∠C = 55°",
            "n + 1 is an integer, so the sum is 3 times an integer. It is divisible by 3 for every n. ∎"]),
        ("brackets", "tall brackets", ["P(not blue) = 7/10",
            "f′(x) = 6x² − 18x + 12 = 6(x − 1)(x − 2); critical numbers x = 1 and x = 2, both in [0, 3]"])
    ]

    func testDrawTheTutorsInkForEveryConstructAndEveryLineLaysOutWithoutAFallback() throws {
        let table = try XCTUnwrap(TutorGlyphTable.bundled)
        let directory = ProcessInfo.processInfo.environment["TUTOR_INK_GALLERY_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        if let directory { try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true) }
        XCTAssertGreaterThanOrEqual(Self.items.count, 14)
        let ink = PKInk(.pen, color: TutorInkPage.inkColour)

        for item in Self.items {
            var strokes: [PKStroke] = []
            var y = 70.0
            for text in item.lines {
                let plan = TutorInkScribe.plan(text: text, cap: 24, maxWidth: 900, origin: CGPoint(x: 40, y: y + 30), table: table)
                XCTAssertEqual(plan.fallbacks, [], "\(item.group): a character has no glyph in: \(text)")
                XCTAssertFalse(plan.strokes.isEmpty, "\(item.group): nothing was drawn for: \(text)")
                for stroke in plan.strokes {
                    strokes.append(PenStroke.make(points: stroke.points, forces: stroke.forces, times: stroke.times, ink: ink,
                                                  width: TutorInkPage.penWidth, createdAt: Date()))
                }
                y = Double(plan.box.maxY) + 44
            }
            let size = CGSize(width: 1000, height: y + 10)
            let drawing = PKDrawing(strokes: strokes)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            var inkImage = UIImage()
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                inkImage = drawing.image(from: CGRect(origin: .zero, size: size), scale: 2)
            }
            let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                inkImage.draw(in: CGRect(origin: .zero, size: size))
                (item.title as NSString).draw(at: CGPoint(x: 24, y: 18), withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .medium),
                                                                                         .foregroundColor: UIColor.darkGray])
            }
            XCTAssertGreaterThan(png.count, 4_000, "\(item.group): the picture is not blank")
            let name = "tutor-ink-ipad-\(item.group)"
            let attachment = XCTAttachment(uniformTypeIdentifier: "public.png", name: name, payload: png, userInfo: nil)
            attachment.lifetime = .keepAlways
            add(attachment)
            if let directory { try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")) }
        }
    }
}
