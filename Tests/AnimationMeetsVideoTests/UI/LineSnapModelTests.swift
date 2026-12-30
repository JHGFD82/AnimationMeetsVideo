import CoreGraphics
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Snap Mask to Lines as it runs on footage (docs/mask-designer.md,
/// "Snapping a mask to lines").
@MainActor @Suite struct LineSnapModelTests {
    private final class Held { var project: EditingProject; init(_ project: EditingProject) { self.project = project } }

    /// A path roughly round the figure, in the frame's middle's terms.
    private func rough(_ index: Int = 0, off: Double = 6) -> FreePath {
        let middle = CGPoint(x: InkFigure.width / 2, y: InkFigure.height / 2)
        return FreePath(vertices: InkFigure.drag(InkFigure.outline(center: InkFixture.centers[index]), off: off).map {
            .init(CGPoint(x: $0.x - middle.x, y: $0.y - middle.y))
        }, closed: true)
    }

    /// Off the main actor: comparing mattes in a debug build holds it long
    /// enough to spoil the playback tests beside it (F247).
    private nonisolated func overlap(_ project: EditingProject, _ mask: UUID, clip: UUID, at time: CMTime = .zero, _ index: Int = 0) async throws -> Double {
        let moment = try #require(LineSnapTool.moments(of: mask, ofClip: clip, in: project.rootTimelineID, of: project, at: time, everyKeyframe: false).first)
        return InkFigure.matte(moment.outline(in: .clip)).overlap(with: InkFigure.matte(InkFigure.outline(center: InkFixture.centers[index])))
    }

    private func run(_ held: Held, _ job: LineSnapModel.Job, _ settings: LineSnapModel.Settings = .init(), meanwhile: () -> Void = {}) async -> (note: RefusalNotice.Note?, edits: Int) {
        let model = LineSnapModel(), notice = RefusalNotice()
        var edits = 0
        model.snap(
            job, in: Binding(get: { held.project }, set: { held.project = $0 }), copies: nil, settings: settings, notice: notice
        ) { edits += 1 }
        #expect(model.isWorking)
        meanwhile()
        await model.settle()
        #expect(!model.isWorking)
        return (notice.note, edits)
    }

    private func masked(_ fixture: InkFixture, _ path: FreePath) throws -> (project: EditingProject, mask: UUID) {
        var project = fixture.project
        let made = project.addEffect(.pathMask, toClip: fixture.clipID, in: fixture.timelineID)
        let mask = try #require(made)
        project.editEffect(mask, ofClip: fixture.clipID, in: fixture.timelineID) { $0.changeControl(.path) { $0.setPath(path, at: .zero) } }
        return (project, mask)
    }

    @Test func aMaskIsSnappedToItsClipsLinesInOneStep() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let (project, mask) = try masked(fixture, rough())
        let held = Held(project)
        let done = await run(held, .init(effectID: mask, clipID: fixture.clipID, timelineID: fixture.timelineID, time: .zero))
        #expect(done.edits == 1)
        #expect(done.note?.isDone == true)
        #expect(done.note?.message.contains("this clip") == true)
        #expect(try await overlap(held.project, mask, clip: fixture.clipID) > 0.96)
    }

    /// As over a photo replaced: the clip has no lines, and the figure drawn
    /// on the layer below is what shows round it.
    @Test func linesOfTheLayerBelowAreFound() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var project = fixture.project
        let id = fixture.timelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let clip = try #require(added).clipID
        let made = project.addEffect(.pathMask, toClip: clip, in: id)
        let mask = try #require(made), path = rough()
        project.editEffect(mask, ofClip: clip, in: id) { effect in
            effect.changeControl(.path) { $0.setPath(path, at: .zero) }
            effect.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue }
        }
        #expect(MaskPicture(under: clip, in: id, of: project) != nil)
        #expect(MaskPicture(under: fixture.clipID, in: id, of: project) == nil)
        let held = Held(project), job = LineSnapModel.Job(effectID: mask, clipID: clip, timelineID: id, time: .zero)
        let done = await run(held, job)
        #expect(done.note?.message.contains("the layers below") == true)
        #expect(try await overlap(held.project, mask, clip: clip) > 0.96)

        // Nothing is below the figure's own.
        let bottom = try masked(fixture, rough())
        let alone = await run(Held(bottom.project), .init(effectID: bottom.mask, clipID: fixture.clipID, timelineID: id, time: .zero), .init(source: .below))
        #expect(alone.edits == 0)
        #expect(alone.note?.isDone == false)
    }

    /// Three drawings, each with a rough shape of its own.
    @Test func everyKeyframeIsSnappedToItsDrawing() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var (project, mask) = try masked(fixture, rough())
        let paths = (0..<3).map { rough($0) }
        project.editEffect(mask, ofClip: fixture.clipID, in: fixture.timelineID) { effect in
            effect.changeControl(.path) { control in
                control.number.setAnimated(true, at: .zero)
                for (index, path) in paths.enumerated() {
                    control.redrawPath(path, at: CMTime(value: CMTimeValue(index * 3), timescale: 24))
                    TraceTool.hold(&control, at: CMTime(value: CMTimeValue(index * 3), timescale: 24))
                }
            }
        }
        let held = Held(project)
        let done = await run(held, .init(effectID: mask, clipID: fixture.clipID, timelineID: fixture.timelineID, time: .zero, extent: .everyKeyframe))
        #expect(done.edits == 1)
        #expect(done.note?.message.contains("3 of 3 keyframes") == true)
        for index in 0..<3 {
            #expect(try await overlap(held.project, mask, clip: fixture.clipID, at: CMTime(value: CMTimeValue(index * 3), timescale: 24), index) > 0.95)
        }
    }

    /// Drawn on while it works, the mask is left as it was drawn.
    @Test func aMaskChangedMeanwhileIsLeftAlone() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let (project, mask) = try masked(fixture, rough())
        let held = Held(project), other = rough(off: 2)
        let done = await run(held, .init(effectID: mask, clipID: fixture.clipID, timelineID: fixture.timelineID, time: .zero)) {
            held.project.editEffect(mask, ofClip: fixture.clipID, in: fixture.timelineID) { $0.changeControl(.path) { $0.setPath(other, at: .zero) } }
        }
        #expect(done.edits == 0)
        #expect(done.note?.message.contains("changed") == true)
    }
}
