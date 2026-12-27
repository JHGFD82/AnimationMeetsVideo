import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Shape Designer's list and buttons, and shapes picked on the picture,
/// with real events (see `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ShapeDesignerInteractionTests {
    private static let size = CGSize(width: 1100, height: 340)
    private static let well = CGSize(width: 1032, height: 612)

    /// A clip of two overlapping squares, the front one 100 to the right.
    @MainActor
    private final class Rig {
        let state: ProjectState
        let hud = KeyframeGraphHUDs()
        let key: KeyframeDesignerKey
        let selection: TimelineSelection
        let effects = EffectsPanelState()
        let canvas = ViewerCanvasState()
        let playhead = PlayheadState()
        let playback = PlaybackModel()
        let framing = ViewerFraming()
        let back: UUID, front: UUID
        let frameSize: CGSize

        init() throws {
            var project = EditingProject.empty
            let main = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: main)
            let placed = try #require(added)
            func square(_ x: Double) -> Effect {
                var effect = Effect(kind: .rectangle)
                effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [400, 400])) }
                effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [x, 0])) }
                return effect
            }
            let squares = [square(0), square(200)]
            project.editClip(placed.clipID, in: main) { $0.effects = squares }
            back = squares[0].id
            front = squares[1].id
            key = KeyframeDesignerKey(timelineID: main, clipID: placed.clipID)
            selection = TimelineSelection(timelineID: main, layerID: placed.layerID, timelineClipID: placed.clipID)
            frameSize = try #require(project.timeline(id: main)).frameSize
            state = ProjectState(project)
            hud.update(project: project)
            effects.select(effect: front)
            canvas.shapePicks.click(front)
            hud.onEdit = { [weak self] change in
                guard let self else { return }
                change(&state.value)
                hud.update(project: state.value)
            }
        }

        var stack: [Effect] { state.value.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effects ?? [] }
        var picks: Set<UUID> { canvas.shapePicks.items }
    }

    private struct Card: View {
        let rig: Rig

        var body: some View {
            ShapeDesigner(hud: rig.hud, key: rig.key, effects: rig.effects, canvas: rig.canvas) { _ in Color.clear }
                .environment(rig.state)
        }
    }

    private struct Picture: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ViewerCanvas(
                framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: rig.key.timelineID, selection: rig.selection,
                    effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas, designing: ViewerDesigning(needsHandles: true, picksShapes: true)
                )
            )
            .environment(rig.state)
        }
    }

    /// The bar over the columns, its footer's buttons 12 clear of it, with
    /// the clip's time under it and a groove.
    private static let bar = 49.0 + Double(DesignerTimeStrip.height) + 2

    /// The rows are under the bar, 4 down, 32 high, back to front.
    private func row(_ index: Int) -> CGPoint { CGPoint(x: 90, y: Self.bar + 4 + 16 + 32 * Double(index)) }

    @Test func rowsArePickedTogetherAndGoneThroughWithTheArrows() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.click(at: row(0))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        try await harness.click(at: row(1), flags: .command)
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front] && rig.effects.selectedEffectID == rig.front)
        // Up, to the one behind, and Option-Down brings it forward.
        harness.key(code: 126, characters: "\u{F700}")
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        harness.key(code: 125, characters: "\u{F701}", flags: .option)
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.front, rig.back])
        // Delete removes the one picked, and the other is picked.
        harness.key(code: 51, characters: "\u{7f}")
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.front])
        #expect(rig.effects.selectedEffectID == rig.front)
    }

    /// On the picture, a click picks the shape there and a Shift-click adds
    /// one; a drag still moves.
    @Test func shapesArePickedOnThePicture() async throws {
        let rig = try Rig()
        let harness = EventHarness(Picture(rig: rig), size: Self.well)
        try await harness.settle(300)
        let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
        func place(_ x: Double, _ y: Double) -> CGPoint {
            mapping.toView(CGPoint(x: rig.frameSize.width / 2 + x, y: rig.frameSize.height / 2 + y))
        }
        // Clear of both shapes' middles and edges, where handles are.
        try await harness.click(at: place(-110, -120))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        try await harness.click(at: place(310, 120), flags: .shift)
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front] && rig.effects.selectedEffectID == rig.front)
        // Beside them, nothing changes.
        try await harness.click(at: place(-500, 0))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front])
        #expect(rig.stack.allSatisfy { $0.combining == .separate })
    }

    /// The buttons act on the shapes picked, and what they make is picked.
    @Test func theButtonsCombineAndMerge() async throws {
        let rig = try Rig()
        rig.canvas.shapePicks.selectAll(in: [rig.back, rig.front])
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        // Subtract: the second of the four, 248 wide from 237 on, 14 in, under the title.
        let track = CGPoint(x: 237 + 14 + 220 * 3 / 8, y: Self.bar + 14 + 14 + 6 + 11)
        try await harness.click(at: track)
        try await harness.settle(300)
        #expect(rig.stack.map(\.combining) == [.separate, .subtract])
        #expect(rig.picks == [rig.back, rig.front])
    }
}
}
