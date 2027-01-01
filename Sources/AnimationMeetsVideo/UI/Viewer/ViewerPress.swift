import AppKit
import SwiftUI

/// A press of one of the viewer's tools, from the button going down.
///
/// The system may cancel a drag instead of ending it, and SwiftUI then
/// calls no `onEnded`: a tool that waited for it was left pressed, took the
/// next click for more of the same press, and kept scrolling and pinching
/// off on both displays. The gesture's own state is put back either way,
/// so `onCancelled` is called when a press has gone without ending.
private struct ViewerPress: ViewModifier {
    let space: CoordinateSpace
    let onChanged: (DragGesture.Value) -> Void
    let onEnded: (DragGesture.Value) -> Void
    let onCancelled: () -> Void

    @GestureState private var isDown = false
    @State private var book = Book()

    /// Not watched: only the handlers read it.
    private final class Book {
        var isUnderWay = false
    }

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: space)
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged { value in
                        book.isUnderWay = true
                        onChanged(value)
                    }
                    .onEnded { value in
                        book.isUnderWay = false
                        onEnded(value)
                    }
            )
            .onChange(of: isDown) { _, isDown in
                guard !isDown, book.isUnderWay else { return }
                book.isUnderWay = false
                onCancelled()
            }
    }
}

extension View {
    /// Hears a tool's presses: each step from the button going down, and
    /// then `onEnded` as it comes up, or `onCancelled` when it never will.
    func viewerPress(
        in space: CoordinateSpace = .local, onChanged: @escaping (DragGesture.Value) -> Void,
        onEnded: @escaping (DragGesture.Value) -> Void, onCancelled: @escaping () -> Void
    ) -> some View {
        modifier(ViewerPress(space: space, onChanged: onChanged, onEnded: onEnded, onCancelled: onCancelled))
    }
}

/// Pinches over the view it backs, with where each began in that view
/// (top-left origin). Taken from the window's events, as the timeline's
/// are, so they are heard the same in every window with a viewer.
struct PinchMonitor: EventMonitoring {
    /// Called with how much larger each step makes it, and where the pinch
    /// began.
    let onPinch: (_ factor: Double, _ start: CGPoint) -> Void

    func update(_ view: MonitorView) { view.onPinch = onPinch }

    final class MonitorView: EventMonitorView {
        var onPinch: ((Double, CGPoint) -> Void)?
        /// Where the pinch under way began, if that was over the view.
        private var start: CGPoint?

        override var pointerEvents: NSEvent.EventTypeMask { .magnify }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                defer { start = nil }
                return start != nil
            }
            if event.phase.contains(.began) { start = nil }
            if start == nil {
                guard isUnder(event), !WindowInputBlock.blocks(event, for: self) else { return false }
                start = location(of: event)
            }
            let factor = 1 + Double(event.magnification)
            if let start, factor > 0, factor != 1 { onPinch?(factor, start) }
            return true
        }
    }
}
