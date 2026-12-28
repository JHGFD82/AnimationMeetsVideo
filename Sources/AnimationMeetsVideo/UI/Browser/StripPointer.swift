import AppKit

/// Tells each filmstrip (`FilmstripMouseView`) where the pointer is over it.
///
/// AppKit's tracking areas alone weren't enough: they go quiet when the
/// window loses the keys, and after a drag over something drawn on top of
/// the browser, such as the scene splitter, they could stay so, and moving
/// over a clip skimmed nothing until AppKit happened to go over the window's
/// areas again. They also know nothing of what lies over a strip, so one
/// behind a designer or a popover heard the pointer too and played its clip.
/// So the moves are read as the app gets them, and given to the strip a
/// click there would go to. The strips' own areas stay, since they are what
/// has a window that isn't the key one send moves at all.
@MainActor
final class StripPointer {
    static let shared = StripPointer()

    private let strips = NSHashTable<FilmstripMouseView.MouseView>.weakObjects()
    /// The strip the pointer was last over.
    private weak var hovered: FilmstripMouseView.MouseView?
    private var monitor: Any?
    /// The move last heard: it comes from the monitor and again from the
    /// strip's tracking area.
    private var last: NSEvent?

    func add(_ strip: FilmstripMouseView.MouseView) {
        strips.add(strip)
        strip.window?.acceptsMouseMovedEvents = true
        guard monitor == nil else { return }
        monitor = NSEvent.addPointerMonitor(matching: .mouseMoved) { [weak self] event in
            // Seen, never taken.
            self?.moved(event)
            return event
        }
    }

    func remove(_ strip: FilmstripMouseView.MouseView) {
        strips.remove(strip)
        if hovered === strip { hovered = nil }
        guard strips.allObjects.isEmpty else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        last = nil
    }

    func moved(_ event: NSEvent) {
        guard event !== last else { return }
        last = event
        let strip = strip(under: event)
        if let hovered, hovered !== strip { hovered.pointerLeft() }
        hovered = strip
        strip?.pointerMoved(event)
    }

    /// The pointer left `strip`, said by its tracking area.
    func left(_ strip: FilmstripMouseView.MouseView) {
        if hovered === strip { hovered = nil }
        strip.pointerLeft()
    }

    /// The strip a click at `event` would go to; none where something else
    /// is drawn over it, or while the window is kept from the pointer.
    private func strip(under event: NSEvent) -> FilmstripMouseView.MouseView? {
        guard let window = event.window, let content = window.contentView else { return nil }
        let location = event.locationInWindow
        // Only over a strip is the whole window asked.
        guard let candidate = strips.allObjects.first(where: {
            $0.window === window && $0.visibleRect.contains($0.convert(location, from: nil))
        }), !WindowInputBlock.blocks(event, for: candidate) else { return nil }
        let hit = content.hitTest(content.superview?.convert(location, from: nil) ?? location)
        return hit as? FilmstripMouseView.MouseView
    }
}
