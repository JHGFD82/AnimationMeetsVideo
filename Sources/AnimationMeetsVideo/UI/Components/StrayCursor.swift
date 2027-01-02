import AppKit

/// Puts the arrow back where a cursor was left by something that is gone.
///
/// The system keeps the last cursor set until another is, and a view with
/// none of its own sets nothing. So the I-beam of a field that closes under
/// the pointer, as a value's does on Return or Enter, stayed over the whole
/// window, and so did the copy pointer of a drag whose end was never heard.
///
/// An I-beam belongs over text and nowhere else, which can be looked up;
/// other cursors are put back by whoever sets them (`hoverCursor`).
///
/// One watcher, installed at launch (`install`), covers every window and
/// every field, so a new one needn't ask for it.
@MainActor
enum StrayCursor {
    private static var monitor: EventMonitor?
    private static var observer: (any NSObjectProtocol)?
    private static var check: Task<Void, Never>?

    /// Where the pointer is: the app's window under it, and the place in
    /// that window's coordinates. Nil over none of them, where the cursor is
    /// another app's. A test says for itself.
    static var pointer: @MainActor () -> (window: NSWindow, location: NSPoint)? = whereItIs

    static func install() {
        guard monitor == nil else { return }
        monitor = .pointer([.mouseMoved, .leftMouseUp]) { event in
            // A move with no button down: no drag is under way.
            if event.type == .mouseMoved { CopyDragCursor.end() }
            if showsIBeam { checkSoon() }
            return false
        }
        // The pointer may well stay where it is as a field closes.
        observer = NotificationCenter.default.addObserver(forName: NSText.didEndEditingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { checkSoon() }
        }
    }

    /// Stops, after a test.
    static func uninstall() {
        monitor?.stop()
        monitor = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        check?.cancel()
        check = nil
    }

    /// Once the event has been handled and SwiftUI has taken away what it
    /// closed, which takes a turn or two of the run loop.
    private static func checkSoon() {
        guard check == nil else { return }
        check = Task {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            check = nil
            putBack()
        }
    }

    /// The arrow in place of an I-beam over no text. Nothing during a press,
    /// which may have begun in text that is being selected.
    private static func putBack() {
        guard showsIBeam, NSEvent.pressedMouseButtons == 0, let (window, location) = pointer() else { return }
        if !isText(at: location, in: window) { NSCursor.arrow.set() }
    }

    private static var showsIBeam: Bool { NSCursor.current == .iBeam || NSCursor.current == .iBeamCursorForVerticalLayout }

    static func whereItIs() -> (window: NSWindow, location: NSPoint)? {
        let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        return NSApp.window(withWindowNumber: number).map { ($0, $0.mouseLocationOutsideOfEventStream) }
    }

    /// Whether what is at `location`, in the window's coordinates, is text
    /// that can be typed in or selected.
    static func isText(at location: NSPoint, in window: NSWindow) -> Bool {
        var view = window.contentView?.hitTest(location)
        while let current = view {
            if current is NSText { return true }
            // What SwiftUI puts over text that can be selected, which has
            // no class to ask for.
            if String(describing: type(of: current)).contains("TextInteraction") { return true }
            if let field = current as? NSTextField { return field.isEditable || field.isSelectable }
            view = current.superview
        }
        return false
    }
}
