import Foundation

/// The worked solution of bank problem la-02 (Gaussian elimination on a 3 x 3 system), as the server's `solve` returns it: seven steps, four
/// of them with a 3 x 4 augmented matrix, and the answer. It is the page the first silent run on the iPad (2026-11-29) wrote with overlapping and
/// clipped lines, so the layout tests use it as it is (the app bundle does not carry worked solutions, so it is copied here).
enum La02Fixture {
    static let steps = [
        "Augmented matrix: [1 1 1 | 6; 2 −1 1 | 3; 1 2 −1 | 2]",
        "R2 → R2 − 2R1 and R3 → R3 − R1: [1 1 1 | 6; 0 −3 −1 | −9; 0 1 −2 | −4]",
        "Swap R2 and R3: [1 1 1 | 6; 0 1 −2 | −4; 0 −3 −1 | −9]",
        "R3 → R3 + 3R2: [1 1 1 | 6; 0 1 −2 | −4; 0 0 −7 | −21]",
        "Back-substitute: −7z = −21, so z = 3",
        "y − 2z = −4, so y = −4 + 6 = 2",
        "x + y + z = 6, so x = 6 − 2 − 3 = 1"
    ]
    static let answer = "(x, y, z) = (1, 2, 3)"
    /// The eight lines the tutor writes: the steps, then the answer, with the prefixes the session uses.
    static var lines: [(text: String, prefix: String)] {
        steps.enumerated().map { ($0.element, "\($0.offset + 1).") } + [(answer, "Answer:")]
    }
}
