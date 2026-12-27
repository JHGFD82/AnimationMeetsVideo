import AppKit
import SwiftUI

/// A keyword dragged from the Assets tab's keyword list onto a clip's
/// filmstrip. It travels as a pasteboard type of the app's own, which only
/// the strips take: as a URL or text it would be offered to the browser's
/// file drop, which imports, and to text fields. See docs/keywords.md.
enum KeywordDrag {
    static let type = NSPasteboard.PasteboardType("com.animationmeetsvideo.keyword")

    /// The keyword a drag carries, if it carries one.
    static func name(in pasteboard: NSPasteboard) -> String? {
        pasteboard.string(forType: type).flatMap(Keywords.tidy)
    }
}

/// What happens over a strip while a keyword is dragged.
enum KeywordDropEvent: Equatable {
    case entered
    case exited
    case dropped(String)
}

/// Takes the mouse over a row of the keyword list: a click, or a press
/// that moves, which drags the keyword with its tag as the picture. AppKit,
/// to put the keyword on the pasteboard under `KeywordDrag.type`.
struct KeywordDragSource: NSViewRepresentable {
    let name: String
    let onClick: () -> Void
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
        var configuration: KeywordDragSource?
        private var downPoint: CGPoint?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            downPoint = convert(event.locationInWindow, from: nil)
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard !dragging, let downPoint, let configuration,
                  hypot(point.x - downPoint.x, point.y - downPoint.y) >= 3
            else { return }
            dragging = true
            let item = NSPasteboardItem()
            item.setString(configuration.name, forType: KeywordDrag.type)
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            let image = configuration.image() ?? NSImage(size: CGSize(width: 1, height: 1))
            draggingItem.setDraggingFrame(
                CGRect(x: point.x - 8, y: point.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                contents: image
            )
            beginDraggingSession(with: [draggingItem], event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            if !dragging, downPoint != nil { configuration?.onClick() }
            downPoint = nil
            dragging = false
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }
    }
}
