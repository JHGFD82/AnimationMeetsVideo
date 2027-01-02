import AppKit

/// Keeps the pointer out of a window, all but a card of it, while a
/// draft card works there, as Beat Match and the motion designer do: the
/// rest of the window is dimmed and takes no clicks, drags or hovering
/// until the card closes. SwiftUI's `disabled` stops clicks on controls
/// but not hovering, so skimming and hover highlights went on under the
/// dim; this takes those pointer events before the window sees them. A
/// click outside the card calls `onClick` instead, to give the card the
/// keyboard back.
///
/// The card is drawn in the window's own views, so it is known by where
/// it is (`exempt`, in the window's coordinates): it gets every event
/// there, and the rest of a press that began on it wherever the pointer
/// goes, so a drag in the card can run past its edge. The pointer leaving
/// it is heard once, so hovering in the card ends. A monitor's view in
/// the card (`EventMonitorView`) keeps its input; views behind it never
/// see its events, though they lie under them (`blocks(_:for:)`).
///
/// Scrolling and pinching outside the card still reach the window
/// (`lookingEvents`), so the person can look along the timeline while the
/// card is open: they move and zoom views and change nothing. Views that
/// turn a scroll into a change of value (`ScrollWheelMonitor`) still ask
/// `isBlocked` and take none.
///
/// A window with a sheet attached (a dialog such as New Timeline, or an
/// alert, which darken it) is kept from the pointer the same way, card
/// and all, by one monitor installed at launch (`blockUnderSheets`):
/// AppKit stops clicks on its controls, but not hovering, so skimming
/// went on under the dialog, and the local monitors still saw its clicks.
///
/// Other local monitors may run before this one, so those that act on the
/// pointer or keys (`EventMonitorView`) also ask `isBlocked` or
/// `blocks(_:for:)`.
@MainActor
final class WindowInputBlock {
    private static var active: [ObjectIdentifier: WindowInputBlock] = [:]
    private static var sheetMonitor: EventMonitor?

    /// Whether `view` is kept from the pointer and the keys: its window
    /// has a sheet, or a block on it, and the view isn't in the card.
    /// Scrolling and pinching may still reach it (see `blocks`).
    static func isBlocked(_ view: NSView) -> Bool {
        guard let window = view.window else { return false }
        if window.attachedSheet != nil { return true }
        guard let block = active[ObjectIdentifier(window)] else { return false }
        return !Self.isInCard(view) && !block.isLive(view)
    }

    /// Whether `view` is in the part of the window the card leaves working
    /// (`live`): all of it there, as the viewer's own views are. A monitor
    /// that spans the editor isn't, though the viewer is in its middle.
    private func isLive(_ view: NSView) -> Bool {
        let frame = view.convert(view.bounds, to: nil)
        return live().contains { $0.insetBy(dx: -2, dy: -2).contains(frame) }
    }

    /// Whether `view` is a monitor's in a draft card.
    private static func isInCard(_ view: NSView) -> Bool {
        (view as? EventMonitorView)?.isInDraftCard == true
    }

    /// Pointer events that only look around: scrolling and pinching,
    /// which move and zoom views without changing anything. A draft card
    /// lets them through to the window it works over; a sheet doesn't.
    static let lookingEvents: NSEvent.EventTypeMask = [.scrollWheel, .magnify, .smartMagnify]

    /// Whether an event at `location`, in the window's coordinates, is over
    /// a popover drawn in the window (`WindowPopover`) that covers `view`, a
    /// monitor of what is under it. Scrolling and pinching there are the
    /// popover's too.
    static func isCovered(_ view: EventMonitorView, at location: NSPoint) -> Bool {
        guard let window = view.window, !view.isInWindowPopover else { return false }
        return WindowPopoverGroundView.covers(location, in: window)
    }

    /// Whether `event` is kept from `view`, a view of the event's window:
    /// every pointer event under a sheet or over a popover; under a card,
    /// the card's own events, and all but `lookingEvents` elsewhere. For
    /// monitors that only move or zoom a view.
    static func blocks(_ event: NSEvent, for view: NSView) -> Bool {
        blocks(event.type, at: event.locationInWindow, for: view)
    }

    /// `blocks(_:for:)` for an event of `type` at `location`, in the
    /// window's coordinates.
    static func blocks(_ type: NSEvent.EventType, at location: NSPoint, for view: NSView) -> Bool {
        guard let window = view.window else { return false }
        if window.attachedSheet != nil { return true }
        if let monitor = view as? EventMonitorView, isCovered(monitor, at: location) { return true }
        guard let block = active[ObjectIdentifier(window)], !isInCard(view) else { return false }
        // The card's events are its own, though the view lies under it.
        if block.isOnCard(location) { return true }
        if block.isLive(view) { return false }
        return !lookingEvents.contains(NSEvent.EventTypeMask(type: type))
    }

