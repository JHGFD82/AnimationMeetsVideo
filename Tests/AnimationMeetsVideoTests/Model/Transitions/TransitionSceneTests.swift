import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

/// Transitions at a cut keep to the scenes of the clips they join.
@Suite struct TransitionSceneTests {
    /// One asset of 240 frames, its scenes cut at frames 100 and 150. A
    /// plays from frame 50 and B from 100 + `head`, 40 frames each, with
    /// `tail` frames of A's scene after its end.
    private struct Fixture {
        var project = EditingProject.empty
        let t: UUID
        let layer: UUID
        let a: UUID
        let b: UUID

        init(tail: Int64, head: Int64, speed: Double = 100) {
            t = project.rootTimelineID
            let media = MediaClip(
                name: "Episode", kind: .video, url: nil, duration: frames(240), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            let placed = project.importClip(media, intoTimeline: t)!
            layer = placed.layerID
            project.clips[0].sceneEdits.manualCuts = [frames(100), frames(150)]
            let source = ClipSource.media(project.clips[0].id)
            var first = TimelineClip(source: source, startOffset: .zero, trimStart: frames(60 - tail), trimEnd: frames(100 - tail))
            first.time.speed = AnimatedValue(speed)
            let second = TimelineClip(source: source, startOffset: first.endOffset, trimStart: frames(100 + head), trimEnd: frames(140 + head))
            (a, b) = (first.id, second.id)
            let index = project.timelines.firstIndex { $0.id == t }!
            project.timelines[index].layers[0].clips = [first, second]
        }

        var clips: [TimelineClip] { project.timeline(id: t)!.layer(id: layer)!.clips }
        func clip(_ id: UUID) -> TimelineClip { clips.first { $0.id == id }! }

        func landing(_ edge: TransitionEdge = .leading, of id: UUID? = nil) -> TransitionLanding? {
            project.landing(ofTransition: .crossDissolve, at: edge, of: id ?? b, in: t, layer: layer, sceneTracks: [:])
        }

        mutating func drop() -> Bool {
            project.setTransition(.crossDissolve, at: .leading, of: b, in: t, layer: layer, sceneTracks: [:])
        }
    }

    @Test func aTransitionTakesOnlyItsScenesSpareFrames() throws {
        var f = Fixture(tail: 6, head: 4)
        // Shown the same from either side of the cut.
        let fromA = f.landing(.trailing, of: f.a)
        #expect(f.landing() == fromA)
        guard case .placed(let placed)? = f.landing() else {
            Issue.record("It has ten frames to play")
            return
        }
        #expect(placed.range == CMTimeRange(start: CMTimeSubtract(frames(40), frames(4)), duration: frames(10)))
        let dropped = f.drop()
        #expect(dropped)
        #expect(f.clip(f.b).transitionIn == placed.transition)
    }

    @Test func oneSpareFrameIsEnough() {
        for (tail, head) in [(1, 0), (0, 1)] as [(Int64, Int64)] {
            guard case .placed(let placed)? = Fixture(tail: tail, head: head).landing() else {
                Issue.record("It has a frame to play")
                continue
            }
            #expect(placed.range.duration == frames(1))
            #expect(placed.transition.lead == frames(head))
        }
    }

    @Test func withNoSpareFramesItCantGoThere() {
        var f = Fixture(tail: 0, head: 0)
        #expect(f.landing() == .noFootage(cut: frames(40)))
        let dropped = f.drop()
        #expect(!dropped)
        #expect(f.clip(f.b).transitionIn == nil)
    }

    /// A clip rounded up to whole frames ends just past its scene; the
    /// next scene isn't its own for that.
    @Test func aClipRoundedPastItsSceneHasNoFootageAfterIt() {
        var f = Fixture(tail: 0, head: 0)
        f.project.updateClip(f.a, in: f.t, layer: f.layer) { clip in
            let sliver = CMTime(value: 1, timescale: 60)
            clip.trimStart = CMTimeAdd(clip.trimStart, sliver)
            clip.trimEnd = CMTimeAdd(clip.trimEnd, sliver)
        }
        #expect(f.landing() == .noFootage(cut: frames(40)))
    }

