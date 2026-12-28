import AppKit
import SwiftUI

/// Calls `onRelease` as a key comes up, or the left mouse button does, in
/// this view's window. It only listens: both go on to where they were
/// going.
struct KeyReleaseMonitor: NSViewRepresentable {
    let onRelease: (NSEvent) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onRelease = onRelease
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onRelease = onRelease
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stop()
    }

    final class MonitorView: NSView {
        var onRelease: ((NSEvent) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyUp, .leftMouseUp]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window else { return }
                    self.onRelease?(event)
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
