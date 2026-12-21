import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Marquee and Lasso in the viewer with real events (see `EventHarness`;
/// run with `UI_EVENTS=1`; docs/mask-designer.md, "Drawing on the
/// picture").
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct MaskDrawingInteractionTests {
    private typealias Rig = TraceInteractionTests.Rig

    private func drag(
        _ points: [CGPoint], _ rig: Rig, _ harness: EventHarness, flags: NSEvent.ModifierFlags = [], release: Bool = true
    ) async throws {
        harness.mouse(.leftMouseDown, at: rig.view(points[0]), flags: flags)
        try await harness.settle()
        for point in points.dropFirst() {
            harness.mouse(.leftMouseDragged, at: rig.view(point), flags: flags)
            try await harness.settle(10)
        }
        guard release else { return }
        harness.mouse(.leftMouseUp, at: rig.view(points[points.count - 1]), flags: flags)
        try await harness.settle(150)
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
        (0...6).map { CGPoint(x: a.x + (b.x - a.x) * Double($0) / 6, y: a.y + (b.y - a.y) * Double($0) / 6) }
    }

    private func clip(_ rig: Rig) throws -> TimelineClip {
        try #require(rig.state.value.clipAndLayer(rig.fixture.clipID, in: rig.fixture.timelineID)).clip
    }

    private func size(_ effect: Effect?) -> [Double] {
        effect?.controls.first { $0.kind.savedName == "maskSize" }?.values(at: .zero) ?? []
    }

    @Test func aDragMasksAndShiftAddsAndOptionTakesAway() async throws {
        let rig = try await Rig(.marquee)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness()
        try await harness.settle(200)
        try await drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200)), rig, harness)
        let first = try #require(try clip(rig).effects.last)
        #expect(first.kind.rawValue == "rectangleMask")
        let drawn = size(first)
        #expect(abs(drawn[0] - 200) < 2)
        #expect(abs(drawn[1] - 100) < 2)
        #expect(rig.effects.selectedEffectID == first.id)

        try await drag(line(CGPoint(x: 250, y: 150), CGPoint(x: 400, y: 260)), rig, harness, flags: .shift)
        let mask = try #require(try clip(rig).stackEffects.last)
        #expect(mask.kind == .combinedMask)
        rig.canvas.marquee = .ellipse
        try await drag(line(CGPoint(x: 120, y: 120), CGPoint(x: 160, y: 160)), rig, harness, flags: .option)
        let parts = try clip(rig).effects.maskParts(of: mask.id)
        #expect(parts.map { $0.part?.mode } == [.intersect, .add, .subtract])
        #expect(parts.map(\.kind.rawValue) == ["rectangleMask", "rectangleMask", "ellipseMask"])

        rig.undoManager.undo()
        try await harness.settle(150)
        #expect(try clip(rig).effects.maskParts(of: mask.id).count == 2)
    }

    @Test func aLassoIsAPathRoundWhatWasDragged() async throws {
        let rig = try await Rig(.lasso)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness()
        try await harness.settle(200)
        let round = InkFigure.outline(center: InkFixture.centers[0]).enumerated().compactMap { $0.offset % 6 == 0 ? $0.element : nil }
        try await drag(round, rig, harness)
        let covered = try #require(rig.covered())
        #expect(covered.overlap(with: InkFigure.matte(round)) > 0.96)
    }

    @Test func escapeDropsTheDragThenPutsTheArrowBack() async throws {
        let rig = try await Rig(.marquee)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness()
        try await harness.settle(200)
        let before = try clip(rig).effects
        try await drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200)), rig, harness, release: false)
        harness.escape()
        try await harness.settle(80)
        harness.mouse(.leftMouseUp, at: rig.view(CGPoint(x: 300, y: 200)))
        try await harness.settle(120)
        #expect(try clip(rig).effects == before)
        harness.escape()
        try await harness.settle(80)
        #expect(rig.canvas.tool == .arrow)
    }

    /// Without a drag: Return puts one in the middle.
    @Test func returnAddsOneInTheMiddle() async throws {
        let rig = try await Rig(.marquee)
        defer { rig.fixture.cleanUp() }
        let harness = rig.harness()
        try await harness.settle(200)
        harness.mouse(.leftMouseDown, at: rig.view(CGPoint(x: 50, y: 50)))
        harness.mouse(.leftMouseUp, at: rig.view(CGPoint(x: 50, y: 50)))
        try await harness.settle()
        harness.key(code: 36, characters: "\r")
        try await harness.settle(120)
        #expect(size(try clip(rig).effects.last) == [Double(InkFigure.width) / 2, Double(InkFigure.height) / 2])
    }
}
}
