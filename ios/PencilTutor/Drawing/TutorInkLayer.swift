import PencilKit
import SwiftUI
import UIKit

/// The tutor's ink on the page: a second PencilKit canvas above the student's, holding only the tutor's strokes, in teal. It takes no
/// touches (every pen stroke and finger gesture goes through to the student's canvas below), has no background, and follows the
/// student's canvas exactly: the same content size, zoom and scroll position, so a stroke of the tutor's sits on the same spot of the
/// page whatever the student does to the view. It is created with the screen and costs nothing while the tutor has written nothing.
struct TutorInkLayer: UIViewRepresentable {
    @ObservedObject var ink: TutorInkPage
    @ObservedObject var viewport: CanvasViewport

    func makeUIView(context: Context) -> TutorInkCanvasView {
        let canvas = TutorInkCanvasView()
        canvas.isUserInteractionEnabled = false
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.minimumZoomScale = PageGeometry.minZoom
        canvas.maximumZoomScale = PageGeometry.maxZoom
        canvas.drawingPolicy = .anyInput
        canvas.accessibilityIdentifier = "tutorInkCanvas"
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = "The tutor's writing"
        return canvas
    }

    func updateUIView(_ canvas: TutorInkCanvasView, context: Context) {
        if canvas.shownVersion != ink.drawingVersion {
            canvas.drawing = ink.drawing
            canvas.shownVersion = ink.drawingVersion
        }
        // The accessibility value is how a UI test, and a person with VoiceOver, can tell the tutor has written: counts only.
        canvas.accessibilityValue = "strokes=\(ink.drawing.strokes.count) lines=\(ink.lines.count)"
        canvas.follow(offset: viewport.offset, contentSize: viewport.contentSize, zoom: viewport.zoomScale)
    }
}

/// The mirror canvas. `follow` is the whole trick: it is given where the student's canvas is and puts itself there, and does it again
/// whenever it is laid out (a rotation or a split view gives it a new size).
final class TutorInkCanvasView: PKCanvasView {
    /// The `TutorInkPage.drawingVersion` this canvas shows; -1 before the first.
    var shownVersion = -1
    private var followedOffset = CGPoint.zero
    private var followedSize = CGSize.zero
    private var followedZoom: CGFloat = 1

    func follow(offset: CGPoint, contentSize: CGSize, zoom: CGFloat) {
        followedOffset = offset
        followedSize = contentSize
        followedZoom = zoom
        apply()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply()
    }

    private func apply() {
        guard followedSize.width > 1, followedSize.height > 1 else { return }
        if abs(zoomScale - followedZoom) > 0.0001 { setZoomScale(followedZoom, animated: false) }
        if contentSize != followedSize { contentSize = followedSize }
        if contentOffset != followedOffset { setContentOffset(followedOffset, animated: false) }
    }
}
