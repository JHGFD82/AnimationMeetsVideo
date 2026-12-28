import AppKit
import SwiftUI

private struct HoverCursor: ViewModifier {
    let cursor: NSCursor
    let onHover: (CGPoint?) -> Void
    /// A box, so that a hover beginning draws nothing again.
    @State private var hover = Hover()

    private final class Hover { var isOver = false }

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hover.isOver = true
                    cursor.set()
                    onHover(location)
                case .ended:
                    leave()
                    onHover(nil)
                }
            }
            .onDisappear(perform: leave)
            // Hidden with the app, the hover may never end.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in leave() }
    }

    private func leave() {
        guard hover.isOver else { return }
        hover.isOver = false
        NSCursor.arrow.set()
    }
}

extension View {
    /// `cursor` while the pointer is over the view, and the arrow again once
    /// it leaves or the view goes away under it, as a tool's overlay does
    /// when another tool is picked: a crosshair left set stayed over the
    /// whole window. `onHover` is told where the pointer is, nil as it
    /// leaves.
    func hoverCursor(_ cursor: NSCursor, onHover: @escaping (CGPoint?) -> Void = { _ in }) -> some View {
        modifier(HoverCursor(cursor: cursor, onHover: onHover))
    }
}
