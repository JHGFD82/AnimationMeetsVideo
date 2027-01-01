import AppKit
import SwiftUI

/// Puts an `EventMonitorView` behind a SwiftUI view, for the events
/// SwiftUI has no modifier for, or none that hears them wherever the focus
/// and the pointer are. One is a struct of closures, a `MonitorView` that
/// says what it listens for and does with it, and `update`, which hands
/// the view the closures.
protocol EventMonitoring: NSViewRepresentable where NSViewType == MonitorView, Coordinator == Void {
    associatedtype MonitorView: EventMonitorView

    /// Gives the view what it needs, as it is made and at each change.
    @MainActor func update(_ view: MonitorView)
}

extension EventMonitoring {
    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.isInDraftCard = context.environment.isInDraftCard
        view.isInWindowPopover = context.environment.isInWindowPopover
        update(view)
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopListening()
    }
}

/// A view that hears its window's events before the window does, while it
/// is in one, and is otherwise not there: it draws nothing, and clicks go
/// to the views around it.
///
/// The rules for listening beside everything else in the window are here,
/// so that every monitor keeps the same ones:
///
/// - It hears only its own window's events.
/// - Behind a draft card or a sheet it leaves them alone
///   (`WindowInputBlock`), and in the card it doesn't (`isInDraftCard`).
///   The pointer's are for `hear` to check, since some only look around.
/// - Keys are left to text being typed, and to a view that has claimed
///   them (`mayTakeKey`).
class EventMonitorView: NSView {
    /// Whether it is in a draft card, whose input stays its own while the
    /// rest of the window has none.
    final var isInDraftCard = false
    /// Whether it is in a popover drawn in the window, whose pointer is its
    /// own (`WindowInputBlock.isCovered`).
    final var isInWindowPopover = false

    /// Whether it listens at all.
    final var isListening = true {
        didSet { if isListening != oldValue { listen() } }
    }

    private var monitors: [EventMonitor] = []
    private var observers: [NSObjectProtocol] = []

    // MARK: For a monitor to say

    /// The events it hears, also while the app is inactive: keys, and what
    /// ends a press.
    var events: NSEvent.EventTypeMask { [] }

    /// What it hears of the pointer, but for what is kept from the windows
    /// while the app is inactive.
    var pointerEvents: NSEvent.EventTypeMask { [] }

    /// An event of `window`, the view's own. True takes it: it goes no
    /// further.
    func hear(_ event: NSEvent, in window: NSWindow) -> Bool { false }

    /// It began listening in `window`.
    func startedListening(in window: NSWindow) {}

    /// It no longer listens. Called again when it already didn't.
    func stoppedListening() {}

    // MARK: Rules

    /// Whether a key press is this view's to take: no text is being typed,
    /// no card or sheet is over it, and no view with the keyboard has
    /// claimed the key, unless it `takesClaimed` ones too.
    final func mayTakeKey(_ event: NSEvent, takesClaimed: Bool = false) -> Bool {
        guard let window, !(window.firstResponder is NSText), !WindowInputBlock.isBlocked(self) else { return false }
        return takesClaimed || !KeyClaim.isClaimed(event, in: window)
    }

    /// Where a pointer event is in this view, from its top left, as in the
    /// SwiftUI view it backs.
    final func location(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Whether a pointer event is over this view, and the view is shown.
    final func isUnder(_ event: NSEvent) -> Bool {
        !isHiddenOrHasHiddenAncestor && bounds.contains(location(of: event))
    }

    // MARK: Listening

    required override init(frame frameRect: NSRect) { super.init(frame: frameRect) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    final override var isFlipped: Bool { true }

    final override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        listen()
    }

    /// Listens from now on for what it now says it does, if it is to and
    /// is in a window.
    final func listen() {
        stopListening()
        guard isListening, let window else { return }
        let hears: @MainActor (NSEvent) -> Bool = { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return false }
            return hear(event, in: window)
        }
        if !events.isEmpty { monitors.append(EventMonitor(events, handler: hears)) }
        if !pointerEvents.isEmpty { monitors.append(.pointer(pointerEvents, handler: hears)) }
        startedListening(in: window)
    }

    final func stopListening() {
        monitors = []
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        stoppedListening()
    }

    /// Calls `action` at each notification for as long as it listens: for
    /// `startedListening`.
    final func observe(_ name: Notification.Name, of object: AnyObject? = nil, _ action: @escaping @MainActor () -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        })
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
