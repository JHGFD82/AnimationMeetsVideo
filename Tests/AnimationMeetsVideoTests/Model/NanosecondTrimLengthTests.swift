import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// Retimed clips whose trims were saved on a nanosecond timescale (left
/// by Double arithmetic in older builds) could not be given a whole number
/// of frames: the exact source length at 50% of 13 frames at 23.976 is
/// 13013/48000 s, and adding it to a time in nanoseconds needs a timescale
/// of 3e9, past CMTime's Int32, so CoreMedia rounded it to the nanosecond
/// again and the clip ended 0.67 ns past its frame. A clip dropped on that
/// frame landed inside it, went on to the next frame up, and pushed every
/// clip after it a frame later. The values are a real project's. Lengths
/// are now kept on the 1/240000 s grid (`TimelineClip.onGrid`), so such a
/// clip ends on its frame as saved, and reopening cleans its trims.
@Suite struct NanosecondTrimLengthTests {
    private static let frame = CMTime(value: 1001, timescale: 24000)

    private static func frames(_ count: Int64) -> CMTime {
        CMTime(value: 1001 * count, timescale: 24000)
    }

    /// A 23.976 timeline with the 50% clip ending at frame 432 (but for
    /// its nanosecond trims), one starting at 443 after it, and an
    /// 11-frame clip on another layer to drop between them.
    private static func project() -> (project: EditingProject, slowed: UUID, gapFiller: UUID, bottom: UUID, top: UUID) {
        let footage = MediaClip(
            name: "Footage", kind: .video, url: nil, duration: CMTime(value: 4000, timescale: 1),
            frameRate: 23.976, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        project.timelines[0].frameRate = 23.98

        var slowed = TimelineClip(
            source: .media(footage.id), startOffset: frames(419),
            trimStart: CMTime(value: 179_095_583_333, timescale: 1_000_000_000),
            trimEnd: CMTime(value: 179_366_687_500, timescale: 1_000_000_000)
        )
        slowed.time.speed = AnimatedValue(49.99999999999915)
        var after = TimelineClip(
            source: .media(footage.id), startOffset: frames(443),
            trimStart: CMTime(value: 4_300_296_000, timescale: 24_000_000),
            trimEnd: CMTime(value: 4_305_301_000, timescale: 24_000_000)
        )
        after.time.speed = AnimatedValue(49.99999999999915)
        var filler = TimelineClip(
            source: .media(footage.id), startOffset: frames(300),
            trimStart: CMTime(value: 38_747_709_000, timescale: 216_000_000),
            trimEnd: CMTime(value: 38_816_077_300, timescale: 216_000_000)
        )
        filler.time.speed = AnimatedValue(68.98989898989899)

        let top = TimelineLayer(customName: nil, kind: .video, clips: [filler])
        let bottom = TimelineLayer(customName: nil, kind: .video, clips: [slowed, after])
        project.timelines[0].layers = [top, bottom]
        return (project, slowed.id, filler.id, bottom.id, top.id)
    }

    @Test func reopeningPutsTheSlowedClipsEndOnItsFrame() throws {
        var (project, slowed, _, _, _) = Self.project()
        let before = try #require(project.timelines[0].layers[1].clips.first(id: slowed))
        #expect(CMTimeCompare(before.endOffset, Self.frames(432)) == 0)

        #expect(project.alignClipLengthsToFrames().isEmpty)
        let after = try #require(project.timelines[0].layers[1].clips.first(id: slowed))
        #expect(CMTimeCompare(after.endOffset, Self.frames(432)) == 0)
        // The in point moved by under a nanosecond, onto the source frame
        // it was a rounding of, and nothing else about the clip did.
        #expect(CMTimeCompare(after.trimStart, CMTime(value: 4_298_294, timescale: 24000)) == 0)
        #expect(after.startOffset == before.startOffset)
        #expect(after.time == before.time)

        // Once aligned, it stays aligned.
        var again = project
        #expect(again.alignClipLengthsToFrames().isEmpty)
    }

    /// A length exact in nanoseconds can still end off its frame: 15
    /// frames at 23.976 is 625625000/1e9 s, and that added to a start in
    /// 1/24000 s needs a timescale of 3e9, so the end is rounded.
    @Test func aWholeFrameLengthEndsExactlyOnItsFrame() {
        var (project, _, _, _, _) = Self.project()
        var clip = TimelineClip(
            source: project.timelines[0].layers[1].clips[0].source, startOffset: Self.frames(463),
            trimStart: CMTime(value: 184_435_739_584, timescale: 1_000_000_000),
            trimEnd: CMTime(value: 185_350_125_001, timescale: 1_000_000_000)
        )
        clip.time.speed = AnimatedValue(146.42857142856965)
        project.timelines[0].layers[1].clips.append(clip)
        let covered = project.coveringWholeFrames(clip, in: project.timelines[0])
        #expect(CMTimeCompare(covered.placedDuration, Self.frames(15)) == 0)
        #expect(CMTimeCompare(covered.endOffset, Self.frames(478)) == 0)
    }

    @Test func aClipFittingTheGapDropsIntoItWithoutPushing() throws {
        var (project, _, filler, bottom, top) = Self.project()
        project.alignClipLengthsToFrames()
        let tl = project.rootTimelineID
        let fillerClip = try #require(project.timelines[0].layers[0].clips.first(id: filler))
        #expect(CMTimeCompare(fillerClip.placedDuration, Self.frames(11)) == 0)

        let move = try #require(project.resolvedMove(ofMoving: filler, in: tl, layer: top, onto: bottom, to: Self.frames(432)))
        #expect(CMTimeCompare(move.start, Self.frames(432)) == 0)
        #expect(move.push == .zero)
    }
}
