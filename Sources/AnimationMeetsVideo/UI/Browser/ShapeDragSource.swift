import AppKit
import SwiftUI

/// Takes the mouse over a shape's tile in the Assets tab: a click, a
/// double-click, or a press that moves, which drags the shape. AppKit, as
/// for the filmstrips and the keywords beside it: the list these are in
/// hears clicks on itself, and with a tap gesture around it a SwiftUI
/// `draggable` never starts.
struct ShapeDragSource: NSViewRepresentable {
    /// What the drag carries.
    let url: URL
    /// The button went down.
    var onPress: () -> Void = {}
    let onClick: (_ clickCount: Int) -> Void
    /// The press became a drag.
    var onDrag: () -> Void = {}
    /// The picture that follows the pointer.
    let image: () -> NSImage?

    func makeNSView(context: Context) -> SourceView {
        let view = SourceView()
        view.configuration = self
        return view
    }

    func updateNSView(_ view: SourceView, context: Context) {
        view.configuration = self
    }

    final class SourceView: NSView, NSDraggingSource {
        var configuration: ShapeDragSource?
        /// Starts the drag. Replaced in tests, which have no mouse to drag with.
        lazy var begin: ([NSDraggingItem], NSEvent) -> Void = { [weak self] items, event in
            guard let self else { return }
            beginDraggingSession(with: items, event: event, source: self)
        }
        private var downPoint: CGPoint?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            downPoint = convert(event.locationInWindow, from: nil)
            dragging = false
            configuration?.onPress()
        }

        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard !dragging, let downPoint, let configuration, hypot(point.x - downPoint.x, point.y - downPoint.y) >= 3 else { return }
            dragging = true
            configuration.onDrag()
            let item = NSDraggingItem(pasteboardWriter: configuration.url as NSURL)
            let image = configuration.image() ?? NSImage(size: CGSize(width: 1, height: 1))
            item.setDraggingFrame(
                CGRect(x: point.x - image.size.width / 2, y: point.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                contents: image
            )
            begin([item], event)
        }

        override func mouseUp(with event: NSEvent) {
            if !dragging, downPoint != nil { configuration?.onClick(event.clickCount) }
            downPoint = nil
            dragging = false
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }
    }
}
