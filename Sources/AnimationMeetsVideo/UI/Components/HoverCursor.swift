import AppKit
import SwiftUI

/// Whether the pointer is over a view that sets the cursor, so that only
/// that view puts the arrow back.
@MainActor
final class CursorHover {
    private var isOver = false
    private let arrow: NSCursor
    private let set: (NSCursor) -> Void

    /// `set` shows a cursor; a test hears it instead.
    init(arrow: NSCursor = .arrow, set: @escaping (NSCursor) -> Void = { $0.set() }) {
        self.arrow = arrow
        self.set = set
    }

    func moved(over cursor: NSCursor) {
        isOver = true
        set(cursor)
    }

    /// The pointer left the view, or the view went from under it.
    func leave() {
        guard isOver else { return }
        isOver = false
        set(arrow)
    }
}

private struct HoverCursor: ViewModifier {
    let cursor: (CGPoint) -> NSCursor?
    let onHover: (CGPoint?) -> Void
    /// A box, so that a hover beginning draws nothing again.
    @State private var hover = CursorHover()

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    if let cursor = cursor(location) { hover.moved(over: cursor) } else { hover.leave() }
                    onHover(location)
                case .ended:
                    hover.leave()
                    onHover(nil)
                }
            }
            .onDisappear { hover.leave() }
            // Hidden with the app, the hover may never end.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in hover.leave() }
    }
}

extension View {
    /// `cursor` while the pointer is over the view, and the arrow again once
    /// it leaves or the view goes away under it, as a tool's overlay does
    /// when another tool is picked: a crosshair left set stayed over the
    /// whole window. `onHover` is told where the pointer is, nil as it
    /// leaves.
    func hoverCursor(_ cursor: NSCursor, onHover: @escaping (CGPoint?) -> Void = { _ in }) -> some View {
        modifier(HoverCursor(cursor: { _ in cursor }, onHover: onHover))
    }

    /// As `hoverCursor(_:onHover:)`, with the cursor chosen by where the
    /// pointer is in the view, for one that draws several things to press;
    /// nil where it has none of its own.
    func hoverCursor(_ cursor: @escaping (CGPoint) -> NSCursor?) -> some View {
        modifier(HoverCursor(cursor: cursor, onHover: { _ in }))
    }
}
