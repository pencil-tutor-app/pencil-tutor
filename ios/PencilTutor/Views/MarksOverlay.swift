import SwiftUI

/// The tutor's marks, drawn above the canvas and separate from the student's ink.
/// Touches pass straight through to the canvas underneath, except on each callout's "Not a mistake" button: that button is the
/// only thing here that takes a touch (the circle, the hint words and the callout's card are all switched off for hit testing, so
/// ink written, scrolled or pinched right next to the button, or under the card, still reaches the canvas).
///
/// The page scrolls and zooms, the overlay does not: a mark's box is in page points (the same numbers as the ink and the line
/// boxes), so it is multiplied by the zoom and the whole layer is shifted up and left by the canvas's scroll offset
/// (`screen = page * zoom - offset`), which keeps a circle on its line while the page moves or is pinched. Only the circle
/// scales; the callout keeps its reading size at any zoom. The overlay's own frame is the visible canvas, so anything scrolled
/// off screen is clipped. The callout is placed against the part of the page on screen (beside, under or above the circle),
/// so it never runs off the right or bottom edge; a mark off screen is scrolled into view first (`offsetToReveal`).
struct MarksOverlay: View {
    let marks: [Mark]
    @ObservedObject var viewport: CanvasViewport
    /// Boxes of the tutor's own ink (page points) that a callout stays off: a correction's replacement may sit beside the circle, where the callout
    /// would otherwise cover it.
    var keepClear: [CGRect] = []
    /// The student tapped "Not a mistake" on this mark's callout.
    var onNotAMistake: (UUID) -> Void = { _ in }

    var body: some View {
        GeometryReader { proxy in
            let pageSize = CGSize(width: max(proxy.size.width, viewport.contentSize.width),
                                  height: max(proxy.size.height, viewport.contentSize.height))
            ZStack(alignment: .topLeading) {
                ForEach(marks) { mark in
                    MarkView(mark: mark, zoom: viewport.zoomScale, pageSize: pageSize, keepClear: keepClear,
                             visible: CGRect(origin: viewport.offset, size: proxy.size),
                             bottomKeepOut: max(proxy.safeAreaInsets.bottom, MarkView.homeIndicatorKeepOut),
                             onNotAMistake: onNotAMistake)
                }
            }
            .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
            .offset(x: -viewport.offset.x, y: -viewport.offset.y)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .clipped()
    }
}

private struct MarkView: View {
    let mark: Mark
    let zoom: CGFloat
    /// The whole page in screen points (zoomed).
    let pageSize: CGSize
    /// Tutor ink the callout stays off, in page points.
    let keepClear: [CGRect]
    /// The part of the (zoomed) page on screen, in the same points as `pageSize`.
    let visible: CGRect
    /// How far the callout stays above the bottom edge of the screen, so its button is not under the home-indicator swipe zone.
    let bottomKeepOut: CGFloat
    let onNotAMistake: (UUID) -> Void

    /// At least this far above the bottom edge even where the system reports no inset (a stage-managed window).
    static let homeIndicatorKeepOut: CGFloat = 24
    /// The button's height: Apple's minimum tap target.
    static let buttonHeight: CGFloat = 44

    private let calloutWidth: CGFloat = 260
    /// Until the callout has been measured: two lines of hint, the gap, the 44 pt button and the padding. The real height (a hint of
    /// one to four lines) replaces it as soon as the callout is laid out, so placement never trusts a fixed number for long.
    @State private var calloutHeight: CGFloat = 10 + 48 + 8 + MarkView.buttonHeight + 10

    /// The circle, in screen points of the zoomed page: the line's box with room round it, scaled with the page.
    private var ellipseRect: CGRect {
        let padded = mark.circle
        let scaled = CGRect(x: padded.minX * zoom, y: padded.minY * zoom, width: padded.width * zoom, height: padded.height * zoom)
        let clippedMinX = max(2, scaled.minX)
        let clippedMinY = max(2, scaled.minY)
        let clippedMaxX = min(pageSize.width - 2, scaled.maxX)
        let clippedMaxY = min(pageSize.height - 2, scaled.maxY)
        return CGRect(x: clippedMinX, y: clippedMinY,
                      width: max(20, clippedMaxX - clippedMinX), height: max(20, clippedMaxY - clippedMinY))
    }

