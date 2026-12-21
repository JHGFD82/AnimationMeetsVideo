import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where a trace goes and what it does to the mask there
/// (docs/mask-designer.md, "Tracing an outline").
@Suite struct TraceToolTests {
    private let square = FreePath(
        vertices: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 200, y: 200), CGPoint(x: 100, y: 200)].map { .init($0) }, closed: true
    )

    private func timeline() throws -> (project: EditingProject, setting: PenTool.Setting, clipID: UUID) {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let shape = try #require(added)
        let selection = TimelineSelection(timelineID: id, layerID: shape.layerID, timelineClipID: shape.clipID)
        return (project, PenTool.Setting(timelineID: id, time: .zero, selection: selection), shape.clipID)
    }

    private func path(_ project: EditingProject, _ clipID: UUID, at time: CMTime = .zero) -> FreePath? {
        let clip = project.clipAndLayer(clipID, in: project.rootTimelineID)?.clip
        return clip?.effects.first { $0.kind == .pathMask }?.control(.path)?.freePath(at: time)
    }

    @Test func aTraceMakesAMaskOnTheSelectedClip() throws {
        let (project, setting, clipID) = try timeline()
        let aim = try TraceTool.aim(in: project, setting).get()
        #expect(aim.made?.clipID == clipID)
        let edited = TraceTool.project(of: aim, tracing: square, timelineID: setting.timelineID)
        let made = try #require(path(edited, clipID))
        #expect(made.closed)
        // Kept from the middle of the frame.
        #expect(made.vertices[0].point == CGPoint(x: 100 - aim.center.x, y: 100 - aim.center.y))
    }

    @Test func aTraceReplacesTheMaskPicked() throws {
        let (project, start, clipID) = try timeline()
        var setting = start
        let first = try TraceTool.project(of: TraceTool.aim(in: project, setting).get(), tracing: square, timelineID: setting.timelineID)
        let mask = first.clipAndLayer(clipID, in: setting.timelineID)?.clip.effects.first { $0.kind == .pathMask }
        setting.selectedEffectID = try #require(mask).id
        let aim = try TraceTool.aim(in: first, setting).get()
        #expect(aim.made == nil)
        #expect(aim.outline == square)
        let moved = TraceTool.moved(square, by: CGVector(dx: 5, dy: 0))
        let second = TraceTool.project(of: aim, tracing: moved, timelineID: setting.timelineID)
        let clip = second.clipAndLayer(clipID, in: setting.timelineID)?.clip
        #expect(clip?.effects.count { $0.kind == .pathMask } == 1)
        #expect(path(second, clipID)?.vertices[0].point.x == 105 - aim.center.x)
    }

    /// With a Combined Mask picked a trace is a new part of it, and with a
    /// part picked, one beside it when another is asked for.
    @Test func aTraceIsAPartOfTheCombinedMaskPicked() throws {
        var (project, setting, clipID) = try timeline()
        let id = setting.timelineID
        let made = project.addEffect(.combinedMask, toClip: clipID, in: id)
        let mask = try #require(made)
        project.addEffect(.transform, toClip: clipID, in: id)
        setting.selectedEffectID = mask
        let first = try TraceTool.aim(in: project, setting, adding: .subtract).get()
        let traced = TraceTool.project(of: first, tracing: square, timelineID: id)
        #expect(traced.clipAndLayer(clipID, in: id)?.clip.effect(id: first.target.effectID)?.part == MaskPart(mask: mask, mode: .subtract))
        #expect(traced.clipAndLayer(clipID, in: id)?.clip.stackEffects.last?.kind == .transform)
        setting.selectedEffectID = first.target.effectID
        #expect(try TraceTool.aim(in: traced, setting).get().target == first.target)
        let second = try TraceTool.aim(in: traced, setting, adding: .intersect, adds: true).get()
        let parts = second.project.clipAndLayer(clipID, in: id)?.clip.effects.maskParts(of: mask).map(\.id)
        #expect(parts == [first.target.effectID, second.target.effectID])
    }

    @Test func nothingSelectedOrLockedIsRefused() throws {
        let (project, start, clipID) = try timeline()
        var setting = start
        setting.locked = [clipID]
        #expect(throws: PenTool.Refusal.locked) { try TraceTool.aim(in: project, setting).get() }
        setting = start
        setting.selection = nil
        #expect(throws: PenTool.Refusal.nothingToMask) { try TraceTool.aim(in: project, setting).get() }
    }

    /// The next drawing's outline is a keyframe of its own, and both hold:
    /// one drawing's shape doesn't slide into the next's.
    @Test func theNextDrawingIsAHoldKeyframe() throws {
        let (project, start, clipID) = try timeline()
        var setting = start
        let first = try TraceTool.project(of: TraceTool.aim(in: project, setting).get(), tracing: square, timelineID: setting.timelineID)
        setting.selectedEffectID = first.clipAndLayer(clipID, in: setting.timelineID)?.clip.effects.first { $0.kind == .pathMask }?.id
        let from = try TraceTool.aim(in: first, setting).get().located.sourceTime
        setting.time = CMTime(value: 4, timescale: 24)
        let aim = try TraceTool.aim(in: first, setting).get()
        let moved = TraceTool.moved(square, by: CGVector(dx: 40, dy: 0))
        let edited = TraceTool.project(of: aim, tracing: moved, from: from, timelineID: setting.timelineID)
        let clip = edited.clipAndLayer(clipID, in: setting.timelineID)?.clip
        let control = try #require(clip?.effects.first { $0.kind == .pathMask }?.control(.path))
        #expect(control.number.keyframes.count == 2)
        let holds = control.number.keyframes.map(\.hold)
        #expect(holds == [true, true])
        let between = CMTimeAdd(from, CMTime(value: 2, timescale: 24))
        #expect(control.freePath(at: between).vertices[0].point.x == 100 - aim.center.x)
        #expect(control.freePath(at: aim.located.sourceTime).vertices[0].point.x == 140 - aim.center.x)
    }

    // MARK: Drags

    private let ring = (0..<360).map { CGPoint(x: 100 * cos(Double($0) * .pi / 180), y: 100 * sin(Double($0) * .pi / 180)) }

    @Test func aDragClosesNearItsStartOnceItHasGoneSomewhere() {
        #expect(TraceTool.closes(ring, near: 10))
        #expect(!TraceTool.closes(Array(ring.prefix(300)), near: 10))
        #expect(!TraceTool.closes(Array(ring.prefix(5)), near: 10))
        #expect(!TraceTool.closes([], near: 10))
    }

    /// A drag correcting a stretch replaces that stretch alone, whichever
    /// way it goes and wherever the outline begins.
    @Test(arguments: [false, true]) func aCorrectionReplacesItsStretch(backward: Bool) throws {
        var drag = stride(from: -30, through: 30, by: 5).map { degree in
            let a = Double(degree) * .pi / 180, far = 100 + 30 * cos(a * 3)
            return CGPoint(x: far * cos(a), y: far * sin(a))
        }
        if backward { drag.reverse() }
        let corrected = try #require(TraceTool.correcting(ring, with: drag, near: 12))
        #expect(corrected.contains { abs($0.x - 130) < 0.5 && abs($0.y) < 0.5 })
        #expect(!corrected.contains { abs($0.x - 100) < 0.5 && abs($0.y) < 0.5 })
        // The far side is as it was, and it goes once round.
        #expect(corrected.contains { abs($0.x + 100) < 0.01 })
        #expect(TraceTool.length(of: corrected) < 1.35 * TraceTool.length(of: ring))
        let widest = zip(corrected, corrected.dropFirst()).map { TraceTool.distance($0, $1) }.max() ?? 0
        #expect(widest < 25)
    }

    @Test func aDragElsewhereCorrectsNothing() {
        #expect(TraceTool.correcting(ring, with: [CGPoint(x: 300, y: 300), CGPoint(x: 340, y: 300)], near: 12) == nil)
    }

    @Test func anOpenTraceIsCarriedOnFromWhereTheDragBegins() {
        let line = (0..<10).map { CGPoint(x: Double($0) * 10, y: 0) }
        let from = TraceTool.carryingOn(line, with: [CGPoint(x: 51, y: 1), CGPoint(x: 60, y: 30)], near: 5)
        #expect(from.count == 8)
        let far = TraceTool.carryingOn(line, with: [CGPoint(x: 200, y: 0)], near: 5)
        #expect(far.count == 11)
    }

    @Test func reachStaysInItsRange() {
        #expect(TraceTool.held(.nan) == TraceTool.defaultReach)
        #expect(TraceTool.held(1000) == TraceTool.reaches.upperBound)
        #expect(TraceTool.larger(than: 24) > 24)
        #expect(TraceTool.smaller(than: 6) == 6)
    }
}
