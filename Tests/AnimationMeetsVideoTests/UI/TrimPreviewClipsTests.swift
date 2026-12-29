import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which frames of a clip the trim preview shows.
@MainActor
@Suite struct TrimPreviewClipsTests {
    private func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    private func clips(_ project: EditingProject) throws -> TrimPreviewClips {
        TrimPreviewClips(project: project, timeline: try #require(project.timeline(id: project.rootTimelineID))) { id in
            TimelinePreview(timelineID: id, project: project)
        }
    }

    private func imported(_ change: (inout TimelineClip) -> Void) -> (project: EditingProject, clip: TimelineClip?) {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        _ = project.importClip(
            MediaClip(
                name: "Clip", kind: .video, url: URL(filePath: "/none/clip.mov"), duration: time(48),
                frameRate: 24, colorSpace: .rec709, codecName: "Stub"
            ),
            intoTimeline: main
        )
        guard let id = project.timeline(id: main)?.layers.flatMap(\.clips).first?.id else { return (project, nil) }
        project.editClip(id, in: main, change)
        return (project, project.clipAndLayer(id, in: main)?.clip)
    }

    @Test func aClipShowsTheFramesItsTrimEndsOn() throws {
        let made = imported { $0.trimStart = time(6); $0.trimEnd = time(18) }
        let clip = try #require(made.clip)
        let ends = try #require(try clips(made.project).ends(of: clip))
        #expect(ends.first.label == time(6) && ends.last.label == time(17))
        // Backwards, it starts on the last of them.
        var backwards = clip
        backwards.time.speed.value = -100
        let turned = try #require(try clips(made.project).ends(of: backwards))
        #expect(turned.first.label == time(17) && turned.last.label == time(6))
    }

    @Test func aClipWithNoFootageHasNoFrames() throws {
        var project = EditingProject.empty
        let made = project.addShapeLayer(.star, to: project.rootTimelineID)
        let id = try #require(made).clipID
        let clip = try #require(project.clipAndLayer(id, in: project.rootTimelineID)).clip
        #expect(try clips(project).ends(of: clip).map { _ in true } == nil)
        // And the preview goes away rather than keeping another's.
        let model = TrimPreviewModel()
        model.show(try clips(project).ownEnds())
        #expect(model.isActive)
        model.show(try clips(project).ends(of: clip))
        #expect(!model.isActive)
    }

    @Test func aTimelinesOwnEndsAreItsFirstAndLastFrames() throws {
        #expect(try clips(.empty).ownEnds().map { _ in true } == nil)
        var project = EditingProject.empty
        project.addShapeLayer(.star, to: project.rootTimelineID)
        let timeline = try #require(project.timeline(id: project.rootTimelineID))
        let ends = try #require(try clips(project).ownEnds())
        #expect(ends.first.time == .zero)
        #expect(ends.last.time == CMTimeSubtract(timeline.duration, timeline.frameDuration))
        #expect(ends.last.labelFrameRate == timeline.frameRate)
    }
}
