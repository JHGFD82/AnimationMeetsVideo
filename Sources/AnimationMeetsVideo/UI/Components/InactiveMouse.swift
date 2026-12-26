import AppKit

/// Keeps the pointer from doing anything to the app's windows while another
/// app is the active one. The system sends a window what the pointer does
/// over it all the same: moving over it skims, lights buttons up and shows
/// handles, scrolling scrolls it, and the click that brings the app back
/// also lands on whatever is under it.
///
/// While the app is inactive nothing under the pointer hovers or scrolls,
/// and a click on a window only brings the app forward, as a click in a
/// document does. Title bars are left to the system, so a window can still
/// be moved, resized and closed from behind; so are drags of files onto the
/// windows, which aren't mouse events.
///
/// The system says nothing of the order it calls an app's monitors in, and
/// calls some before the one that takes an event here. The app's monitors of
/// the pointer are added with `NSEvent.addPointerMonitor`, which leaves out
/// what is taken whichever comes first.
struct InactiveMouse {
    /// What becomes of an event.
    enum Answer: Equatable {
        /// It goes on to its window.
        case passes
        /// Nothing hears it.
        case taken
        /// Nothing hears it, and the app comes forward with its window.
        case activates
    }

    var isActive: Bool
    /// When the app last became active, by the clock events are stamped by.
    var activatedAt: TimeInterval
    /// The buttons whose press was taken: their drag and release are too.
    private var held: Set<Int> = []

    init(isActive: Bool = true, activatedAt: TimeInterval = 0) {
        self.isActive = isActive
        self.activatedAt = activatedAt
    }

    /// Every event it judges.
    static let events: NSEvent.EventTypeMask = [
        .mouseMoved, .mouseEntered, .cursorUpdate, .scrollWheel, .magnify, .rotate, .swipe, .smartMagnify, .pressure,
        .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp,
    ]

    /// What becomes of an event of `type`, made at `timestamp`; `button` and
    /// `isInContent` (inside its window, clear of the title bar and the
    /// edges it is resized by) are a press's.
    mutating func answer(to type: NSEvent.EventType, at timestamp: TimeInterval, button: Int = 0, isInContent: Bool = true) -> Answer {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            held.remove(button)
            // The system may have made the app active for this very press
            // before it is delivered: then it was made before that.
            guard isInContent, isBehind(at: timestamp) else { return .passes }
            held.insert(button)
            return type == .leftMouseDown ? .activates : .taken
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return held.contains(button) ? .taken : .passes
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return held.remove(button) == nil ? .passes : .taken
        default:
            return isActive ? .passes : .taken
        }
    }

    /// Whether `answer` takes such an event, asked by another monitor before
    /// it does.
    func takes(_ type: NSEvent.EventType, at timestamp: TimeInterval, button: Int = 0, isInContent: Bool = true) -> Bool {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: isInContent && isBehind(at: timestamp)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp, .rightMouseUp, .otherMouseUp: held.contains(button)
        default: !isActive
        }
    }

    private func isBehind(at timestamp: TimeInterval) -> Bool { !isActive || timestamp < activatedAt }
}

extension InactiveMouse {
    /// Goes by the app's own state, from its launch on.
    @MainActor private static var shared = InactiveMouse()
    @MainActor private static var watching: [Any] = []
    @MainActor private static var isAppActive: @MainActor () -> Bool = { NSApp.isActive }

