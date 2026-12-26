import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

private func near(_ time: CMTime?, _ value: Double) -> Bool {
    guard let time else { return false }
    return abs(time.seconds - value) < 1e-4
}

/// F165: a transition joins clips at a cut when either or both are
/// retimed, their spare footage measured in timeline time at their speed.
@Suite struct RetimedJointTests {
    /// One 20 s asset. A plays `aTrim` of it at `aSpeed` from 0 s; B plays
    /// `bTrim` at `bSpeed` from where A ends.
    private struct Fixture {
        var project = EditingProject.empty
        var t: UUID
        var layer: UUID
        var a: UUID
        var b: UUID

        init(aSpeed: Double = 50, aTrim: (Double, Double) = (0, 2), bSpeed: Double = 200, bTrim: (Double, Double) = (6, 12)) {
            let timelineID = project.rootTimelineID
            t = timelineID
            let media = MediaClip(
                name: "Clip", kind: .video, url: nil, duration: seconds(20), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            let placed = project.importClip(media, intoTimeline: timelineID)!
            layer = placed.layerID
            a = placed.clipID
            let tIndex = project.timelines.firstIndex { $0.id == timelineID }!
            let lIndex = project.timelines[tIndex].layers.firstIndex { $0.id == placed.layerID }!
            var clipA = project.timelines[tIndex].layers[lIndex].clips[0]
            clipA.trimStart = seconds(aTrim.0)
            clipA.trimEnd = seconds(aTrim.1)
            clipA.time.speed = AnimatedValue(aSpeed)
            var clipB = TimelineClip(
                source: clipA.source, startOffset: clipA.endOffset, trimStart: seconds(bTrim.0), trimEnd: seconds(bTrim.1)
            )
            clipB.time.speed = AnimatedValue(bSpeed)
            b = clipB.id
            project.timelines[tIndex].layers[lIndex].clips = [clipA, clipB]
        }

        var joint: TransitionJoint? { project.joint(at: b, in: t, layer: layer) }
        var clips: [TimelineClip] { project.timeline(id: t)!.layer(id: layer)!.clips }
        var clipA: TimelineClip { clips.first { $0.id == a }! }
        var clipB: TimelineClip { clips.first { $0.id == b }! }
    }

    @Test func aTransitionJoinsRetimedClipsAtTheirCut() throws {
        // A at 50% (0–4 s on the timeline), B at 200% (4–7 s).
        var f = Fixture()
        f.project.setTransition(.crossDissolve, at: .trailing, of: f.a, in: f.t, layer: f.layer)
        #expect(f.clipA.transitionOut == nil)
        let joint = try #require(f.joint)
        #expect(joint.transition.duration == seconds(1))
        #expect(joint.lead == seconds(0.5))
        // 18 s of source after A's out point last 36 s at 50%; 6 s before
        // B's in point last 3 s at 200%.
        #expect(near(joint.spareTail, 36))
        #expect(near(joint.spareHead, 3))
    }

    @Test func oneRetimedClipJoinsAnUnretimedOne() throws {
        var f = Fixture(aSpeed: 100, bSpeed: 200)
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        let joint = try #require(f.joint)
        #expect(near(joint.spareTail, 18))
        #expect(near(joint.spareHead, 3))
    }

    /// Backwards, the footage after a clip's end is before its trim in the
    /// file, and the footage before its start after it.
    @Test func backwardsClipsSpareFootageRunsTheOtherWay() throws {
        // A plays 8 s down to 4 s; B plays 12 s down to 6 s at half speed.
        var f = Fixture(aSpeed: -100, aTrim: (4, 8), bSpeed: -50, bTrim: (6, 12))
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        let joint = try #require(f.joint)
        // Below A's 4 s: 4 s. Above B's 12 s: 8 s at 50%, 16 s.
        #expect(near(joint.spareTail, 4))
        #expect(near(joint.spareHead, 16))
    }

    /// A ramp's footage past its end plays on at the last keyframe's speed.
    @Test func aRampsSpareFootagePlaysAtItsEdgeSpeed() throws {
        var f = Fixture(aSpeed: 100, bSpeed: 100)
        let tIndex = f.project.timelines.firstIndex { $0.id == f.t }!
        let lIndex = f.project.timelines[tIndex].layers.firstIndex { $0.id == f.layer }!
        f.project.timelines[tIndex].layers[lIndex].clips[0].time.speed.setAnimated(true, at: .zero)
        f.project.timelines[tIndex].layers[lIndex].clips[0].time.speed.set(200, at: seconds(2))
        // Ramping, A got shorter; B follows it again.
        f.project.timelines[tIndex].layers[lIndex].clips[1].startOffset = f.clipA.endOffset
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        let joint = try #require(f.joint)
        // 18 s past the out point at 200%.
        #expect(near(joint.spareTail, 9))
    }

    /// Rolling the cut moves each clip's edge through its own speed, so
    /// nothing else on the layer moves.
    @Test func rollingARetimedCutTrimsBySourceAtEachSpeed() throws {
        var f = Fixture()
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        f.project.applyJointEdit(.roll(seconds(1)), at: f.b, in: f.t, layer: f.layer)
        // A second more of A at 50% is half a second of its source; a
        // second less of B at 200% is two of its.
        #expect(near(f.clipA.trimEnd, 2.5))
        #expect(near(f.clipA.endOffset, 5))
        #expect(near(f.clipB.trimStart, 8))
        #expect(near(f.clipB.startOffset, 5))
        #expect(near(f.clipB.endOffset, 7))
        #expect(f.joint != nil)
    }

    /// A slip keeps the source a joint plays at the clip's speed, not the
    /// joint's length in timeline time.
    @Test func slipLimitsCountTheJointsSourceAtTheClipsSpeed() throws {
        var f = Fixture()
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        // Half a second before the cut is a second of B's source at 200%.
        let limitsB = f.project.jointSlipLimits(of: f.clipB, among: f.clips, sourceDuration: seconds(20))
        #expect(near(limitsB.lowest, -5))
        // Half a second after it is a quarter of A's at 50%.
        let limitsA = f.project.jointSlipLimits(of: f.clipA, among: f.clips, sourceDuration: seconds(20))
        #expect(near(limitsA.highest, 17.75))
    }
}
