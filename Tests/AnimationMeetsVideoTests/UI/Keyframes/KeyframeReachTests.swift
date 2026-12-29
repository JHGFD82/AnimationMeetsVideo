import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// Where a graph shows and sets keyframes outside its clip
/// (docs/keyframing-effects.md, "Past the clip's ends").
@Suite struct KeyframeReachTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A two-second clip at 1 s, reversed if asked, and its axis.
    private func clip(isReversed: Bool = false, at start: Double = 1) throws -> (axis: ParameterTimeAxis, timeline: Timeline) {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: main, duration: seconds(2))
        let id = try #require(added).clipID
        project.editClip(id, in: main) {
            $0.startOffset = seconds(start)
            if isReversed { $0.time.speed = AnimatedValue(-100) }
        }
        let axis = try #require(project.timeAxis(of: ParameterKey(timelineID: main, parameter: .clipVolume(clipID: id))))
        return (axis, try #require(project.timeline(id: main)))
    }

    private func keyframes(_ times: [Double]) -> [Keyframe<ComponentValue>] {
        times.map { Keyframe(time: seconds($0), value: ComponentValue(values: [0])) }
    }

    @Test func theGraphReachesItsKeyframesAndNoFurther() throws {
        let (axis, timeline) = try clip()
        #expect(axis.shownSpan(holding: [], reach: .clip, in: timeline) == axis.shownSpan)
        #expect(axis.shownSpan(holding: keyframes([0.5, 1.5]), reach: .clip, in: timeline) == axis.shownSpan)
        let wide = axis.shownSpan(holding: keyframes([-4, 1]), reach: .clip, in: timeline)
        #expect(wide.lowerBound < -4 && wide.lowerBound > -4.5)
        #expect(wide.upperBound >= axis.shownSpan.upperBound && wide.upperBound < 2.5)
        let free = axis.shownSpan(holding: [], reach: .anywhere, in: timeline)
        #expect(free.lowerBound <= -2 && free.upperBound >= 4)
    }

    @Test func keyframesAreSetOnTheClipOrTheTimelineOrAnywhere() throws {
        let (axis, timeline) = try clip()
        #expect(axis.settable(.clip, in: timeline) == (.zero, seconds(2)))
        // A second of the timeline is before the clip.
        #expect(axis.settable(.timeline, in: timeline) == (seconds(-1), .positiveInfinity))
        #expect(axis.settable(.anywhere, in: timeline) == (.negativeInfinity, .positiveInfinity))
    }

    /// Backwards, a frame shows the source just before its place, so the
    /// clip's frames and the one after are a frame earlier.
    @Test func aReversedClipsEndsAreTheOtherWayRound() throws {
        let (axis, timeline) = try clip(isReversed: true)
        let frame = timeline.frameDuration
        #expect(axis.settable(.clip, in: timeline) == (CMTimeSubtract(.zero, frame), CMTimeSubtract(seconds(2), frame)))
        let onTimeline = axis.settable(.timeline, in: timeline)
        #expect(onTimeline.lower == .negativeInfinity)
        #expect(onTimeline.upper == axis.keyTime(atTimeline: .zero))
    }

    /// Before the timeline's start a keyframe is still on a frame, and says
    /// how far before.
    @Test func timesBeforeTheTimelineKeepTheirPlace() throws {
        let (axis, _) = try clip(at: 0)
        #expect(axis.snapped(-1.01).seconds == -1)
        #expect(seconds(-1.5).signedTimecode(frameRate: 24) == "\u{2212}00:00:01:12")
        #expect(CMTime.zero.signedTimecode(frameRate: 24) == "00:00:00:00")
        #expect(seconds(1.5).signedTimecode(frameRate: 24) == "00:00:01:12")
    }
}
