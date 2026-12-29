import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Dragging in the keyframe graph with real events (see `EventHarness`;
/// run with `UI_EVENTS=1`): at an edge the graph scrolls on.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct KeyframeGraphInteractionTests {
    private static let size = CGSize(width: 620, height: 340)

    /// The Opacity of a ten-second clip, keyed at `times`, rising 10% each.
    @MainActor
    private final class Stage {
        var project = EditingProject.empty
        let hud = KeyframeGraphHUDs()
        let link: KeyframeGraphLink
        let key: ParameterKey
        let input = GraphInput()
        let harness: EventHarness
        private let clipID: UUID

        /// Linked with the clip's Rotation, the graph shows its first
        /// `shown` seconds.
        init(times: [Double], shown: Double? = nil) async throws {
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID, duration: CMTime(value: 10, timescale: 1))
            let shape = try #require(added)
            clipID = shape.clipID
            let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            let transformID = try #require(transform)
            var keys: [ParameterKey] = []
            project.editClip(shape.clipID, in: timelineID) { clip in
                guard let e = clip.effects.index(of: transformID) else { return }
                for kind in [ControlKind.opacity, .rotation] {
                    guard let index = clip.effects[e].controls.firstIndex(where: { $0.kind == kind }) else { continue }
                    let control = clip.effects[e].controls[index]
                    keys.append(ParameterKey(timelineID: timelineID, parameter: .control(kind, clipID: clip.id, effectID: clip.effects[e].id, controlID: control.id)))
                    guard kind == .opacity else { continue }
                    clip.effects[e].controls[index].number = AnimatedValue(ComponentValue(values: [10]), keyframes: times.enumerated().map {
                        Keyframe(time: CMTime(seconds: $0.element, preferredTimescale: 600), value: ComponentValue(values: [Double($0.offset + 1) * 10]))
                    })
                }
            }
            key = try #require(keys.first)
            link = KeyframeGraphLink(shown == nil ? [key] : keys)
            if let shown { link.viewport.times = 0...shown }
            hud.update(project: project)
            harness = EventHarness(KeyframeGraphView(hud: hud, key: key, input: input, link: link), size: KeyframeGraphInteractionTests.size)
            hud.onEdit = { [unowned self] edit in
                edit(&project)
                hud.update(project: project)
            }
            try await harness.settle(200)
        }

        var picked: Int { link.selected[key]?.count ?? 0 }
        var times: [Double] {
            let clip = project.clipAndLayer(clipID, in: project.rootTimelineID)?.clip
            let control = clip?.effects.flatMap(\.controls).first { $0.kind == .opacity }
            return control?.number.keyframes.map(\.time.seconds) ?? []
        }
    }

    @Test func aLassoAtTheSideScrollsOnToMoreKeyframes() async throws {
        let stage = try await Stage(times: (0..<10).map(Double.init), shown: 3)
        // From below the first keyframe, just past it, up to the right.
        let start = CGPoint(x: 56, y: Self.size.height - 22), end = CGPoint(x: Self.size.width - 16, y: 60)
        try await stage.harness.press(at: start, dragTo: end)
        try await waitUntil("the nine others", limit: .seconds(15)) { stage.picked == 9 }
        #expect((stage.link.viewport.times?.upperBound ?? 0) > 8.9)
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(250)
        #expect(stage.picked == 9)
    }

    @Test func aLassoAtTheBottomScrollsDownToLowerKeyframes() async throws {
        let stage = try await Stage(times: (0..<10).map(Double.init))
        // The low ones pushed out below.
        stage.input.scroll = GraphInput.Scroll(dx: 0, dy: 140)
        try await stage.harness.settle(200)
        let end = CGPoint(x: 56, y: Self.size.height - 22)
        try await stage.harness.press(at: CGPoint(x: Self.size.width - 18, y: 100), dragTo: end)
        try await waitUntil("the low keyframes", limit: .seconds(15)) { stage.picked >= 6 }
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(250)
        #expect(stage.picked >= 6)
    }

    /// Held at the side, a keyframe goes on past what the graph showed.
    @Test func aKeyframeHeldAtTheSideGoesOnWithTheGraph() async throws {
        let stage = try await Stage(times: [0, 2], shown: 3)
        // Picked by a lasso first, to find it: the only one right of 1 s.
        let plot = (left: CGFloat(52), right: Self.size.width - 14)
        let x = plot.left + (plot.right - plot.left) * 2 / 3
        var y: CGFloat?
        for candidate in stride(from: Self.size.height - 24, to: 60, by: -10) where y == nil {
            stage.link.selected[stage.key]?.clear()
            try await stage.harness.click(at: CGPoint(x: x, y: candidate))
            if stage.picked == 1 { y = candidate }
        }
        let start = CGPoint(x: x, y: try #require(y)), end = CGPoint(x: Self.size.width - 16, y: start.y)
        try await stage.harness.press(at: start, dragTo: end)
        try await waitUntil("the graph to scroll", limit: .seconds(15)) { (stage.link.viewport.times?.upperBound ?? 0) > 6 }
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(300)
        #expect(stage.times.count == 2 && stage.times[0] == 0)
        #expect((stage.times.last ?? 0) > 5, "\(stage.times)")
    }
}
}
