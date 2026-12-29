import AppKit
import SwiftUI

extension View {
    /// Runs `action` on the next click of any button anywhere in the
    /// view's window, while `isActive`. The click still goes where it was
    /// aimed: this only listens, for things like a notice that any click
    /// puts away. With `outside`, a click on the view itself doesn't count,
    /// as for letting go of what is selected in it.
    func onClickAnywhere(isActive: Bool, outside: Bool = false, perform action: @escaping () -> Void) -> some View {
        background(ClickAnywhereMonitor(isActive: isActive, outside: outside, action: action))
    }
}

private struct ClickAnywhereMonitor: EventMonitoring {
    let isActive: Bool
    let outside: Bool
    let action: () -> Void

    func update(_ view: MonitorView) {
        view.action = action
        view.outside = outside
        view.isListening = isActive
    }

    final class MonitorView: EventMonitorView {
        var action: () -> Void = {}
        var outside = false

        override var pointerEvents: NSEvent.EventTypeMask { .presses }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            if !(outside && bounds.contains(location(of: event))) { action() }
            return false
        }
    }
}
