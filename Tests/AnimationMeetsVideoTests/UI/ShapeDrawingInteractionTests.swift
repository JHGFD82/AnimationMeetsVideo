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
}
}