    /// Beside the circle if it fits on screen, else under it, else above it; always kept inside the visible part of the page.
    private var calloutFrame: CGRect {
        var area = visible.intersection(CGRect(origin: .zero, size: pageSize))
        if !area.isNull { area.size.height = max(0, area.height - bottomKeepOut) }
        let clear = keepClear.map { CGRect(x: $0.minX * zoom, y: $0.minY * zoom, width: $0.width * zoom, height: $0.height * zoom) }
        return CalloutPlacement.frame(circle: ellipseRect, visible: area, height: calloutHeight, preferredWidth: calloutWidth, avoiding: clear)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Ellipse()
                .stroke(Color.red, lineWidth: 4)
                .frame(width: ellipseRect.width, height: ellipseRect.height)
                .offset(x: ellipseRect.minX, y: ellipseRect.minY)
                .accessibilityElement()
                .accessibilityLabel("Red circle around line \(mark.lineIndex)")
                .accessibilityIdentifier("interruptEllipse")
                .allowsHitTesting(false)

            let placed = calloutFrame
            callout(width: placed.width)
                .offset(x: placed.minX, y: placed.minY)
        }
    }

    /// The hint and, under it, the "Not a mistake" button. Only the button takes touches: the words, the card behind them and
    /// its outline do not, so a pen stroke that starts on them still draws.
    private func callout(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mark.hint)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.red)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("hintText")
                .allowsHitTesting(false)
            Button {
                onNotAMistake(mark.id)
            } label: {
                Text("Not a mistake")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                    .background(Capsule().fill(Color.red.opacity(0.10)))
                    .overlay(Capsule().stroke(Color.red.opacity(0.6), lineWidth: 1.5))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not a mistake on line \(mark.lineIndex)")
            .accessibilityIdentifier("notAMistakeButton")
        }
        .padding(10)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.95)).allowsHitTesting(false))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.red, lineWidth: 2).allowsHitTesting(false))
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: CalloutHeightKey.self, value: geometry.size.height)
            }
            .allowsHitTesting(false)
        }
        .onPreferenceChange(CalloutHeightKey.self) { measured in
            if measured > 0, abs(measured - calloutHeight) > 0.5 { calloutHeight = measured }
        }
    }
}

private struct CalloutHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Where a hint callout goes, as plain arithmetic (tested without UI). All rectangles are in zoomed page points.
enum CalloutPlacement {
    /// Where the callout goes and how wide it is. Beside the circle is best: it covers no other line. A narrower callout (down to
    /// `minWidth`) beside the circle beats a full-width one below it, because below it lands on the student's next line (seen on
    /// the iPad, 2026-11-28: the hint covered "L(x) = 4 + ..." under a wide circled line). Below or above, it hugs the right edge,
    /// where written lines usually end, instead of the left, where they all start.
    /// `avoiding` is ink of the tutor's (a correction's replacement, which may sit just outside the circle): beside the circle the callout starts to the
    /// right of whatever it would cover, so the card never hides the correction.
    static func frame(circle: CGRect, visible: CGRect, height: CGFloat, preferredWidth: CGFloat = 260, minWidth: CGFloat = 200,
                      margin: CGFloat = 8, inset: CGFloat = 2, avoiding: [CGRect] = []) -> CGRect {
        let area = visible.isNull || visible.isEmpty ? circle.insetBy(dx: -preferredWidth, dy: -height) : visible
        let minY = area.minY + inset, maxY = max(minY, area.maxY - height - inset)
        let top = min(max(circle.midY - height / 2, minY), maxY)
        var left = circle.maxX + margin
        for _ in 0...avoiding.count {
            let covered = CGRect(x: left, y: top, width: max(1, min(preferredWidth, area.maxX - inset - left)), height: height)
            guard let blocker = avoiding.filter({ $0.intersects(covered) }).max(by: { $0.maxX < $1.maxX }) else { break }
            left = blocker.maxX + margin
        }
        let roomRight = area.maxX - inset - left
        if roomRight >= minWidth {
            return CGRect(x: left, y: top, width: min(preferredWidth, roomRight), height: height)
        }
        let origin = origin(circle: circle, visible: area, size: CGSize(width: preferredWidth, height: height), margin: margin, inset: inset)
        return CGRect(origin: origin, size: CGSize(width: preferredWidth, height: height))
    }

    static func origin(circle: CGRect, visible: CGRect, size: CGSize, margin: CGFloat = 8, inset: CGFloat = 2) -> CGPoint {
        let area = visible.isNull || visible.isEmpty ? circle.insetBy(dx: -size.width, dy: -size.height) : visible
        let minX = area.minX + inset, maxX = max(minX, area.maxX - size.width - inset)
        let minY = area.minY + inset, maxY = max(minY, area.maxY - size.height - inset)
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, minY), maxY) }
        if circle.maxX + margin + size.width <= area.maxX - inset {
            return CGPoint(x: circle.maxX + margin, y: clampY(circle.midY - size.height / 2))
        }
        if circle.maxY + margin + size.height <= area.maxY - inset {
            return CGPoint(x: maxX, y: circle.maxY + margin)
        }
        return CGPoint(x: maxX, y: clampY(circle.minY - margin - size.height))
    }
}