    /// Starts keeping the pointer out. A test says for itself whether the
    /// app `isActive`, which its process never is, and what comes forward.
    @MainActor static func install(
        isActive: @escaping @MainActor () -> Bool = { NSApp.isActive }, comeForward: @escaping @MainActor (NSWindow?) -> Void = InactiveMouse.comeForward(_:)
    ) {
        guard watching.isEmpty else { return }
        isAppActive = isActive
        let center = NotificationCenter.default
        watching = [
            monitor(comeForward: comeForward) { event in
                shared.isActive = isAppActive()
                return shared.answer(to: event)
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { shared.activatedAt = ProcessInfo.processInfo.systemUptime }
            },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    for window in NSApp.windows where window.isVisible { endHover(in: window) }
                }
            },
        ]
    }

    /// Stops, after a test.
    @MainActor static func uninstall() {
        guard let monitor = watching.first else { return }
        NSEvent.removeMonitor(monitor)
        for observer in watching.dropFirst() { NotificationCenter.default.removeObserver(observer) }
        watching = []
        shared = InactiveMouse()
    }

    /// Whether `event` is kept from the app's windows, and so from its
    /// monitors.
    @MainActor static func takes(_ event: NSEvent) -> Bool {
        guard !watching.isEmpty else { return false }
        shared.isActive = isAppActive()
        guard let window = event.window else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return shared.takes(event.type, at: event.timestamp, button: event.buttonNumber, isInContent: isInContent(event, of: window))
        case .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .rightMouseUp, .otherMouseDragged, .otherMouseUp:
            return shared.takes(event.type, at: event.timestamp, button: event.buttonNumber)
        default:
            return shared.takes(event.type, at: event.timestamp)
        }
    }

    @MainActor static func comeForward(_ window: NSWindow?) {
        NSApp.activate()
        if let window { (window.attachedSheet ?? window).makeKeyAndOrderFront(nil) }
    }

    /// Hears the app's mouse events and does with each as `answer` says.
    @MainActor private static func monitor(
        comeForward: @escaping @MainActor (NSWindow?) -> Void, _ answer: @escaping @MainActor (NSEvent) -> Answer
    ) -> Any {
        NSEvent.addLocalMonitorForEvents(matching: events) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            let passes = MainActor.assumeIsolated { () -> Bool in
                switch answer(event) {
                case .passes: return true
                case .taken: return false
                case .activates:
                    comeForward(event.window)
                    return false
                }
            }
            return passes ? event : nil
        } as Any
    }

    /// `answer(to:at:button:isInContent:)` for an event as it comes.
    @MainActor mutating func answer(to event: NSEvent) -> Answer {
        guard let window = event.window else { return .passes }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return answer(to: event.type, at: event.timestamp, button: event.buttonNumber, isInContent: Self.isInContent(event, of: window))
        case .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .rightMouseUp, .otherMouseDragged, .otherMouseUp:
            return answer(to: event.type, at: event.timestamp, button: event.buttonNumber)
        default:
            return answer(to: event.type, at: event.timestamp)
        }
    }

    /// Whether a press is clear of the title bar and the edges its window is
    /// resized by.
    @MainActor private static func isInContent(_ event: NSEvent, of window: NSWindow) -> Bool {
        let edge: CGFloat = window.styleMask.contains(.resizable) ? 4 : 0
        return window.contentLayoutRect.intersection(CGRect(origin: .zero, size: window.frame.size).insetBy(dx: edge, dy: edge))
            .contains(event.locationInWindow)
    }

    /// Tells everything in `window` that follows the pointer that it left,
    /// as if it had gone out of the window: with no more of its moves
    /// heard, what was lit or skimmed would stay so.
    @MainActor static func endHover(in window: NSWindow) {
        guard let root = window.contentView, let event = NSEvent.enterExitEvent(
            with: .mouseExited, location: CGPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ) else { return }
        var views = [root]
        while let view = views.popLast() {
            views += view.subviews
            for area in view.trackingAreas where area.options.contains(.mouseEnteredAndExited) {
                (area.owner as? NSResponder)?.mouseExited(with: event)
            }
        }
    }
}

extension NSEvent {
    /// A local monitor of what the pointer does, which doesn't hear what is
    /// kept from the windows while the app is inactive (`InactiveMouse`).
    @MainActor static func addPointerMonitor(matching mask: EventTypeMask, handler: @escaping @MainActor (NSEvent) -> NSEvent?) -> Any? {
        addLocalMonitorForEvents(matching: mask) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            // Left for `InactiveMouse` to take, if it hasn't heard it yet.
            let passes = MainActor.assumeIsolated { InactiveMouse.takes(event) || handler(event) != nil }
            return passes ? event : nil
        }
    }
}