    /// Whether a press is kept from the window it is aimed at: under a
    /// sheet, or under a card and outside it. For monitors that act on
    /// any press in a window, such as ending a text edit.
    static func keeps(press event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        if window.attachedSheet != nil { return true }
        guard let block = active[ObjectIdentifier(window)] else { return false }
        return !block.contains(event.locationInWindow)
    }

    /// Keeps the pointer out of any window while a sheet is attached to
    /// it. The sheet's own events are aimed at the sheet, so they go on.
    static func blockUnderSheets() {
        guard sheetMonitor == nil else { return }
        sheetMonitor = .pointer(pointerEvents) { $0.window?.attachedSheet != nil }
    }

    private weak var window: NSWindow?
    /// Where the card is, which keeps its input.
    private var exempt: () -> CGRect? = { nil }
    /// The parts of the window the card works with and leaves their input:
    /// the viewer, for the Mask Designer, and the browser too for the Shape
    /// Designer.
    private var live: () -> [CGRect] = { [] }
    private var monitor: EventMonitor?
    /// Whether the button held now went down on the card, whose drag
    /// goes on wherever the pointer goes.
    private var isPressInCard = false
    /// Whether the pointer was last on the card, so its leaving is heard.
    private var wasOnCard = false

    private static let pointerEvents: NSEvent.EventTypeMask = [
        .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate,
        .leftMouseDown, .leftMouseDragged, .leftMouseUp,
        .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        .scrollWheel, .magnify, .smartMagnify, .rotate, .swipe, .pressure,
    ]

    private static let presses: Set<NSEvent.EventType> = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    private static let drags: Set<NSEvent.EventType> = [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    private static let releases: Set<NSEvent.EventType> = [.leftMouseUp, .rightMouseUp, .otherMouseUp]

    /// Blocks `window` but where `exempt` says the card is, in the
    /// window's coordinates, until `end`.
    init(window: NSWindow?, except exempt: @escaping () -> CGRect?, live: @escaping () -> [CGRect] = { [] }, onClick: @escaping () -> Void) {
        guard let window else { return }
        self.window = window
        self.exempt = exempt
        self.live = live
        Self.active[ObjectIdentifier(window)] = self
        self.onClick = onClick
        monitor = .pointer(Self.pointerEvents) { [weak self] event in self?.handle(event) ?? false }
        // Whatever the pointer was doing over the window stops with it.
        NSCursor.arrow.set()
    }

    private var onClick: () -> Void = {}

    /// What the monitor does with `event`, a pointer event: true when the
    /// block takes it, which a press outside the card calls `onClick` for.
    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, takes(event) else { return false }
        if Self.presses.contains(event.type) { onClick() }
        // What is under the pointer isn't asked for its cursor either, so
        // one of the card's, such as a field's, would go on with it.
        if [.mouseMoved, .cursorUpdate].contains(event.type), NSCursor.current != .arrow { NSCursor.arrow.set() }
        return true
    }

    /// Whether the block takes `event`, aimed at its window, before the
    /// window sees it.
    func takes(_ event: NSEvent) -> Bool {
        let type = event.type
        // Leaving only ends things: taken as the pointer went from the card
        // straight to another display, it left a graph's skim on, and with
        // it the picture took no drawing on either.
        if type == .mouseExited { return false }
        if Self.presses.contains(type) {
            isPressInCard = contains(event.locationInWindow)
            return !isPressInCard
        }
        if Self.drags.contains(type) { return !isPressInCard }
        if Self.releases.contains(type) {
            defer { isPressInCard = false }
            return !isPressInCard
        }
        if Self.lookingEvents.contains(NSEvent.EventTypeMask(type: type)) { return false }
        if isPressInCard { return false }
        let onCard = contains(event.locationInWindow)
        defer { if [.mouseMoved, .mouseEntered].contains(type) { wasOnCard = onCard } }
        // The first move off the card is heard, so its hovering ends.
        if type == .mouseMoved, wasOnCard { return false }
        return !onCard
    }

    /// Whether `location`, in the window's coordinates, is on the card.
    private func isOnCard(_ location: NSPoint) -> Bool {
        exempt()?.contains(location) ?? false
    }

    /// Whether what is at `location` keeps its input: the card, and what
    /// it leaves working.
    func contains(_ location: NSPoint) -> Bool {
        isOnCard(location) || live().contains { $0.contains(location) }
    }

    /// Gives the window its pointer back.
    func end() {
        monitor?.stop()
        monitor = nil
        if let window, Self.active[ObjectIdentifier(window)] === self {
            Self.active.removeValue(forKey: ObjectIdentifier(window))
        }
        window = nil
    }
}
