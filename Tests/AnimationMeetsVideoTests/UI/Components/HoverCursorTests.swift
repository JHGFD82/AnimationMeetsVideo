import AppKit
import Testing
@testable import AnimationMeetsVideo

/// The cursor a view sets while the pointer is over it (`hoverCursor`).
/// SwiftUI tells no view of hovering in a test's window, which is never the
/// active app's, so what the modifier keeps is tried by itself.
@MainActor
@Suite struct HoverCursorTests {
    private final class Shown { var cursors: [NSCursor] = [] }

    @Test func theArrowIsBackOnceTheViewIsLeftOrGone() {
        let shown = Shown(), hand = NSCursor.pointingHand, cross = NSCursor.crosshair, arrow = NSCursor.arrow
        let hover = CursorHover(arrow: arrow) { shown.cursors.append($0) }
        hover.moved(over: cross)
        hover.moved(over: hand)
        hover.leave()
        #expect(shown.cursors.map(ObjectIdentifier.init) == [cross, hand, arrow].map(ObjectIdentifier.init))
    }

    /// A view going away elsewhere in the window doesn't take the cursor
    /// from the one the pointer is over, nor one left take it twice.
    @Test func aViewThePointerIsNotOverLeavesTheCursorAlone() {
        let shown = Shown()
        let hover = CursorHover { shown.cursors.append($0) }
        hover.leave()
        #expect(shown.cursors.isEmpty)
        hover.moved(over: .crosshair)
        hover.leave()
        hover.leave()
        #expect(shown.cursors.count == 2)
    }
}
