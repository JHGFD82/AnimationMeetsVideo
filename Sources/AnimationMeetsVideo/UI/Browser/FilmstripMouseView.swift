import AppKit
import SwiftUI

/// What a press on a filmstrip turned out to be.
enum FilmstripPress {
    /// Released without moving: a click, with the keys held at the press
    /// and its click count (2 for a double-click's second), whether or not
    /// the press would have tracked a range.
    case click(CGPoint, NSEvent.ModifierFlags, clickCount: Int = 1)
    /// Moved while tracking a range (a drag across the clip, or a range's
    /// handle).
    case track(CGPoint)
    /// The tracked range was let go.
    case endTrack(CGPoint)
}

/// Catches the mouse over one row of a filmstrip. A press released in
/// place is a click. Once it moves it either tracks a range (when
/// `onDown` says so: it landed off the selection, or on a handle) or drags
/// media: the drag carries the text `dragText` gives for the point
/// pressed, as `MediaDragPayload` reads it. AppKit rather than SwiftUI
/// gestures, so what is pressed decides between a range and a drag before
/// any drag begins. Points are in the filmstrip's layout, `rowOffset`
/// below the row's own top.
struct FilmstripMouseView: NSViewRepresentable {
    /// What the strip is of, where that can be asked for
    /// (`StripPointer.frame(of:on:)`).
    var item: AnyHashable?
    var rowOffset: CGFloat
    /// The press at a point, with the keys held: true to track a range.
    var onDown: (CGPoint, NSEvent.ModifierFlags) -> Bool
    var onPress: (FilmstripPress) -> Void
    /// The payload for a drag starting at a point, pressed with the keys
    /// given, with the picture that follows the pointer; nil not to drag.
    var dragText: (CGPoint, NSEvent.ModifierFlags) -> (text: String, image: NSImage)?
    /// Whether a point is on a range's handle, which shows the resize
    /// cursor.
    var isOnHandle: (CGPoint) -> Bool = { _ in false }
    /// The pointer over the strip, nil once it leaves.
    var onHover: (CGPoint?) -> Void = { _ in }
    /// A keyword dragged over the strip and dropped on it; nil where
    /// strips take no keywords.
    var onKeyword: ((KeywordDropEvent) -> Void)?

    func makeNSView(context: Context) -> MouseView {
        let view = MouseView()
        view.configuration = self
        // Only the keyword type: files from the Finder go on to the
        // browser under it, which imports them.
        if onKeyword != nil { view.registerForDraggedTypes([KeywordDrag.type]) }
        return view
    }

    func updateNSView(_ view: MouseView, context: Context) {
        view.configuration = self
    }

    final class MouseView: NSView, NSDraggingSource, StripPointer.Hearing {
        var configuration: FilmstripMouseView?
        private var downPoint: CGPoint?
        private var downFlags: NSEvent.ModifierFlags = []
        private var downClickCount = 1
        private var tracking = false
        /// Whether a tracked press has moved far enough to be a drag.
        private var tracked = false
        private var dragging = false
        /// How far the pointer moves before a press becomes a drag.
        private let dragThreshold: CGFloat = 3
        /// The picture following the pointer, and whether it is hidden
        /// because a layer under the pointer draws the media instead.
        private var dragImage: NSImage?
        private var dragImageHidden = false
        /// Leans it, and what a layer draws instead, the way the drag goes.
        private var dragLean: DragLean?
        /// Whether the cursor is the resize arrows this strip set.
        private var showsHandleCursor = false

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func layoutPoint(_ event: NSEvent) -> CGPoint {
            let local = convert(event.locationInWindow, from: nil)
            return CGPoint(x: local.x, y: local.y + (configuration?.rowOffset ?? 0))
        }

