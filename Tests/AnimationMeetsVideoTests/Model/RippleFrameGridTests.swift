import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// Clips after a rippled edit were moved by however much its end moved,
/// frames or not (code-review-notes.md, F163). A retimed clip saved before
/// F140 ended between frames (`2A7D8B01` at frame 477.972, the next clip
/// on 478, 1.17 ms on, past `abutmentTolerance`); an edit that put its end
/// on a frame moved every later clip by the 0.028 frame it moved, off the
/// grid, where each one's first frame showed what was under it. Values are
/// from a real project.
@Suite struct RippleFrameGridTests {
    private static func frames(_ count: Int64) -> CMTime {
        CMTime(value: 1001 * count, timescale: 24000)
    }

    private static func onFrame(_ time: CMTime, of timeline: Timeline) -> Bool {
        CMTimeCompare(timeline.frameAligned(time, .nearest), time) == 0
    }

    /// `2A7D8B01` as saved at 23:20 on 2026-11-28, ending at frame 477.972,
    /// with a clip on 478 and one on 497 after it.
    private static func project() -> (project: EditingProject, retimed: UUID, next: UUID, later: UUID, layer: UUID) {
        let footage = MediaClip(
            name: "Footage", kind: .video, url: nil, duration: CMTime(value: 4000, timescale: 1),
            frameRate: 23.976, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        project.timelines[0].frameRate = 23.98
        var retimed = TimelineClip(
            source: .media(footage.id), startOffset: frames(463),
            trimStart: CMTime(value: 184_435_739_583, timescale: 1_000_000_000),
            trimEnd: CMTime(value: 185_350_125_001, timescale: 1_000_000_000)
        )
        retimed.time.speed = AnimatedValue(146.42857142856965)
        let next = TimelineClip(source: .media(footage.id), startOffset: frames(478), trimStart: .zero, trimEnd: frames(19))
        let later = TimelineClip(source: .media(footage.id), startOffset: frames(497), trimStart: frames(40), trimEnd: frames(53))
        let layer = TimelineLayer(customName: nil, kind: .video, clips: [retimed, next, later])
        project.timelines[0].layers = [layer]
        return (project, retimed.id, next.id, later.id, layer.id)
    }

    @Test func anEditRipplingAnOffGridEndLeavesTheClipsAfterItOnFrames() throws {
        var (project, retimed, next, later, layer) = Self.project()
        let timeline = project.timelines[0]
        let before = try #require(timeline.layers[0].clips.first(id: retimed))
        #expect(!Self.onFrame(before.endOffset, of: timeline))

        // Turning on frame blending puts the clip's length on whole frames.
        project.editTime(ofClip: retimed, in: project.rootTimelineID, layer: layer) { $0.frameBlending = .blend }

        let clips = project.timelines[0].layers[0].clips
        let edited = try #require(clips.first(id: retimed))
        let nextClip = try #require(clips.first(id: next))
        let laterClip = try #require(clips.first(id: later))
        #expect(CMTimeCompare(edited.endOffset, Self.frames(478)) == 0)
        // The clip that met it still does, and the one after keeps its gap.
        #expect(CMTimeCompare(nextClip.startOffset, Self.frames(478)) == 0)
        #expect(CMTimeCompare(laterClip.startOffset, Self.frames(497)) == 0)
    }

    @Test func aClipNotMeetingTheEditedOneKeepsItsGapOnFrames() throws {
        var (project, retimed, next, later, layer) = Self.project()
        // Two frames after the retimed clip's off-grid end, so it doesn't
        // meet it: it moves by as much as the end, to the nearest frame.
        project.timelines[0].layers[0].clips = project.timelines[0].layers[0].clips.map { clip in
            var clip = clip
            if clip.id == next { clip.startOffset = Self.frames(480) }
            if clip.id == later { clip.startOffset = Self.frames(510) }
            return clip
        }
        project.editTime(ofClip: retimed, in: project.rootTimelineID, layer: layer) { $0.frameBlending = .blend }
        let clips = project.timelines[0].layers[0].clips
        #expect(CMTimeCompare(try #require(clips.first(id: next)).startOffset, Self.frames(480)) == 0)
        #expect(CMTimeCompare(try #require(clips.first(id: later)).startOffset, Self.frames(510)) == 0)
    }

    @Test func reopeningPutsClipStartsBackOnTheirFrames() throws {
        var (project, _, next, later, _) = Self.project()
        // Where F163 left them: 1.33 ms past a frame, and a frame written
        // in nanoseconds (frame 1289 less 0.7 ns).
        let late = CMTime(value: 25_401_708_333, timescale: 1_000_000_000) // frame 609.032
        let nanos = CMTime(value: 53_762_041_666, timescale: 1_000_000_000) // frame 1289
        project.timelines[0].layers[0].clips = project.timelines[0].layers[0].clips.map { clip in
            var clip = clip
            if clip.id == next { clip.startOffset = late }
            if clip.id == later { clip.startOffset = nanos }
            return clip
        }
        let moved = project.alignClipStartsToFrames()
        #expect(Set(moved.map(\.clipID)) == [next, later])
        let clips = project.timelines[0].layers[0].clips
        #expect(CMTimeCompare(try #require(clips.first(id: next)).startOffset, Self.frames(609)) == 0)
        #expect(CMTimeCompare(try #require(clips.first(id: later)).startOffset, Self.frames(1289)) == 0)
        #expect(project.alignClipStartsToFrames().isEmpty)
    }
}
