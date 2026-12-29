import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A lasso across the effects panel's lanes with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`): at an edge the lanes scroll on.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct LaneLassoInteractionTests {
    private static let size = CGSize(width: 760, height: 420)

    @MainActor
    private final class Stage {
        let state: ProjectState
        let panelState = EffectsPanelState()
        let lanes: LaneViewport
        let harness: EventHarness
        /// Keeps the window but the card from the pointer, as a designer's
        /// card does.
        private var block: WindowInputBlock?

        var picks: LaneKeyframePicks { panelState.keyframes }
        var picked: Int { picks.picked.items.count }

        /// A ten-second clip with `count` Transforms, each one's Rotation
        /// keyed every second. With `inCard`, the panel is a designer's.
        init(transforms count: Int, inCard: Bool = false) async throws {
            var project = EditingProject.empty
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID, duration: CMTime(value: 10, timescale: 1))
            let shape = try #require(added)
            project.editClip(shape.clipID, in: timelineID) { clip in
                clip.effects = (0..<count).map { _ in
                    var effect = Effect(kind: .transform)
                    guard let index = effect.controls.firstIndex(where: { $0.kind == .rotation }) else { return effect }
                    effect.controls[index].number = AnimatedValue(ComponentValue(values: [0]), keyframes: (0..<10).map {
                        Keyframe(time: CMTime(value: CMTimeValue($0), timescale: 1), value: ComponentValue(values: [Double($0)]))
                    })
                    return effect
                }
            }
            let state = ProjectState(project)
            self.state = state
            let panel = EffectsPanel(
                project: Binding(get: { state.value }, set: { state.value = $0 }), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: panelState, onSeek: { _ in }, onSelectTransition: { _ in }
            )
            lanes = panel.lanes
            harness = EventHarness(panel.environment(state).environment(\.isInDraftCard, inCard), size: LaneLassoInteractionTests.size)
            if inCard {
                let card = CGRect(origin: .zero, size: LaneLassoInteractionTests.size)
                block = WindowInputBlock(window: harness.window, except: { card }) {}
            }
            try await harness.settle(300)
        }

        func close() { block?.end() }

        /// The keyframes at a second, down the panel.
        func centers(at second: Int64) -> [CGPoint] {
            let time = CMTime(value: second, timescale: 1)
            let keyed = picks.lanes.filter { $0.value.times.contains(time) }.keys
            return keyed.compactMap { picks.center(of: .init(lane: $0, time: time)) }.sorted { $0.y < $1.y }
        }
    }

    @Test func aLassoAtTheSideScrollsTheLanesOn() async throws {
        let stage = try await Stage(transforms: 1)
        stage.lanes.zoom(by: 4, aboutX: 0)
        try await stage.harness.settle(200)
        let first = try #require(stage.centers(at: 1).first), last = try #require(stage.centers(at: 9).first)
        try #require(last.x > Self.size.width)
        // From between 0 s and 1 s, so all but the first.
        let start = CGPoint(x: first.x - 30, y: first.y - 8), end = CGPoint(x: Self.size.width - 6, y: first.y + 8)
        try await stage.harness.press(at: start, dragTo: end)
        try await waitUntil("the nine keyframes", limit: .seconds(15)) { stage.picked == 9 }
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(250)
        #expect(stage.picked == 9)
        #expect(stage.lanes.scrollX > 0)
    }

    /// The designers show an effect's lanes in their cards, where a lasso
    /// was once taken for the window's behind the card, and picked nothing.
    @Test func aLassoPicksInADesignersCard() async throws {
        let stage = try await Stage(transforms: 1, inCard: true)
        defer { stage.close() }
        let first = try #require(stage.centers(at: 1).first), last = try #require(stage.centers(at: 3).first)
        let end = CGPoint(x: last.x + 12, y: last.y + 8)
        try await stage.harness.press(at: CGPoint(x: first.x - 12, y: first.y - 8), dragTo: end)
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(250)
        #expect(stage.picked == 3)
    }

    @Test func aLassoAtTheBottomScrollsTheEffectsOn() async throws {
        let isDown = EdgeAutoScroll.isButtonDown
        EdgeAutoScroll.isButtonDown = { true }
        defer { EdgeAutoScroll.isButtonDown = isDown }
        let stage = try await Stage(transforms: 5)
        let first = try #require(stage.centers(at: 5).first), last = try #require(stage.centers(at: 5).last)
        try #require(last.y > Self.size.height)
        // Beside the keyframes at 5 s, down over those of every effect.
        let start = CGPoint(x: first.x - 12, y: first.y - 8), end = CGPoint(x: first.x + 12, y: Self.size.height - 4)
        try await stage.harness.press(at: start, dragTo: end)
        try await waitUntil("the five effects' keyframes", limit: .seconds(15)) { stage.picked == 5 }
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(250)
        #expect(stage.picked == 5)
    }
}
}
