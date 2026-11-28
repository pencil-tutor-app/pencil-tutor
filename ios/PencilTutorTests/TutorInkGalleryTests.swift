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

    // MARK: - la-02 written, and a correction at the size of the writing it corrects

    private func writeGalleryPicture(strokes: [PKStroke], studentStrokes: [PKStroke] = [], circle: CGRect? = nil, size: CGSize, title: String, name: String, edgeAt: CGFloat? = nil) throws {
        let directory = ProcessInfo.processInfo.environment["TUTOR_INK_GALLERY_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        if let directory { try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        func image(_ drawing: PKDrawing) -> UIImage {
            var result = UIImage()
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                result = drawing.image(from: CGRect(origin: .zero, size: size), scale: 2)
            }
            return result
        }
        let tutor = image(PKDrawing(strokes: strokes))
        let student = studentStrokes.isEmpty ? nil : image(PKDrawing(strokes: studentStrokes))
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if let edgeAt {
                UIColor(white: 0.85, alpha: 1).setFill()
                context.fill(CGRect(x: edgeAt, y: 0, width: 1, height: size.height))
            }
            student?.draw(in: CGRect(origin: .zero, size: size))
            if let circle {
                UIColor.systemRed.setStroke()
                let ring = UIBezierPath(ovalIn: circle)
                ring.lineWidth = 4
                ring.stroke()
            }
            tutor.draw(in: CGRect(origin: .zero, size: size))
            (title as NSString).draw(at: CGPoint(x: 24, y: 14), withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: UIColor.darkGray])
        }
        XCTAssertGreaterThan(png.count, 4_000, "\(name): the picture is not blank")
        let attachment = XCTAttachment(uniformTypeIdentifier: "public.png", name: name, payload: png, userInfo: nil)
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory { try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")) }
    }

    /// The page of the first silent run on the iPad, written with the layout that fixes it: la-02's eight lines on a 1080 pt wide screen (the grey
    /// line is the right margin), each step below the real ink of the one above, nothing past the margin.
    func testDrawTheLa02SolutionFullyWrittenOnA1080PointPage() throws {
        let table = try XCTUnwrap(TutorGlyphTable.bundled)
        let ink = PKInk(.pen, color: TutorInkPage.inkColour)
        let visible = CGRect(x: 0, y: 0, width: 1080, height: 810)
        var strokes: [PKStroke] = []
        var boxes: [CGRect] = []
        var bottom: CGFloat?
        for line in La02Fixture.lines {
            let top = TutorInkFlow.top(after: bottom, firstTop: 60, cap: 24)
            let plan = TutorInkFlow.step(text: line.text, prefix: line.prefix, cap: 24, left: 80, top: top, visible: visible, table: table)
            XCTAssertLessThanOrEqual(plan.box.maxX, visible.maxX - TutorInkFlow.rightMargin + 0.5, "past the margin: \(line.prefix)")
            for stroke in plan.strokes {
                strokes.append(PenStroke.make(points: stroke.points, forces: stroke.forces, times: stroke.times, ink: ink, width: TutorInkPage.penWidth, createdAt: Date()))
            }
            boxes.append(plan.box)
            bottom = max(bottom ?? 0, plan.box.maxY)
        }
        for (above, below) in zip(boxes, boxes.dropFirst()) { XCTAssertLessThan(above.maxY, below.minY, "two steps overlap") }
        try writeGalleryPicture(strokes: strokes, size: CGSize(width: 1080, height: (bottom ?? 0) + 40), title: "la-02 written on a 1080 pt wide page (grey: the right margin)",
                                name: "tutor-ink-ipad-la02-written", edgeAt: visible.maxX - TutorInkFlow.rightMargin)
    }

    /// The correction from the iPad run, at the size of the student's writing: a big black "x = 3" in a 6 pt pen, the "3" struck, the right term above it as
    /// tall as the "3" and as thick as the student's pen.
    func testDrawACorrectionAtTheSizeOfTheStudentsWriting() throws {
        let table = try XCTUnwrap(TutorGlyphTable.bundled)
        let black = PKInk(.pen, color: .black)
        var student: [PKStroke] = []
        for (text, top) in [("3x = 6", 120.0), ("x = 3", 250.0)] {
            let plan = TutorInkScribe.plan(text: text, cap: 44, maxWidth: 700, origin: CGPoint(x: 120, y: top + 44), table: table)
            for stroke in plan.strokes {
                student.append(PenStroke.make(points: stroke.points, forces: stroke.forces, times: stroke.times, ink: black, width: 6, createdAt: Date()))
            }
        }
        let inkStrokes = student.enumerated().map { InkStroke(id: $0.offset, bounds: $0.element.renderBounds, createdAt: Date(timeIntervalSince1970: Double($0.offset))) }
        let lines = LineGrouper().group(inkStrokes)
        XCTAssertEqual(lines.count, 2)
        let line = try XCTUnwrap(lines.last)
        let tags = InkTagger.tags(for: line, strokes: inkStrokes)
        XCTAssertEqual(tags.count, 3, "x, =, 3")
        let struck = try XCTUnwrap(tags.last)
        let visible = CGRect(x: 0, y: 0, width: 1080, height: 810)
        let skipped = Set(struck.strokeIDs)
        let ground = TutorInkGround(strokes: inkStrokes.filter { !skipped.contains($0.id) }.map(\.bounds), circle: line.box.insetBy(dx: -22, dy: -14))
        let correction = TutorInkFlow.correction(struck: [struck.box], typicalHeight: TutorInkFlow.typicalHeight(of: tags), replacement: "2", penWidth: 6, visible: visible,
                                                 ground: ground, table: table)
        let replacementHeight = try XCTUnwrap(TutorInkScribe.bounds(of: correction.writing.strokes.map(\.points))).height
        XCTAssertGreaterThanOrEqual(replacementHeight / struck.box.height, 0.8)
        XCTAssertLessThanOrEqual(replacementHeight / struck.box.height, 1.2)
        let teal = PKInk(.pen, color: TutorInkPage.inkColour)
        let tutor = correction.plan.strokes.map {
            PenStroke.make(points: $0.points, forces: $0.forces, times: $0.times, ink: teal, width: $0.width > 0 ? $0.width : TutorInkPage.penWidth, createdAt: Date())
        }
        try writeGalleryPicture(strokes: tutor, studentStrokes: student, circle: ground.circle, size: CGSize(width: 760, height: 380),
                                title: "a correction as tall as the struck ink, in the student's pen width (\(correction.place.rawValue))", name: "tutor-ink-ipad-correction-scale")
    }

    /// The page where the "2" written above the struck "3" landed on the "=" of the line above (device QA, 2026-11-29): la-01's planted slip as the case file
    /// has it (a 32 pt gap between the lines), and the same page with the lines pressed to 4 pt apart. The replacement goes beside the struck ink with an arrow.
    func testDrawTheCorrectionOnLa01AsPlantedAndOnLinesFourPointsApart() throws {
        let table = try XCTUnwrap(TutorGlyphTable.bundled)
        let black = PKInk(.pen, color: .black)
        let teal = PKInk(.pen, color: TutorInkPage.inkColour)
        for (gap, name, title) in [(La01Page.plantedGap, "tutor-ink-ipad-correction-la01", "la-01 as planted: the 2 goes beside the struck 3, with an arrow"),
                                   (CGFloat(4), "tutor-ink-ipad-correction-tight-lines", "lines 4 pt apart: the same, the 2 touches no other stroke")] {
            let page = try La01Page(gap: gap)
            let struck = try XCTUnwrap(page.tags.last)
            let correction = TutorInkFlow.correction(struck: [struck.box], typicalHeight: TutorInkFlow.typicalHeight(of: page.tags), replacement: "2", penWidth: La01Page.pen,
                                                     visible: CGRect(x: 0, y: 0, width: 1080, height: 810), ground: page.ground(excluding: struck), table: table)
            XCTAssertNotEqual(correction.place, .above, name)
            XCTAssertNotNil(correction.arrow, name)
            XCTAssertGreaterThanOrEqual(page.clearance(of: correction.writing, excluding: struck), 2, name)
            let student = page.polylines.map {
                PenStroke.make(points: $0, forces: Array(repeating: 0.8, count: $0.count), times: (0..<$0.count).map { Double($0) * 0.01 }, ink: black, width: La01Page.pen, createdAt: Date())
            }
            let tutor = correction.plan.strokes.map {
                PenStroke.make(points: $0.points, forces: $0.forces, times: $0.times, ink: teal, width: $0.width > 0 ? $0.width : TutorInkPage.penWidth, createdAt: Date())
            }
            try writeGalleryPicture(strokes: tutor, studentStrokes: student, circle: page.circle, size: CGSize(width: 520, height: 440), title: title, name: name)
        }
    }
}