    /// At twice the speed, six frames of footage play in three.
    @Test func aRetimedClipsSpareFramesAreCountedAtItsSpeed() {
        guard case .placed(let placed)? = Fixture(tail: 6, head: 0, speed: 200).landing() else {
            Issue.record("It has three frames to play")
            return
        }
        #expect(placed.range.duration.seconds == frames(3).seconds)
    }

    @Test func resizingAndSlippingKeepToTheScenes() throws {
        var f = Fixture(tail: 6, head: 4)
        _ = f.drop()
        f.project.applyJointEdit(.widen(frames(20)), at: f.b, in: f.t, layer: f.layer, sceneTracks: [:])
        #expect(f.clip(f.b).transitionIn?.duration == frames(10))
        f.project.setTransitionDuration(frames(30), at: .leading, of: f.b, in: f.t, layer: f.layer, sceneTracks: [:])
        #expect(f.clip(f.b).transitionIn?.duration == frames(10))
        // The joint plays all the spare footage, so neither can give any up.
        f.project.slipClip(f.a, in: f.t, layer: f.layer, by: frames(3), sceneTracks: [:])
        #expect(f.clip(f.a).trimEnd == frames(94))
        f.project.slipClip(f.b, in: f.t, layer: f.layer, by: frames(-3), sceneTracks: [:])
        #expect(f.clip(f.b).trimStart == frames(104))
        let joint = try #require(f.project.joint(at: f.b, in: f.t, layer: f.layer, sceneTracks: [:]))
        #expect(joint.spareHead == frames(4))
    }

    /// Edits that know nothing of scenes are followed by a check.
    @Test func anEditThatTakesATransitionPastItsScenesIsCorrected() {
        var f = Fixture(tail: 6, head: 4)
        let old = f.project
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        #expect(f.clip(f.b).transitionIn?.duration == frames(24))
        // A cut the edit didn't touch is left alone.
        let untouched = f.project
        let left = f.project.keepTransitionsWithinScenes(after: untouched, sceneTracks: [:])
        #expect(!left)
        let corrected = f.project.keepTransitionsWithinScenes(after: old, sceneTracks: [:])
        #expect(corrected)
        #expect(f.clip(f.b).transitionIn?.duration == frames(10))
        #expect(f.clip(f.b).transitionIn?.lead == frames(4))
        let again = f.project.keepTransitionsWithinScenes(after: old, sceneTracks: [:])
        #expect(!again)
    }

    /// As when a clip with a fade is moved up to another.
    @Test func transitionsWithNoSpareFramesAtACutAreRemoved() {
        var f = Fixture(tail: 0, head: 0)
        let old = f.project
        f.project.updateClip(f.b, in: f.t, layer: f.layer) { $0.transitionIn = ClipTransition(kind: .crossDissolve, duration: frames(12)) }
        f.project.updateClip(f.a, in: f.t, layer: f.layer) { $0.transitionOut = ClipTransition(kind: .crossDissolve, duration: frames(12)) }
        let corrected = f.project.keepTransitionsWithinScenes(after: old, sceneTracks: [:])
        #expect(corrected)
        #expect(f.clip(f.b).transitionIn == nil)
        #expect(f.clip(f.a).transitionOut == nil)
    }

    /// The clip after the cut has none of its own to say one is there.
    @Test func aWayOutAloneAtACutIsRemovedToo() {
        var f = Fixture(tail: 0, head: 0)
        let old = f.project
        f.project.updateClip(f.a, in: f.t, layer: f.layer) { $0.transitionOut = ClipTransition(kind: .crossDissolve, duration: frames(12)) }
        let corrected = f.project.keepTransitionsWithinScenes(after: old, sceneTracks: [:])
        #expect(corrected)
        #expect(f.clip(f.a).transitionOut == nil)
    }
}
