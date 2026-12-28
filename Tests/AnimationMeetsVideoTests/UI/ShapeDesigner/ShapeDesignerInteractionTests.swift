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
        var showsSettings = false

        var body: some View {
            // In an overlay, as the editor has the card.
            Color.clear.overlay {
                ShapeDesigner(hud: rig.hud, key: rig.key, effects: rig.effects, canvas: rig.canvas, playhead: rig.playhead) { shown in
                    if showsSettings {
                        EffectsPanel(
                            project: Binding(get: { rig.state.value }, set: { rig.state.value = $0 }), timelineID: rig.key.timelineID, selection: rig.selection,
                            playhead: rig.playhead, state: rig.effects, onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown, controlWidth: 400
                        )
                    } else {
                        // Their room, so the list is at the left as it is beside them.
                        Color.clear
                    }
                }
            }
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

    /// The bar over the list: the clip's time is in the settings.
    private static let bar = 37.0

    /// The rows are under the bar, 4 down, 32 high, front to back.
    private func row(_ index: Int) -> CGPoint { CGPoint(x: 90, y: Self.bar + 4 + 16 + 32 * Double(index)) }

    @Test func rowsArePickedTogetherAndGoneThroughWithTheArrows() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.click(at: row(1))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        try await harness.click(at: row(0), flags: .command)
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front] && rig.effects.selectedEffectID == rig.front)
        // Down, to the one behind, and Option-Up brings it forward.
        harness.key(code: 125, characters: "\u{F701}")
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        harness.key(code: 126, characters: "\u{F700}", flags: .option)
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.front, rig.back])
        // Delete removes the one picked, and the other is picked.
        harness.key(code: 51, characters: "\u{7f}")
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.front])
        #expect(rig.effects.selectedEffectID == rig.front)
    }

    /// A click under the rows picks none, and an edit from elsewhere leaves
    /// it so; the arrows go on from the list's end.
    @Test func aClickUnderTheRowsPicksNone() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.click(at: CGPoint(x: 90, y: row(5).y), flags: .command)
        try await harness.settle(200)
        #expect(rig.picks == [rig.front])
        try await harness.click(at: CGPoint(x: 90, y: row(5).y))
        try await harness.settle(200)
        #expect(rig.picks.isEmpty && rig.effects.selectedEffectID == nil)
        // The rows are where they were: the timeline, which stood over
        // everything with nothing picked, stays to the right of them.
        try await harness.click(at: row(1))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back])
        try await harness.click(at: CGPoint(x: 90, y: row(5).y))
        try await harness.settle(200)
        #expect(rig.picks.isEmpty)
        rig.hud.onEdit { $0.removeEffect(rig.back, fromClip: rig.key.clipID, in: rig.key.timelineID) }
        try await harness.settle(200)
        #expect(rig.picks.isEmpty && rig.effects.selectedEffectID == nil)
        harness.key(code: 125, characters: "\u{F701}")
        try await harness.settle(200)
        #expect(rig.picks == [rig.front])
    }

    /// The keys act on the shapes whichever part was clicked last:
    /// Illustrator's for the order, and the Edit menu's.
    @Test func theKeysArrangeCopyAndDelete() async throws {
        let rig = try Rig()
        rig.canvas.shapePicks.click(rig.back)
        rig.effects.select(effect: rig.back)
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        harness.key(code: 30, characters: "]", flags: .command)
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.front, rig.back])
        harness.key(code: 33, characters: "{", flags: [.command, .shift])
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.back, rig.front])
        // Command-D puts a copy in front of it, and picks the copy.
        harness.key(code: 2, characters: "d", flags: .command)
        try await harness.settle(200)
        #expect(rig.stack.count == 3 && rig.stack.first?.id == rig.back && rig.stack.last?.id == rig.front)
        #expect(rig.picks == [rig.stack[1].id])
        harness.key(code: 51, characters: "\u{7f}")
        try await harness.settle(200)
        #expect(rig.stack.map(\.id) == [rig.back, rig.front])
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front])
        harness.key(code: 8, characters: "c", flags: .command)
        harness.key(code: 9, characters: "v", flags: .command)
        try await harness.settle(200)
        #expect(rig.stack.count == 4 && rig.picks == Set(rig.stack.suffix(2).map(\.id)))
    }

    /// Dragging the front row under the other puts it behind.
    @Test func rowsAreDraggedToReorder() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.press(at: row(0), dragTo: CGPoint(x: 90, y: row(1).y + 14))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 90, y: row(1).y + 14))
        try await harness.settle(300)
        #expect(rig.stack.map(\.id) == [rig.front, rig.back])
        #expect(rig.picks == [rig.front])
    }

    /// A double-click on a row takes a new name for it.
    @Test func aDoubleClickRenames() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.doubleClick(at: row(1))
        #expect(rig.picks == [rig.back])
        try await waitUntil("the name to be typed in") { harness.window.firstResponder is NSText }
    }

    /// The pointer's place in the list, and the line it is nearest.
    @Test func dragsGoToTheNearestLine() {
        #expect(ShapeList.line(at: -20, count: 3) == 0)
        #expect(ShapeList.line(at: 15, count: 3) == 0)
        #expect(ShapeList.line(at: 17, count: 3) == 1)
        #expect(ShapeList.line(at: 500, count: 3) == 3)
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
        // Beside them, a Shift-click leaves them picked and a click none;
        // the next on a shape picks it again.
        try await harness.click(at: place(-500, 0), flags: .shift)
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front])
        try await harness.click(at: place(-500, 0))
        try await harness.settle(200)
        #expect(rig.picks.isEmpty && rig.effects.selectedEffectID == nil)
        try await harness.click(at: place(-110, -120))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back] && rig.effects.selectedEffectID == rig.back)
        #expect(rig.stack.allSatisfy { $0.combining == .separate })
    }

    /// The Fill's color well, in the settings the designer shows, is in the
    /// card at its usual height, and a click on it opens the color panel;
    /// and so for a gradient's picked stop.
    @Test(arguments: [false, true]) func theColorWellsOpenTheColorPanel(ofGradient: Bool) async throws {
        defer { NSColorPanel.shared.close() }
        NSColorPanel.shared.close()
        let rig = try Rig()
        rig.state.value.editEffect(rig.front, ofClip: rig.key.clipID, in: rig.key.timelineID) { $0.changeControl(.fill) { $0.setPaint(ofGradient ? .linear : nil) } }
        rig.hud.update(project: rig.state.value)
        let height = EffectDesignerKind.shape.defaultHeight - DraftCard.gripHeight
        let harness = EventHarness(Card(rig: rig, showsSettings: true), size: CGSize(width: 1300, height: height), hearsScrolledTaps: true)
        try await harness.settle(600)
        harness.keepPicture("shape-designer-wells-\(ofGradient ? "gradient" : "color")")
        let content = try #require(harness.window.contentView)
        func wells(in view: NSView) -> [NSColorWell] { (view as? NSColorWell).map { [$0] } ?? view.subviews.flatMap(wells) }
        let places = wells(in: content).map { $0.convert($0.bounds, to: content) }.sorted { $0.minY < $1.minY }
        let well = try #require(places.first)
        #expect(content.bounds.contains(well), "\(places)")
        try await harness.click(at: CGPoint(x: well.midX, y: content.isFlipped ? well.midY : content.bounds.height - well.midY))
        try await harness.settle(300)
        #expect(NSColorPanel.shared.isVisible)
    }

    /// Command-G makes the shapes picked a group, whose row picks them all,
    /// and Shift-Command-G undoes it.
    @Test func shapesAreGroupedFromTheKeyboard() async throws {
        let rig = try Rig()
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.click(at: row(1))
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(200)
        harness.key(code: 5, characters: "g", flags: .command)
        try await harness.settle(200)
        #expect(rig.stack.map { $0.shapeGroup?.name } == ["Group 1", "Group 1"])
        harness.keepPicture("shape-designer-grouped")
        // The group's row is over theirs.
        try await harness.click(at: row(1))
        try await harness.settle(200)
        #expect(rig.picks == [rig.front])
        try await harness.click(at: CGPoint(x: 120, y: row(0).y))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front])
        // Down goes on to the shapes in it.
        harness.key(code: 125, characters: "\u{F701}")
        try await harness.settle(200)
        #expect(rig.picks == [rig.front])
        // Folded, they have no rows.
        try await harness.click(at: CGPoint(x: 18, y: row(0).y))
        try await harness.settle(300)
        try await harness.click(at: CGPoint(x: 120, y: row(0).y))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front])
        harness.key(code: 5, characters: "g", flags: [.command, .shift])
        try await harness.settle(200)
        #expect(rig.stack.allSatisfy { $0.shapeGroup == nil })
    }

    /// A shape dragged under a group's row goes into it.
    @Test func aRowIsDraggedIntoAGroup() async throws {
        let rig = try Rig()
        let extra = Effect(kind: .ellipse)
        rig.state.value.editClip(rig.key.clipID, in: rig.key.timelineID) { clip in
            clip.effects.append(extra)
            clip.effects.groupShapes([rig.back, rig.front])
        }
        rig.hud.update(project: rig.state.value)
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        try await harness.press(at: row(0), dragTo: CGPoint(x: 90, y: row(1).y + 14))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 90, y: row(1).y + 14))
        try await harness.settle(300)
        #expect(rig.stack.map(\.id) == [rig.back, rig.front, extra.id])
        #expect(rig.stack.allSatisfy { $0.shapeGroup?.name == "Group 1" })
    }

    /// On the picture, a click on a shape of a group picks all of it, a
    /// second one it alone, and the Position handle moves all picked.
    @Test func aGroupIsPickedAndMovedOnThePicture() async throws {
        let rig = try Rig()
        rig.state.value.editClip(rig.key.clipID, in: rig.key.timelineID) { $0.effects.groupShapes([rig.back, rig.front]) }
        let harness = EventHarness(Picture(rig: rig), size: Self.well)
        try await harness.settle(300)
        let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
        func place(_ x: Double, _ y: Double) -> CGPoint {
            mapping.toView(CGPoint(x: rig.frameSize.width / 2 + x, y: rig.frameSize.height / 2 + y))
        }
        try await harness.click(at: place(310, 120))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back, rig.front] && rig.effects.selectedEffectID == rig.front)
        try await harness.press(at: place(200, 0), dragTo: place(290, 70))
        harness.mouse(.leftMouseUp, at: place(290, 70))
        try await harness.settle(300)
        func at(_ id: UUID) -> [Double] { rig.stack.first { $0.id == id }?.control(.shapePosition)?.values(at: .zero) ?? [] }
        #expect(at(rig.front) != [200, 0])
        #expect(at(rig.front)[0] - at(rig.back)[0] == 200 && at(rig.front)[1] == at(rig.back)[1])
        try await harness.click(at: place(at(rig.back)[0] - 110, at(rig.back)[1] - 120))
        try await harness.settle(200)
        #expect(rig.picks == [rig.back])
    }

    /// The Combine buttons, after the tools: Subtract is the second.
    private static let subtract = CGPoint(x: 541, y: 19)

    /// The buttons act on the shapes picked, and what they make is picked.
    @Test func theButtonsCombineAndMerge() async throws {
        let rig = try Rig()
        rig.canvas.shapePicks.selectAll(in: [rig.back, rig.front])
        let harness = EventHarness(Card(rig: rig), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        harness.keepPicture("shape-designer-bar")
        try await harness.click(at: Self.subtract)
        try await harness.settle(300)
        #expect(rig.stack.map(\.combining) == [.separate, .subtract])
        #expect(rig.picks == [rig.back, rig.front])
    }
}
}
