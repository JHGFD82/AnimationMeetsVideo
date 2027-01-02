import AppKit

/// Tells each filmstrip (`FilmstripMouseView`), and each tile after them
/// (`TilePointer`), where the pointer is over it.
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

    /// A view told of the pointer over it.
    @MainActor
    protocol Hearing: NSView {
        /// Whether the pointer is over it with `hit` what takes a click
        /// there.
        func isHit(by hit: NSView) -> Bool
        func pointerMoved(_ event: NSEvent)
        func pointerLeft()
    }

    private let strips = NSHashTable<NSView>.weakObjects()
    /// The strip the pointer was last over.
    private weak var hovered: (any Hearing)?
    private var monitor: EventMonitor?
    /// The move last heard: it comes from the monitor and again from the
    /// strip's tracking area.
    private var last: NSEvent?

    func add(_ strip: any Hearing) {
        strips.add(strip)
        strip.window?.acceptsMouseMovedEvents = true
        guard monitor == nil else { return }
        monitor = .pointer(.mouseMoved) { [weak self] event in
            // Seen, never taken.
            self?.moved(event)
            return false
        }
    }

    func remove(_ strip: any Hearing) {
        strips.remove(strip)
        if hovered === strip { hovered = nil }
        guard strips.allObjects.isEmpty else { return }
        monitor?.stop()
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
    func left(_ strip: any Hearing) {
        if hovered === strip { hovered = nil }
        strip.pointerLeft()
    }

    /// Where `item`'s strip shows in `stage`'s window, its first row in view
    /// when it has several; nil with none in view.
    func frame(of item: AnyHashable, on stage: MotionStage) -> CGRect? {
        strips.allObjects
            .filter { ($0 as? FilmstripMouseView.MouseView)?.configuration?.item == item }
            .compactMap { stage.shownFrame(of: $0) }
            .min { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    /// The strip a click at `event` would go to; none where something else
    /// is drawn over it, or while the window is kept from the pointer.
    private func strip(under event: NSEvent) -> (any Hearing)? {
        guard let window = event.window, let content = window.contentView else { return nil }
        let location = event.locationInWindow
        // Only over a strip is the whole window asked.
        let under = strips.allObjects.filter {
            // `visibleRect` alone goes past a view that doesn't clip.
            $0.window === window && $0.visibleRect.intersection($0.bounds).contains($0.convert(location, from: nil))
        }.compactMap { $0 as? any Hearing }
        guard let candidate = under.first, !WindowInputBlock.blocks(event, for: candidate),
              let hit = content.hitTest(content.superview?.convert(location, from: nil) ?? location)
        else { return nil }
        return under.first { $0.isHit(by: hit) }
    }
}
