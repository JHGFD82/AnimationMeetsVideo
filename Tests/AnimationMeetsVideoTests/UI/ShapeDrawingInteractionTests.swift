import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Shape tool, and picking a path's points together, in the viewer
/// with real events (see `EventHarness`; run with `UI_EVENTS=1`;
/// docs/shape-designer.md).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ShapeDrawingInteractionTests {
    private typealias Rig = TraceInteractionTests.Rig

    private func drag(
        from: CGPoint, to: CGPoint, _ rig: Rig, _ harness: EventHarness, flags: NSEvent.ModifierFlags = [], release: Bool = true
    ) async throws {
        harness.mouse(.leftMouseDown, at: rig.view(from), flags: flags)
        try await harness.settle()
        for step in 1...6 {
            let t = CGFloat(step) / 6
            harness.mouse(
                .leftMouseDragged, at: rig.view(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), flags: flags
            )
            try await harness.settle(10)
        }
        guard release else { return }
        harness.mouse(.leftMouseUp, at: rig.view(to), flags: flags)
        try await harness.settle(150)
    }

    /// The effect picked, in the clip picked.
    private func picked(_ rig: Rig) -> Effect? {
        guard let selection = rig.selection, let id = rig.effects.selectedEffectID else { return nil }
        return rig.state.value.clipAndLayer(selection.timelineClipID, in: selection.timelineID)?.clip.effect(id: id)
    }

    private func layers(_ rig: Rig) -> Int { rig.state.value.timeline(id: rig.fixture.timelineID)?.layers.count ?? 0 }

    @Test func aDragDrawsAShapeAndTheNextGoesInFrontOfIt() async throws {
        let rig = try await Rig(.shape)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness(), before = layers(rig)
        try await harness.settle(200)
        try await drag(from: CGPoint(x: 63, y: 47), to: CGPoint(x: 211, y: 139), rig, harness)
        let box = try #require(picked(rig))
        #expect(box.kind == .rectangle)
        let size = box.control(.shapeSize)?.values(at: .zero) ?? []
        try #require(size.count == 2)
        #expect(abs(size[0] - 148) <= 8 && abs(size[1] - 92) <= 8, "drawn \(size)")
        #expect(layers(rig) == before + 1)
        #expect(rig.undoManager.undoActionName == "Draw Rectangle")

        rig.canvas.drawnShape = .star
        try await drag(from: CGPoint(x: 263, y: 47), to: CGPoint(x: 341, y: 129), rig, harness)
        #expect(picked(rig)?.kind == .star)
        // In the same clip, which was picked.
        #expect(layers(rig) == before + 1)
        rig.undoManager.undo()
        rig.undoManager.undo()
        try await harness.settle(150)
        #expect(layers(rig) == before)
    }

    @Test func escapeDropsTheDragAndReturnAddsOneInTheMiddle() async throws {
        let rig = try await Rig(.shape)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness(), before = layers(rig)
        try await harness.settle(200)
        try await drag(from: CGPoint(x: 63, y: 47), to: CGPoint(x: 211, y: 139), rig, harness, release: false)
        #expect(rig.canvas.isShapePressed)
        harness.escape()
        try await harness.settle(80)
        harness.mouse(.leftMouseUp, at: rig.view(CGPoint(x: 211, y: 139)))
        try await harness.settle(120)
        #expect(layers(rig) == before && !rig.canvas.isShapePressed)
        harness.key(code: 36, characters: "\r")
        try await waitUntil("a shape in the middle") { self.layers(rig) == before + 1 }
        #expect(picked(rig)?.control(.shapePosition)?.values(at: .zero) == [0, 0])
        #expect(rig.canvas.tool == .arrow)
    }

    /// The arrow, from beside a path: a drag round two of its points picks
    /// them, and one of the corners of their box makes them larger.
    @Test func aDragRoundPointsPicksThemAndTheirBoxScalesThem() async throws {
        let rig = try await Rig(.arrow)
        defer { rig.fixture.cleanUp() }
        let id = rig.fixture.timelineID
        let made = rig.state.value.addShapeLayer(.path, to: id, at: 0, from: .zero)
        let added = try #require(made)
        let effect = try #require(rig.state.value.clipAndLayer(added.clipID, in: id)?.clip.effects.first)
        // From the frame's middle, which is 320 across and 180 down.
        rig.state.value.editEffect(effect.id, ofClip: added.clipID, in: id) {
            $0.changeControl(.path) {
                $0.setPath(FreePath(vertices: [(-100, -60), (0, -60), (0, 20), (-100, 20)].map { .init(CGPoint(x: $0.0, y: $0.1)) }, closed: true), at: .zero)
            }
        }
        rig.selection = TimelineSelection(timelineID: id, layerID: added.layerID, timelineClipID: added.clipID)
        rig.effects.select(effect: effect.id)
        // Steps of their own, before the one to be undone.
        rig.history.projectDidChange(rig.state.value)
        let key = Preferences.viewerHandles, remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        let harness = rig.harness()
        try await harness.settle(300)

        func points() -> [CGPoint] { picked(rig)?.control(.path)?.freePath(at: .zero).vertices.map(\.point) ?? [] }
        try await drag(from: CGPoint(x: 280, y: 90), to: CGPoint(x: 370, y: 230), rig, harness)
        #expect(rig.canvas.pointSelection?.points == [1, 2])
        // The corner below and right of them, a little out from the points.
        let corner = rig.view(CGPoint(x: 320, y: 200))
        try await harness.press(at: CGPoint(x: corner.x + 12, y: corner.y + 12), dragTo: CGPoint(x: corner.x + 12, y: corner.y + 60))
        harness.mouse(.leftMouseUp, at: CGPoint(x: corner.x + 12, y: corner.y + 60))
        try await harness.settle(200)
        let after = points()
        try #require(after.count == 4)
        #expect(after[0] == CGPoint(x: -100, y: -60) && after[3] == CGPoint(x: -100, y: 20) && after[1] == CGPoint(x: 0, y: -60))
        #expect(after[2].x == 0 && after[2].y > 40, "the point is at \(after[2])")
        // One step.
        rig.undoManager.undo()
        try await harness.settle(150)
        #expect(points() == [CGPoint(x: -100, y: -60), CGPoint(x: 0, y: -60), CGPoint(x: 0, y: 20), CGPoint(x: -100, y: 20)])
    }
}
}
