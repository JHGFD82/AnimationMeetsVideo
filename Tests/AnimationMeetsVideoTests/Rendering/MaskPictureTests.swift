import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The picture a trace follows, read from a movie (docs/mask-designer.md).
@Suite struct MaskPictureTests {
    private let frame = CMTime(value: 1, timescale: 24)

    @Test func showsWhatReachesTheMaskAndNotTheMaskItself() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        // A mask that hides everything but a corner.
        let aim = try TraceTool.aim(in: fixture.project, fixture.setting()).get()
        let corner = FreePath(vertices: [CGPoint(x: 0, y: 0), CGPoint(x: 9, y: 0), CGPoint(x: 0, y: 9)].map { .init($0) }, closed: true)
        let masked = TraceTool.project(of: aim, tracing: corner, timelineID: fixture.timelineID)
        let source = try #require(MaskPicture(before: aim.target.effectID, ofClip: fixture.clipID, in: fixture.timelineID, of: masked))
        let picture = try #require(await source.image(at: .zero))
        #expect(picture.width == InkFigure.width)
        #expect(picture.height == InkFigure.height)
        func green(_ x: Int, _ y: Int) -> Int { Int(picture.pixels[(y * picture.width + x) * 4 + 1]) }
        // The background, then the figure, neither masked.
        #expect(green(600, 60) > 150)
        #expect(abs(green(300, 240) - 178) < 25)
        // Editing the mask doesn't make another picture of it.
        let before = MaskPicture(before: aim.target.effectID, ofClip: fixture.clipID, in: fixture.timelineID, of: aim.project)
        #expect(before?.key == source.key)
    }

    /// A part is drawn on what reaches the whole mask, not on what the
    /// parts before it left.
    @Test func aPartSeesWhatReachesItsCombinedMask() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var project = fixture.project
        let made = project.addEffect(.combinedMask, toClip: fixture.clipID, in: fixture.timelineID)
        let mask = try #require(made)
        let first = project.addMaskPart(.pathMask, to: mask, ofClip: fixture.clipID, in: fixture.timelineID)
        let second = project.addMaskPart(.pathMask, to: mask, ofClip: fixture.clipID, in: fixture.timelineID)
        _ = try #require(first)
        let cut = MaskPicture.cut(project, before: try #require(second), ofClip: fixture.clipID, in: fixture.timelineID)
        let clip = cut?.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip
        let reaching = fixture.project.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip.effects.map(\.id)
        #expect(clip?.effects.map(\.id) == reaching)
        // So does the mask itself, whose parts aren't what it is given.
        let whole = MaskPicture.cut(project, before: mask, ofClip: fixture.clipID, in: fixture.timelineID)
        #expect(whole?.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip.effects.map(\.id) == reaching)
        let including = MaskPicture.cut(project, before: mask, includingIt: true, ofClip: fixture.clipID, in: fixture.timelineID)
        let kept = including?.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip.effects.map(\.id)
        #expect(kept == project.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip.effects.map(\.id))
    }

    @Test func theNextDrawingIsFoundPastTheFramesThatRepeat() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let aim = try TraceTool.aim(in: fixture.project, fixture.setting()).get()
        let source = try #require(MaskPicture(before: aim.target.effectID, ofClip: fixture.clipID, in: fixture.timelineID, of: aim.project))
        let end = CMTime(value: 9, timescale: 24)
        let next = try #require(await source.nextDrawing(after: .zero, frame: frame, before: end))
        #expect(next.time == CMTime(value: 3, timescale: 24))
        let last = await source.nextDrawing(after: CMTime(value: 6, timescale: 24), frame: frame, before: end)
        #expect(last == nil)
    }

    @Test func aDrawingIsFoundBackFromAnyOfItsFrames() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let aim = try TraceTool.aim(in: fixture.project, fixture.setting()).get()
        let source = try #require(MaskPicture(before: aim.target.effectID, ofClip: fixture.clipID, in: fixture.timelineID, of: aim.project))
        func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }
        for (at, start) in [(0, 0), (2, 0), (3, 3), (5, 3), (8, 6)] as [(Int64, Int64)] {
            let found = await source.drawingStart(at: time(at), frame: frame, from: .zero)
            #expect(found == time(start))
        }
        let before = await source.previousDrawing(before: time(7), frame: frame, from: .zero)
        #expect(before == time(3))
        let none = await source.previousDrawing(before: time(2), frame: frame, from: .zero)
        #expect(none == nil)
    }

    /// The first drawing's outline as a path, made off the main actor, which
    /// the playback tests beside it need (F247).
    private nonisolated func outlined(grownBy growth: Int = 0) async -> FreePath? {
        let matte = InkFigure.matte(InkFigure.outline(center: InkFixture.centers[0]))
        return OutlineFitting.path(around: growth > 0 ? matte.grown(by: growth) : matte)
    }

    /// From an outline on the lines on to the next drawing, as the viewer
    /// runs it.
    @MainActor @Test func aTraceIsCarriedToTheNextDrawing() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let model = TraceModel(), id = fixture.timelineID
        let aim = try TraceTool.aim(in: fixture.project, fixture.setting()).get()
        let path = try #require(await outlined(grownBy: 1))

        let project = TraceTool.project(of: aim, tracing: path, timelineID: id)
        let on = try TraceTool.aim(in: project, fixture.setting(effect: aim.target.effectID)).get()
        var found: CMTime?
        model.carry(
            try #require(on.outline), aim: on, timelineID: id, at: .zero, frame: frame, before: CMTime(value: 9, timescale: 24), reach: 14,
            onFound: { found = $0 }, onNothing: { Issue.record("\($0)") }
        )
        await model.settle()
        #expect(found == CMTime(value: 3, timescale: 24))
        let proposal = try #require(model.proposal)
        #expect(proposal.isSure)
        #expect(proposal.time == CMTime(value: 3, timescale: 24))
        let there = InkFigure.matte(InkFigure.outline(center: InkFixture.centers[1]))
        #expect(InkFigure.matte(proposal.outline).overlap(with: there) > 0.95)
    }

    /// What is found after it was dropped is let go.
    @MainActor @Test func whatIsFoundAfterADropIsLetGo() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let model = TraceModel(), id = fixture.timelineID
        let aim = try TraceTool.aim(in: fixture.project, fixture.setting()).get()
        let path = try #require(await outlined())
        let on = try TraceTool.aim(in: TraceTool.project(of: aim, tracing: path, timelineID: id), fixture.setting(effect: aim.target.effectID)).get()
        model.carry(
            path, aim: on, timelineID: id, at: .zero, frame: frame, before: CMTime(value: 9, timescale: 24), reach: 14,
            onFound: { _ in Issue.record("dropped") }, onNothing: { Issue.record("\($0)") }
        )
        model.drop()
        await model.settle()
        #expect(model.proposal == nil)
        #expect(!model.isWorking)
    }
}
