import AppKit
import SwiftUI

/// Calls `onChange` as a modifier key goes down or comes up in this view's
/// window.
struct FlagsMonitor: EventMonitoring {
    let onChange: (NSEvent.ModifierFlags) -> Void

    func update(_ view: MonitorView) {
        view.onChange = onChange
    }

    final class MonitorView: EventMonitorView {
        var onChange: ((NSEvent.ModifierFlags) -> Void)?

        override var events: NSEvent.EventTypeMask { .flagsChanged }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            onChange?(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
            return false
        }
    }
}
