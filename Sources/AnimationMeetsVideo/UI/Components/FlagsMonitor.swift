import AppKit
import SwiftUI

/// Calls `onChange` as a modifier key goes down or comes up in this view's
/// window.
struct FlagsMonitor: NSViewRepresentable {
    let onChange: (NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stop()
    }

    final class MonitorView: NSView {
        var onChange: ((NSEvent.ModifierFlags) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window else { return }
                    self.onChange?(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
