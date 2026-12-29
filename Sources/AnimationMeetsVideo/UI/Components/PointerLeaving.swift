import AppKit
import SwiftUI

extension View {
    /// Calls `action` when the pointer leaves this view, however it goes.
    ///
    /// `onHover` alone isn't enough where missing it leaves something
    /// shown: it is AppKit's tracking areas, which can go quiet after a
    /// drag or once the window has lost the keys (as `StripPointer` found).
    /// So the window's own moves are heard too. Off the window's edge there
    /// are none, and `onHover` says it. `action` may be called twice.
    func onPointerLeaving(_ action: @escaping () -> Void) -> some View {
        onHover { if !$0 { action() } }
            .background { PointerLeaving(action: action) }
    }
}

/// Hears a move off the view it is behind, after one over it.
private struct PointerLeaving: EventMonitoring {
    let action: () -> Void

    func update(_ view: MonitorView) { view.action = action }

    final class MonitorView: EventMonitorView {
        var action: (() -> Void)?
        private var isInside = false

        override var pointerEvents: NSEvent.EventTypeMask { .mouseMoved }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            let wasInside = isInside
            isInside = isUnder(event)
            if wasInside, !isInside { action?() }
            return false
        }
    }
}
