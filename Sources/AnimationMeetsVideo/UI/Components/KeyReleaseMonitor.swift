import AppKit
import SwiftUI

/// Calls `onRelease` as a key comes up, or the left mouse button does, in
/// this view's window. It only listens: both go on to where they were
/// going.
struct KeyReleaseMonitor: EventMonitoring {
    let onRelease: (NSEvent) -> Void

    func update(_ view: MonitorView) {
        view.onRelease = onRelease
    }

    final class MonitorView: EventMonitorView {
        var onRelease: ((NSEvent) -> Void)?

        override var events: NSEvent.EventTypeMask { [.keyUp, .leftMouseUp] }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            onRelease?(event)
            return false
        }
    }
}
