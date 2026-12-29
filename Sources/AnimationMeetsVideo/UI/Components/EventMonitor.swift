import AppKit

/// A local monitor of the app's events: hears each one before the window
/// it is for, on the main thread, until it is stopped or let go of.
/// `handler` returns true to take the event, which then goes no further.
///
/// A view that listens in its own window is an `EventMonitorView` instead,
/// which has the rules for doing so. This is for objects that listen while
/// something is under way, such as a drag (`DragEscape`), or for the whole
/// app (`ClickKeys`).
@MainActor
final class EventMonitor {
    private var token: Any?

    private init(token: Any?) { self.token = token }

    /// Hears every event of `mask`, also while the app is inactive. What
    /// the pointer does is heard with `pointer` instead, unless that is
    /// wanted.
    convenience init(_ mask: NSEvent.EventTypeMask, handler: @escaping @MainActor (NSEvent) -> Bool) {
        self.init(token: NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            return MainActor.assumeIsolated { handler(event) } ? nil : event
        })
    }

    /// Hears what the pointer does, but for what is kept from the windows
    /// while the app is inactive (`InactiveMouse`).
    static func pointer(_ mask: NSEvent.EventTypeMask, handler: @escaping @MainActor (NSEvent) -> Bool) -> EventMonitor {
        EventMonitor(token: NSEvent.addPointerMonitor(matching: mask) { handler($0) ? nil : $0 })
    }

    /// Safe to call again.
    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    isolated deinit { stop() }
}

extension NSEvent.EventTypeMask {
    /// Any of the mouse's buttons going down.
    static let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
}

extension NSEvent {
    /// Where a pointer event is in SwiftUI's global space: its window's
    /// content, from the top left.
    @MainActor var globalLocation: CGPoint? {
        guard let height = window?.contentView?.bounds.height else { return nil }
        return CGPoint(x: locationInWindow.x, y: height - locationInWindow.y)
    }
}
