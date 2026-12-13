import AppKit
import SwiftUI

extension View {
    /// Runs `action` the moment the mouse goes down anywhere in the view's
    /// frame, with the system's click count, alongside whatever the
    /// controls in it do with the click.
    ///
    /// For selecting: a tap gesture waits until it knows a click isn't the
    /// start of a double-click whenever one is attached for that, so the
    /// selection lagged and quick clicks seemed lost, and a tap only counts
    /// on the view it is attached to. The section lane selects the same way.
    ///
    /// A press is told by its number (`ClickKeys.pressNumber`), not by the
    /// app's current event, which isn't always the press: events sent
    /// straight to the app, as the event tests send them, don't change it,
    /// so no press was ever heard there.
    func onMouseDown(perform action: @escaping (_ clickCount: Int) -> Void) -> some View {
        modifier(MouseDownAction(action: action))
    }
}

private struct MouseDownAction: ViewModifier {
    let action: (_ clickCount: Int) -> Void
    /// The press last acted on, so each is acted on once, not at each
    /// step of a drag.
    @State private var heard: Int?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0).onChanged { _ in
                    let press = ClickKeys.pressNumber
                    guard press != heard else { return }
                    heard = press
                    action(ClickKeys.clickCount)
                }
            )
    }
}
