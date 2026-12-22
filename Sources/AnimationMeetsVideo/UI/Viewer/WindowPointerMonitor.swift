import AppKit
import SwiftUI

/// Where the pointer is anywhere over the window, in the top-left
/// coordinates of the view it is the background of, while `followsMoves`:
/// past that view's edge too, which its hover doesn't see. Trace follows
/// the pointer out of the viewer this way, along the frame's edge. While
/// `isActive` it also tells each press's click count, before the views
/// under the pointer get it. It only watches: they get every event as
/// before.
struct WindowPointerMonitor: NSViewRepresentable {
    var isActive: Bool
    var followsMoves: Bool
    var onMove: (CGPoint) -> Void
    var onPress: (Int) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onMove = onMove
        view.onPress = onPress
        view.followsMoves = followsMoves
        view.isActive = isActive
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.isActive = false }

    final class MonitorView: NSView {
        var onMove: ((CGPoint) -> Void)?
        var onPress: ((Int) -> Void)?
        var isActive = false {
            didSet { if isActive != oldValue { watch(window) } }
        }
        var followsMoves = false {
            didSet { if followsMoves != oldValue { watch(window) } }
        }

        private var monitor: Any?
        /// The window's own `acceptsMouseMovedEvents`, given back when
        /// this stops watching it.
        private var watched: (window: NSWindow, accepted: Bool)?

        override var isFlipped: Bool { true }

        /// Clicks go to the views around it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            watch(nil)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch(window)
        }

        private func watch(_ window: NSWindow?) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let watched { watched.window.acceptsMouseMovedEvents = watched.accepted }
            watched = nil
            guard isActive, let window else { return }
            if followsMoves {
                // Moves over views without a tracking area of their own
                // are sent only to a window that asks for them.
                watched = (window, window.acceptsMouseMovedEvents)
                window.acceptsMouseMovedEvents = true
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: followsMoves ? [.mouseMoved, .leftMouseDown] : [.leftMouseDown]) { [weak self] event in
                // Local monitors run on the main thread.
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.moved(event) }
                return event
            }
        }

        private func moved(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            if event.type == .leftMouseDown { return onPress?(event.clickCount) ?? () }
            onMove?(convert(event.locationInWindow, from: nil))
        }
    }
}
