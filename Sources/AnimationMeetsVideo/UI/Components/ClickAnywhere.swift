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

private struct ClickAnywhereMonitor: NSViewRepresentable {
    let isActive: Bool
    let outside: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.action = action
        view.outside = outside
        view.isActive = isActive
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.isActive = false
    }

    final class MonitorView: NSView {
        var action: () -> Void = {}
        var outside = false
        var isActive = false {
            didSet { if isActive != oldValue { isActive ? startMonitoring() : stopMonitoring() } }
        }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func startMonitoring() {
            monitor = NSEvent.addPointerMonitor(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window else { return }
                    if self.outside, self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { return }
                    self.action()
                }
                return event
            }
        }

        private func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
