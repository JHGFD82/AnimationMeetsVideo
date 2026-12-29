import AppKit
import SwiftUI

/// Where the pointer is anywhere over the window, in the top-left
/// coordinates of the view it is the background of, while `followsMoves`:
/// past that view's edge too, which its hover doesn't see. Trace follows
/// the pointer out of the viewer this way, along the frame's edge. While
/// `isActive` it also tells each press's click count, before the views
/// under the pointer get it. It only watches: they get every event as
/// before.
struct WindowPointerMonitor: EventMonitoring {
    var isActive: Bool
    var followsMoves: Bool
    var onMove: (CGPoint) -> Void
    var onPress: (Int) -> Void

    func update(_ view: MonitorView) {
        view.onMove = onMove
        view.onPress = onPress
        view.followsMoves = followsMoves
        view.isListening = isActive
    }

    final class MonitorView: EventMonitorView {
        var onMove: ((CGPoint) -> Void)?
        var onPress: ((Int) -> Void)?
        var followsMoves = false {
            didSet { if followsMoves != oldValue { listen() } }
        }

        /// The window's own `acceptsMouseMovedEvents`, given back when
        /// this stops watching it.
        private var watched: (window: NSWindow, accepted: Bool)?

        override var pointerEvents: NSEvent.EventTypeMask { followsMoves ? [.mouseMoved, .leftMouseDown] : [.leftMouseDown] }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            stopListening()
        }

        override func startedListening(in window: NSWindow) {
            guard followsMoves else { return }
            // Moves over views without a tracking area of their own are
            // sent only to a window that asks for them.
            watched = (window, window.acceptsMouseMovedEvents)
            window.acceptsMouseMovedEvents = true
        }

        override func stoppedListening() {
            if let watched { watched.window.acceptsMouseMovedEvents = watched.accepted }
            watched = nil
        }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            if event.type == .leftMouseDown { onPress?(event.clickCount) } else { onMove?(location(of: event)) }
            return false
        }
    }
}
