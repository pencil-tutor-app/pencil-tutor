import CoreGraphics
import Foundation

/// The single-stroke pen glyphs the tutor writes with: the Hershey occidental set plus a few dozen symbols drawn as strokes, in
/// `shared/tutor-ink/glyphs.json` (built by `tools/handwriting/tutor_glyphs.py`, bundled as `tutor-glyphs.json` by
/// `Scripts/bundle_problems.py`). Coordinates are Hershey units: x to the right of the glyph's centre, y down, baseline at `baseY`,
/// capital height `capUnits`. The same file drives the Python reference (`tools/handwriting/tutor_ink.py`) the layout is ported from.
struct TutorGlyph: Equatable {
    let left: Double
    let right: Double
    /// Polylines in writing order, each of at least two points.
    let strokes: [[CGPoint]]
}

struct TutorGlyphTable {
    let capUnits: Double
    let baseY: Double
    let spaceUnits: Double
    let glyphs: [Character: TutorGlyph]
    let superscripts: [Character: Character]
    let subscripts: [Character: Character]
    /// A vulgar fraction such as ½ as its numerator and denominator.
    let fractions: [Character: (numerator: Character, denominator: Character)]
    /// Root signs by their index: "" for √, "3" for ∛, "4" for ∜.
    let roots: [Character: String]
    let aliases: [Character: Character]

    enum LoadError: Error, CustomStringConvertible {
        case notFound
        case invalid(String)

        var description: String {
            switch self {
            case .notFound: return "tutor-glyphs.json is not in the app bundle"
            case .invalid(let why): return "tutor-glyphs.json is not valid: \(why)"
            }
        }
    }

    private struct RawGlyph: Decodable {
        let w: [Double]
        let s: [[[Double]]]
    }

    private struct RawTable: Decodable {
        let capUnits: Double
        let baseY: Double
        let spaceUnits: Double
        let superscripts: [String: String]
        let subscripts: [String: String]
        let fractions: [String: [String]]
        let roots: [String: String]
        let aliases: [String: String]
        let glyphs: [String: RawGlyph]
    }

    init(data: Data) throws {
        let raw: RawTable
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            raw = try decoder.decode(RawTable.self, from: data)
        } catch {
            throw LoadError.invalid(String(describing: error))
        }
        func character(_ text: String) throws -> Character {
            let scalars = Array(text.unicodeScalars)
            guard scalars.count == 1 else { throw LoadError.invalid("a table key or value that is not one character: \(text)") }
            return Character(scalars[0])
        }
        var glyphs: [Character: TutorGlyph] = [:]
        for (key, value) in raw.glyphs {
            guard value.w.count == 2, value.w[0] < value.w[1] else { throw LoadError.invalid("bad bearings for glyph \(key)") }
            var strokes: [[CGPoint]] = []
            for line in value.s {
                let points = line.compactMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
                guard points.count == line.count, points.count >= 2 else { throw LoadError.invalid("a stroke of glyph \(key) has fewer than 2 points") }
                strokes.append(points)
            }
            glyphs[try character(key)] = TutorGlyph(left: value.w[0], right: value.w[1], strokes: strokes)
        }
        self.capUnits = raw.capUnits
        self.baseY = raw.baseY
        self.spaceUnits = raw.spaceUnits
        self.glyphs = glyphs
        self.superscripts = try Dictionary(uniqueKeysWithValues: raw.superscripts.map { (try character($0.key), try character($0.value)) })
        self.subscripts = try Dictionary(uniqueKeysWithValues: raw.subscripts.map { (try character($0.key), try character($0.value)) })
        self.fractions = try Dictionary(uniqueKeysWithValues: raw.fractions.map { entry in
            guard entry.value.count == 2 else { throw LoadError.invalid("a fraction needs two parts: \(entry.key)") }
            return (try character(entry.key), (try character(entry.value[0]), try character(entry.value[1])))
        })
        self.roots = try Dictionary(uniqueKeysWithValues: raw.roots.map { (try character($0.key), $0.value) })
        self.aliases = try Dictionary(uniqueKeysWithValues: raw.aliases.map { (try character($0.key), try character($0.value)) })
    }

    /// The table bundled with the app. Loaded once; nil (and `loadFailure` says why) when the file is missing or broken, in which case
    /// the tutor cannot write and says so in the log instead of crashing.
    static let bundled: TutorGlyphTable? = {
        do {
            guard let url = Bundle.main.url(forResource: "tutor-glyphs", withExtension: "json") else { throw LoadError.notFound }
            return try TutorGlyphTable(data: Data(contentsOf: url))
        } catch {
            loadFailure = String(describing: error)
            return nil
        }
    }()
    static var loadFailure: String?

    func glyph(for character: Character) -> TutorGlyph? {
        if let glyph = glyphs[character] { return glyph }
        if let alias = aliases[character] { return glyphs[alias] }
        return nil
    }

    /// True when the character is a space, has a glyph, or is drawn through a construct (a raised or lowered script, a vulgar fraction,
    /// a root sign). The same rule as `server/test/tutor-ink-glyphs.test.ts`.
    func canWrite(_ character: Character) -> Bool {
        character.isWhitespace || glyph(for: character) != nil || superscripts[character] != nil || subscripts[character] != nil
            || fractions[character] != nil || roots[character] != nil
    }
}
