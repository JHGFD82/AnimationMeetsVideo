import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Levels' sliders and the points of Curves, with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ToneGraphInteractionTests {
    @MainActor
    @Observable
    final class Rig {
        var effect: Effect
        var channel = 0
        let histogram: ToneHistogram

        init(_ id: String) throws {
            effect = Effect(kind: try #require(EffectKind(rawValue: id)))
            // Tones from a fifth to three fifths of the way up.
            let steps = (0..<ToneHistogram.count).map { step in (0.2..<0.6).contains(Double(step) / Double(ToneHistogram.count)) ? 1.0 / 51 : 0 }
            histogram = ToneHistogram(channels: [steps, steps, steps])
        }

        func setting(_ channel: Int) -> LevelsSetting { effect.kind.toneGraph?.levels[channel].setting(of: effect, at: .zero) ?? .neutral }

        var curve: ToneCurve { effect.kind.toneGraph?.curves.first.flatMap { effect.control($0) }?.curve(at: .zero) ?? .identity }
    }

    private struct Host: View {
        let rig: Rig

        var body: some View {
            VStack(spacing: 0) {
                if let levels = rig.effect.kind.toneGraph?.levels, !levels.isEmpty {
                    LevelsGraph(
                        effect: rig.effect, levels: levels, time: .zero, histogram: rig.histogram,
                        channel: Binding { rig.channel } set: { rig.channel = $0 }
                    ) { kind, change in rig.effect.changeListedControl(kind, change) }
                } else {
                    ToneGraph(effect: rig.effect, time: .zero, histogram: rig.histogram) { kind, change in rig.effect.changeControl(kind, change) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private static let width: CGFloat = 414

    /// Where the sliders under the histogram are: the layout's own sizes
    /// aren't known here, so the strip is found by pressing down the view
    /// until a press sets white there.
    private func inputSlider(_ harness: EventHarness, _ rig: Rig) async throws -> CGFloat {
        for y in stride(from: 160.0, to: 220, by: 5) {
            try await harness.click(at: CGPoint(x: 7 + 400 * 0.9, y: y))
            try await harness.settle(60)
            if abs(rig.setting(0).inputWhite - 90) < 1 { return y }
        }
        throw Missing()
    }

    private struct Missing: Error {}

    @Test func levelsSlidersAreDraggedAndMovedByTheArrows() async throws {
        let rig = try Rig("levels")
        let harness = EventHarness(Host(rig: rig), size: CGSize(width: Self.width, height: 320))
        try await harness.settle(300)
        let y = try await inputSlider(harness, rig)
        func x(_ place: Double) -> CGFloat { 7 + 400 * place }

        // Black, from its end to a tenth of the way.
        try await harness.press(at: CGPoint(x: x(0), y: y), dragTo: CGPoint(x: x(0.1), y: y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: x(0.1), y: y))
        try await harness.settle(150)
        #expect(abs(rig.setting(0).inputBlack - 10) < 1, "\rig.setting(0)")

        // The gray one, halfway between, taken lower brightens the middle.
        try await harness.press(at: CGPoint(x: x(0.5), y: y), dragTo: CGPoint(x: x(0.3), y: y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: x(0.3), y: y))
        try await harness.settle(150)
        #expect(abs(rig.setting(0).gamma - 2) < 0.1, "\rig.setting(0)")
        // An arrow moves the one picked, and Delete takes it back.
        let before = rig.setting(0).gamma
        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle(100)
        #expect(rig.setting(0).gamma < before)
        harness.key(code: 51, characters: "\u{7F}")
        try await harness.settle(100)
        #expect(rig.setting(0).gamma == 1)

        // Escape during a drag puts it back.
        let set = rig.setting(0)
        try await harness.press(at: CGPoint(x: x(0.9), y: y), dragTo: CGPoint(x: x(0.7), y: y))
        #expect(rig.setting(0).inputWhite < 80)
        harness.escape()
        try await harness.settle(100)
        harness.mouse(.leftMouseUp, at: CGPoint(x: x(0.7), y: y))
        try await harness.settle(150)
        #expect(rig.setting(0) == set)

        // Another channel's sliders are its own.
        rig.channel = 1
        try await harness.settle(150)
        try await harness.press(at: CGPoint(x: x(1), y: y), dragTo: CGPoint(x: x(0.8), y: y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: x(0.8), y: y))
        try await harness.settle(150)
        #expect(abs(rig.setting(1).inputWhite - 80) < 1 && rig.setting(0) == set)
    }

    /// The plot of Curves: under the picker, a rectangle found from the
    /// view's sizes as `ToneGraph` lays it out.
    private func plot(_ harness: EventHarness, _ rig: Rig) async throws -> ToneGraphLayout {
        // The top of the graph, found by a press near the middle: the
        // point added says how far down it was.
        let probe = CGPoint(x: Self.width / 2, y: 200)
        try await harness.click(at: probe)
        try await harness.settle(400)
        let added = try #require(rig.curve.points.count == 3 ? rig.curve.points[1] : nil)
        let height = (Self.width * 0.8).clamped(between: 180, and: 340).rounded() - 16 - ToneCurveEdgeSlider.height - 4
        rig.effect = Effect(kind: rig.effect.kind)
        try await harness.settle(100)
        return ToneGraphLayout(plot: CGRect(x: 8, y: probe.y - CGFloat(1 - added.y) * height, width: Self.width - 16, height: height))
    }

    @Test func curvesPointsAreAddedMovedAndDraggedOff() async throws {
        let rig = try Rig("curves")
        let harness = EventHarness(Host(rig: rig), size: CGSize(width: Self.width, height: 460))
        try await harness.settle(300)
        let layout = try await plot(harness, rig)

        // A drag from the line adds a point and moves it.
        try await harness.press(at: layout.point(0.5, 0.5), dragTo: layout.point(0.5, 0.7))
        harness.mouse(.leftMouseUp, at: layout.point(0.5, 0.7))
        try await harness.settle(400)
        #expect(rig.curve.points.count == 3 && abs(rig.curve.points[1].y - 0.7) < 0.03, "\(rig.curve.points)")

        // The end points move up and down too, and stay when dragged off.
        try await harness.press(at: layout.point(0, 0), dragTo: layout.point(0, 0.2))
        harness.mouse(.leftMouseUp, at: layout.point(0, 0.2))
        try await harness.settle(400)
        #expect(abs(rig.curve.points[0].y - 0.2) < 0.03 && rig.curve.points[0].x == 0, "\(rig.curve.points)")

        // Off the graph a point is gone; let go there, it stays gone.
        let from = layout.point(0.5, 0.7), off = CGPoint(x: from.x, y: layout.plot.maxY + 60)
        try await harness.press(at: from, dragTo: off)
        #expect(rig.curve.points.count == 2)
        harness.mouse(.leftMouseUp, at: off)
        try await harness.settle(400)
        #expect(rig.curve.points.count == 2)

        // Escape while it is off brings it back.
        try await harness.press(at: layout.point(0.5, 0.6), dragTo: layout.point(0.5, 0.8))
        harness.mouse(.leftMouseUp, at: layout.point(0.5, 0.8))
        try await harness.settle(400)
        let kept = rig.curve
        #expect(kept.points.count == 3)
        try await harness.press(at: layout.point(0.5, 0.8), dragTo: off)
        harness.escape()
        try await harness.settle(100)
        harness.mouse(.leftMouseUp, at: off)
        try await harness.settle(200)
        #expect(rig.curve == kept)
    }
}
}