        /// Added once, as the view is made: `.inVisibleRect` keeps it to
        /// what is shown however the view moves or resizes. Added only in
        /// `updateTrackingAreas`, it waited for AppKit to ask, which it
        /// doesn't for a view that appears already laid out, as each strip
        /// does once its thumbnails are kept: the pointer skimmed nothing
        /// until a drag made AppKit go over the window's areas again.
        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func viewWillMove(toWindow new: NSWindow?) {
            super.viewWillMove(toWindow: new)
            if new == nil {
                StripPointer.shared.remove(self)
                // It went from under the pointer, which now never leaves it.
                endHandleCursor()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { StripPointer.shared.add(self) }
        }

        override func mouseMoved(with event: NSEvent) { StripPointer.shared.moved(event) }

        override func mouseExited(with event: NSEvent) { StripPointer.shared.left(self) }

        func isHit(by hit: NSView) -> Bool { hit === self }

        /// The pointer moved over the strip, with nothing over it.
        func pointerMoved(_ event: NSEvent) {
            let point = layoutPoint(event)
            showCursor(over: point)
            configuration?.onHover(point)
        }

        func pointerLeft() {
            if !tracking { endHandleCursor() }
            configuration?.onHover(nil)
        }

        /// The resize cursor over a handle. Elsewhere the cursor is left to
        /// the window: set to the arrow at each move, it also took away the
        /// cursor of whatever was drawn over a strip.
        private func showCursor(over point: CGPoint) {
            if configuration?.isOnHandle(point) == true {
                showsHandleCursor = true
                NSCursor.resizeLeftRight.set()
            } else {
                endHandleCursor()
            }
        }

        private func endHandleCursor() {
            guard showsHandleCursor else { return }
            showsHandleCursor = false
            NSCursor.arrow.set()
        }

        override func mouseDown(with event: NSEvent) {
            let point = layoutPoint(event)
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            downPoint = point
            downFlags = flags
            downClickCount = event.clickCount
            dragging = false
            tracked = false
            tracking = configuration?.onDown(point, flags) ?? false
        }

        override func mouseDragged(with event: NSEvent) {
            let point = layoutPoint(event)
            guard let downPoint else { return }
            let moved = hypot(point.x - downPoint.x, point.y - downPoint.y) >= dragThreshold
            if tracking {
                guard tracked || moved else { return }
                tracked = true
                showsHandleCursor = true
                NSCursor.resizeLeftRight.set()
                configuration?.onPress(.track(point))
                return
            }
            guard !dragging, moved, let drag = configuration?.dragText(downPoint, downFlags) else { return }
            dragging = true
            let item = NSPasteboardItem()
            item.setString(drag.text, forType: .string)
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            let image = drag.image
            dragImage = image
            dragImageHidden = false
            let local = convert(event.locationInWindow, from: nil)
            // With the room it leans into from the start, so that its place
            // under the pointer never changes.
            let shown = ClipLean.picture(image, degrees: 0)
            draggingItem.setDraggingFrame(
                CGRect(x: local.x - shown.size.width / 2, y: local.y - shown.size.height / 2, width: shown.size.width, height: shown.size.height),
                contents: shown
            )
            let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
            dragLean = DragLean { [weak self, weak session] degrees in
                MediaDragSession.shared.lean(degrees)
                if let self, let session, !self.dragImageHidden { self.showDragImage(in: session) }
            }
        }

        override func mouseUp(with event: NSEvent) {
            let point = layoutPoint(event)
            if tracking, tracked {
                configuration?.onPress(.endTrack(point))
                showCursor(over: point)
            } else if !dragging, let downPoint {
                configuration?.onPress(.click(downPoint, downFlags, clickCount: downClickCount))
            }
            downPoint = nil
            tracking = false
            tracked = false
            dragging = false
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        // MARK: Keywords dropped

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let onKeyword = configuration?.onKeyword, KeywordDrag.name(in: sender.draggingPasteboard) != nil else { return [] }
            onKeyword(.entered)
            return .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            configuration?.onKeyword != nil && KeywordDrag.name(in: sender.draggingPasteboard) != nil ? .copy : []
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            configuration?.onKeyword?(.exited)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard let onKeyword = configuration?.onKeyword, let name = KeywordDrag.name(in: sender.draggingPasteboard) else { return false }
            onKeyword(.dropped(name))
            return true
        }

        /// Over a layer the media would fit on, the layer draws it where it
        /// would land, so the thumbnail under the pointer is hidden; it
        /// comes back anywhere else.
        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            dragLean?.moved(toX: screenPoint.x, at: ProcessInfo.processInfo.systemUptime)
            let hide = MediaDragSession.shared.targetLayerID != nil
            guard hide != dragImageHidden else { return }
            dragImageHidden = hide
            showDragImage(in: session)
        }

        private func showDragImage(in session: NSDraggingSession) {
            guard let dragImage else { return }
            let leaning = ClipLean.picture(dragImage, degrees: dragLean?.degrees ?? 0)
            let shown = dragImageHidden ? NSImage(size: leaning.size) : leaning
            session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
                item.setDraggingFrame(item.draggingFrame, contents: shown)
            }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragLean?.end()
            dragLean = nil
            dragImage = nil
            MediaDragSession.shared.end()
        }
    }
}
