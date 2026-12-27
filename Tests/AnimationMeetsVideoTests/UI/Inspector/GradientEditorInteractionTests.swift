import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A gradient's stops with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct GradientEditorInteractionTests {
    @MainActor @Observable
    fileprivate final class Kept {
        var control: EffectControl

        init() throws {
            var effect = Effect(kind: .rectangle)
            effect.changeControl(.fill) { $0.setPaint(.linear) }
            control = try #require(effect.control(.fill))
        }

        var gradient: PaintGradient? { control.gradient(at: .zero) }
    }

    private struct Row: View {
        let kept: Kept

        var body: some View {
            GradientEditor(control: kept.control, time: .zero, isReadOnly: false) { $0(&kept.control) }
                .environment(\.hasRoomForGradients, true)
                .padding(20)
        }
    }

    private func well(in view: NSView) -> NSColorWell? {
        (view as? NSColorWell) ?? view.subviews.lazy.compactMap { well(in: $0) }.first
    }

    /// A double-click on a stop opens the color panel on it; the stop
    /// clicked next is the one it then colors.
    @Test func aDoubleClickOnAStopOpensItsColor() async throws {
        defer { NSColorPanel.shared.close() }
        NSColorPanel.shared.close()
        let kept = try Kept()
        let harness = EventHarness(Row(kept: kept), size: CGSize(width: 400, height: 260))
        try await harness.settle(300)
        let before = try #require(kept.gradient)
        #expect(before.stops.count == 2)
        // The bar is 26 high, the stops 16 under it, each centered on its
        // place along the bar, which is 8 in from the ends.
        func stop(_ index: Int) -> CGPoint { CGPoint(x: 28 + 344 * before.stops[index].location, y: 20 + 26 + 9) }
        try await harness.click(at: stop(1))
        #expect(!NSColorPanel.shared.isVisible)
        try await harness.doubleClick(at: stop(1))
        try await waitUntil("the color panel to open") { NSColorPanel.shared.isVisible }
        let well = try #require(harness.window.contentView.flatMap { self.well(in: $0) })
        #expect(well.isActive)

        func pick(_ color: NSColor) {
            well.color = color
            _ = well.sendAction(well.action, to: well.target)
        }
        pick(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        try await waitUntil("the second stop to be red") { kept.gradient?.stops[1].color == [1, 0, 0, 1] }
        #expect(kept.gradient?.stops[0] == before.stops[0])
        try await harness.click(at: stop(0))
        let first = try #require(kept.gradient?.stops[0].color)
        try await waitUntil("the panel to be on the first stop; \(harness.delivered); key \(harness.window.isKeyWindow)", limit: .seconds(20)) {
            guard let shown = well.color.usingColorSpace(.sRGB) else { return false }
            return zip(first, [shown.redComponent, shown.greenComponent, shown.blueComponent]).allSatisfy { abs($0 - $1) < 0.01 }
        }
        pick(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        try await waitUntil("the first stop to be blue") { kept.gradient?.stops[0].color == [0, 0, 1, 1] }
        #expect(kept.gradient?.stops[1].color == [1, 0, 0, 1])
    }

    /// Each stop is dragged by itself, a click on the bar between them
    /// adds one, and one dragged off the bar goes.
    @Test func stopsAreDraggedAndAdded() async throws {
        let kept = try Kept()
        let harness = EventHarness(Row(kept: kept), size: CGSize(width: 400, height: 260))
        try await harness.settle(300)
        try await harness.press(at: CGPoint(x: 28, y: 55), dragTo: CGPoint(x: 28 + 86, y: 55))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 28 + 86, y: 55))
        try await waitUntil("the first stop to be a quarter along") { abs((kept.gradient?.stops[0].location ?? 0) - 0.25) < 0.02 }
        #expect(kept.gradient?.stops[1].location == 1)
        try await harness.click(at: CGPoint(x: 28 + 172, y: 33))
        try await waitUntil("a stop to be added") { kept.gradient?.stops.count == 3 }
        #expect(kept.gradient?.stops.contains { abs($0.location - 0.5) < 0.01 } == true)
        let last = CGPoint(x: 28 + 344, y: 55), off = CGPoint(x: last.x, y: last.y + 60)
        try await harness.press(at: last, dragTo: off)
        harness.mouse(.leftMouseUp, at: off)
        try await waitUntil("the last stop to be taken out") { kept.gradient?.stops.count == 2 }
        #expect(kept.gradient?.stops.allSatisfy { $0.location < 0.9 } == true)
    }
}
}
