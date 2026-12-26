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
            guard isInContent, !isActive || timestamp < activatedAt else { return .passes }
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
}

extension InactiveMouse {
    /// Goes by the app's own state, from its launch on.
    @MainActor private static var shared = InactiveMouse()
    @MainActor private static var watching: [Any] = []

    /// Starts keeping the pointer out. Before any other monitor, so none of
    /// them hears what this takes.
    @MainActor static func install() {
        guard watching.isEmpty else { return }
        let center = NotificationCenter.default
        watching = [
            monitor { event in
                shared.isActive = NSApp.isActive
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

    /// Hears the app's mouse events first and does with each as `answer`
    /// says; to be given to `NSEvent.removeMonitor` when done with.
    @MainActor static func monitor(_ answer: @escaping @MainActor (NSEvent) -> Answer) -> Any {
        NSEvent.addLocalMonitorForEvents(matching: events) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            let passes = MainActor.assumeIsolated { () -> Bool in
                switch answer(event) {
                case .passes: return true
                case .taken: return false
                case .activates:
                    NSApp.activate()
                    if let window = event.window { (window.attachedSheet ?? window).makeKeyAndOrderFront(nil) }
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
            let edge: CGFloat = window.styleMask.contains(.resizable) ? 4 : 0
            let content = window.contentLayoutRect.intersection(CGRect(origin: .zero, size: window.frame.size).insetBy(dx: edge, dy: edge))
            return answer(
                to: event.type, at: event.timestamp, button: event.buttonNumber, isInContent: content.contains(event.locationInWindow)
            )
        case .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .rightMouseUp, .otherMouseDragged, .otherMouseUp:
            return answer(to: event.type, at: event.timestamp, button: event.buttonNumber)
        default:
            return answer(to: event.type, at: event.timestamp)
        }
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
