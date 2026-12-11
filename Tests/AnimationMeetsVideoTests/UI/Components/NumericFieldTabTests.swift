import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The order Tab moves through a panel's values in: along a row, then down.
struct NumericFieldTabOrderTests {
    @Test func valuesAreInReadingOrder() {
        let frames: [String: CGRect] = [
            "below": CGRect(x: 10, y: 40, width: 40, height: 16),
            "y": CGRect(x: 70, y: 11, width: 40, height: 16),
            "x": CGRect(x: 10, y: 10, width: 40, height: 16),
            "belowRight": CGRect(x: 70, y: 40, width: 40, height: 16),
        ]
        #expect(NumericFieldTabOrder.readingOrder(frames) == ["x", "y", "below", "belowRight"])
    }

    @MainActor
    @Test func tabAsksForTheNextValueAndShiftTabThePreviousStoppingAtTheEnds() {
        let order = NumericFieldTabOrder()
        let x = UUID(), y = UUID()
        order.place(x, at: CGRect(x: 0, y: 0, width: 40, height: 16))
        order.place(y, at: CGRect(x: 60, y: 0, width: 40, height: 16))
        #expect(order.move(from: x, backward: false))
        #expect(order.opening == y)
        #expect(order.move(from: y, backward: true))
        #expect(order.opening == x)
        #expect(!order.move(from: y, backward: false))
        #expect(!order.move(from: x, backward: true))
        order.remove(y)
        #expect(!order.move(from: x, backward: false))
    }
}

extension EventSuites {
/// Tab in an open value, with real key events (see `EventHarness`; run
/// with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime, .timeLimit(.minutes(1)))
struct NumericFieldTabTests {
    @MainActor @Observable
    final class Position {
        var x = 10.0
        var y = 20.0
        var openX = false
    }

    /// A position's X and Y, side by side, in a panel's tab order.
    private struct Fields: View {
        @Bindable var position: Position

        var body: some View {
            HStack {
                NumericField(value: position.x, accessibilityName: "X", editRequest: $position.openX) { position.x = $0 }
                NumericField(value: position.y, accessibilityName: "Y") { position.y = $0 }
                // Something Tab would otherwise go on to.
                TextField("Name", text: .constant("Title")).frame(width: 80)
            }
            .padding(10)
            .numericFieldTabOrder()
        }
    }

    private func editor(_ harness: EventHarness) -> NSTextView? {
        (harness.window.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil }
    }

    @Test func tabInXEntersItAndOpensY() async throws {
        let position = Position()
        let harness = EventHarness(Fields(position: position), size: CGSize(width: 300, height: 60))
        position.openX = true
        try await harness.settle(150)
        let xEditor = try #require(editor(harness))
        #expect(xEditor.string == "10")
        xEditor.string = "15"
        xEditor.didChangeText()
        // Through the window, as keys come: SwiftUI's key presses are
        // found there, not in the field editor.
        harness.key(code: 48, characters: "\t")
        try await harness.settle(150)
        #expect(position.x == 15)
        let yEditor = try #require(editor(harness))
        #expect(yEditor.string == "20")

        // Shift-Tab goes back to X.
        harness.key(code: 48, characters: "\u{19}", flags: .shift)
        try await harness.settle(150)
        #expect(try #require(editor(harness)).string == "15")
    }
}
}
