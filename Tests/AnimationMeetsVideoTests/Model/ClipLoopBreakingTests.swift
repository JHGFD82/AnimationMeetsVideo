import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The other tools on a looped clip (docs/clip-loop.md): the Arrow breaking
/// an iteration off, Slip, the Blade, Freeze Frame, and taking a loop apart.
@Suite struct ClipLoopBreakingTests {
    private static func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 24) }
    private func time(_ value: Int64) -> CMTime { Self.time(value) }

    /// Ten frames of a shot, 40 to 50 of its 400, looped from frame 100 of a
    /// layer to 140, with a volume keyframe at 45.
    private struct Looped {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID: UUID
        let assetID: UUID
        var timelineID: UUID { project.rootTimelineID }

        init(from start: Int64 = 100, to end: Int64 = 140, speed: Double = 100, footage: Int64 = 40) {
            typealias Tests = ClipLoopBreakingTests
            let media = MediaClip(
                name: "Shot", kind: .video, url: nil, duration: Tests.time(400), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            assetID = media.id
            project.addMedia(media)
            project.timelines[0].frameRate = 24
            var clip = TimelineClip(
                source: .media(media.id), startOffset: Tests.time(100), trimStart: Tests.time(footage), trimEnd: Tests.time(footage + 10)
            )
            clip.time.speed = AnimatedValue(speed)
            clip.volume = AnimatedValue(100, keyframes: [
                Keyframe(time: Tests.time(footage), value: 100), Keyframe(time: Tests.time(footage + 25), value: 50),
            ])
            clipID = clip.id
            project.timelines[0].layers = [TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip])]
            project.loopClip(clipID, in: timelineID, layer: layerID, edge: .trailing, to: Tests.time(end))
            project.loopClip(clipID, in: timelineID, layer: layerID, edge: .leading, to: Tests.time(start))
        }

        var clips: [TimelineClip] { project.timelines[0].layers[0].clips.sorted { $0.startOffset < $1.startOffset } }
        var clip: TimelineClip { clips.first { $0.id == clipID }! }

        mutating func trim(_ edge: ClipEdge, to frame: Int64) {
            project.trimLoop(clipID, in: timelineID, layer: layerID, edge: edge, to: ClipLoopBreakingTests.time(frame))
        }

        /// The source frame and volume at each frame of the timeline.
        var shown: [Int64: [Double]] {
            var frames: [Int64: [Double]] = [:]
            for clip in clips {
                let fold = project.sourceFold(of: clip)
                for frame in Int64((clip.startOffset.seconds * 24).rounded())..<Int64((clip.endOffset.seconds * 24).rounded()) {
                    let source = clip.sourceTime(atTimelineTime: CMTime(value: 4 * frame + 1, timescale: 96))
                    let picture = (((fold?.time(source) ?? source).seconds * 24).rounded(.down))
                    frames[frame] = [picture, (clip.volume.value(at: source) * 1000).rounded()]
                }
            }
            return frames
        }
    }

    // MARK: The Arrow

    /// Drawn out, the last iteration goes on through its footage.
    @Test func theLastIterationBreaksOffAndGoesOn() {
        var l = Looped()
        let before = l.shown
        l.trim(.trailing, to: 145)
        #expect(l.clips.count == 2)
        #expect(l.clip.startOffset == time(100) && l.clip.endOffset == time(130) && l.clip.loop != nil)
        let piece = l.clips[1]
        #expect(piece.loop == nil && piece.startOffset == time(130) && piece.endOffset == time(145))
        #expect(piece.trimStart == time(40) && piece.trimEnd == time(55))
        #expect(before.allSatisfy { l.shown[$0.key] == $0.value })
        #expect(l.shown[144]?[0] == 54)
    }

    /// Drawn in, it stops at one frame of that iteration; the rest is left.
    @Test func drawnInItStopsWithinItsIteration() {
        var l = Looped()
        l.trim(.trailing, to: 104)
        #expect(l.clips.map(\.endOffset) == [time(130), time(131)])
        #expect(l.clip.iterationsText == "3")
    }

    @Test func theFirstIterationBreaksOffAtTheStart() {
        var l = Looped()
        let before = l.shown
        l.trim(.leading, to: 95)
        #expect(l.clip.startOffset == time(110) && l.clip.endOffset == time(140) && l.clip.loop != nil)
        #expect(l.clips[0].loop == nil && l.clips[0].startOffset == time(95) && l.clips[0].trimStart == time(35))
        #expect(before.allSatisfy { l.shown[$0.key] == $0.value })
    }

    @Test(arguments: [100.0, -100, 200])
    func everyFrameLeftShowsWhatItDid(speed: Double) {
        for (edge, frame): (ClipEdge, Int64) in [(.trailing, 150), (.trailing, 129), (.leading, 80), (.leading, 91)] {
            var l = Looped(from: 87, to: 133, speed: speed, footage: 100)
            let before = l.shown
            l.trim(edge, to: frame)
            #expect(l.clips.count == 2)
            for (frame, value) in l.shown { #expect(before[frame] == nil || before[frame] == value) }
        }
    }

    /// Given a speed once looped, its iterations don't last whole frames:
    /// 10 frames of the source last 13 and a third.
    @Test func iterationsOffTheFramesBreakOffToo() throws {
        for (end, edge): (Int64, ClipEdge) in [(127, .trailing), (150, .trailing), (127, .leading), (150, .leading)] {
            var l = Looped()
            l.project.updateClip(l.clipID, in: l.timelineID, layer: l.layerID) {
                $0.time.speed = AnimatedValue(75)
                $0.trimEnd = CMTimeAdd($0.trimStart, $0.sourceDuration(forPlaced: time(end - 100)))
            }
            let before = l.shown
            l.trim(edge, to: edge == .leading ? 97 : end + 3)
            #expect(l.clips.count == 2)
            #expect(before.allSatisfy { l.shown[$0.key] == $0.value })
        }
    }

    @Test func twoIterationsAreTwoOrdinaryClips() {
        var l = Looped(to: 120)
        l.trim(.trailing, to: 118)
        #expect(l.clips.count == 2 && l.clips.allSatisfy { $0.loop == nil })
    }

    /// Where the edge can't move, or doesn't, nothing breaks off.
    @Test func nothingBreaksOffWithoutFootageOrAMove() throws {
        var l = Looped(footage: 390)
        let looped = l.clip
        let out = try #require(l.project.resolvedLoopTrim(of: l.clipID, in: l.timelineID, layer: l.layerID, edge: .trailing, to: time(150)))
        #expect(out.piece == nil && out.rest == looped && out.isOutOfFootage)
        l.trim(.trailing, to: 150)
        l.trim(.leading, to: 100)
        #expect(l.clips == [looped])
    }

    @Test func eachPieceKeepsTheTransitionAtItsEdge() {
        var l = Looped()
        let transition = ClipTransition(kind: .crossDissolve, duration: time(2))
        l.project.updateClip(l.clipID, in: l.timelineID, layer: l.layerID) {
            $0.transitionIn = transition
            $0.transitionOut = transition
        }
        l.trim(.trailing, to: 145)
        #expect(l.clip.transitionIn != nil && l.clip.transitionOut == nil)
        #expect(l.clips[1].transitionIn == nil && l.clips[1].transitionOut != nil)
    }

    /// The trims scripts and the timeline ask for in the clip's own time.
    @Test func trimsOfALoopedClipBreakItToo() {
        var l = Looped()
        l.project.trimClipEnd(l.clipID, in: l.timelineID, layer: l.layerID, to: l.clip.sourceTime(atTimelineTime: time(145)))
        #expect(l.clips.map(\.endOffset) == [time(130), time(145)])
    }

    // MARK: Slip

    @Test func slipMovesEveryIterationAndLeavesKeyframes() {
        var l = Looped()
        let before = l.shown
        l.project.slipClip(l.clipID, in: l.timelineID, layer: l.layerID, by: time(3))
        #expect(l.clip.loop == ClipLoop(start: time(43), length: time(10)))
        #expect(l.clip.startOffset == time(100) && l.clip.endOffset == time(140))
        for (frame, value) in l.shown { #expect(value == [before[frame]![0] + 3, before[frame]![1]]) }
    }

    @Test func slipStopsWhereTheFootageDoes() {
        var l = Looped()
        l.project.slipClip(l.clipID, in: l.timelineID, layer: l.layerID, by: time(-90))
        #expect(l.clip.loop?.start == .zero)
        l.project.slipClip(l.clipID, in: l.timelineID, layer: l.layerID, by: time(900))
        #expect(l.clip.loop?.range.end == time(400))
        #expect(l.clip.placedDuration == time(40))
    }

    // MARK: Cuts

    /// A half within one iteration is an ordinary clip, and the other goes
    /// on being looped from partway through one.
    @Test func theBladeKeepsWhatShows() {
        for frame in [Int64(104), 110, 125] {
            var l = Looped()
            let before = l.shown
            l.project.split(l.clipID, in: l.timelineID, layer: l.layerID, atTimelineTime: time(frame))
            #expect(l.shown == before)
            #expect((l.clips[0].loop == nil) == (frame <= 110))
            #expect(l.clips[1].loop != nil)
        }
    }

    @Test func aFreezeFrameCutsTheLoop() throws {
        var l = Looped()
        let target = try #require(l.project.freezeFrameTarget(in: l.timelineID, at: time(125), selected: []))
        #expect(target.shownTime == time(45))
        let still = MediaClip(
            name: "Freeze", kind: .image, url: nil, duration: time(48), frameRate: 24, colorSpace: .rec709, codecName: "PNG"
        )
        l.project.insertFreezeFrame(still, for: target, in: l.timelineID, lasting: time(48))
        #expect(l.clips.map(\.startOffset) == [time(100), time(125), time(173)])
        #expect(l.clips[1].loop == nil && l.clips[0].loop != nil && l.clips[2].loop != nil)
        #expect(l.shown[173]?[0] == 45)
    }

    // MARK: Taking it apart

    @Test func breakingApartMakesEachIterationAClip() {
        var l = Looped(from: 93, to: 133)
        let before = l.shown
        l.project.breakApartLoop(l.clipID, in: l.timelineID, layer: l.layerID)
        #expect(l.clips.map(\.startOffset) == [time(93), time(100), time(110), time(120), time(130)])
        #expect(l.clips.allSatisfy { $0.loop == nil })
        #expect(l.clips[0].id == l.clipID)
        #expect(l.shown == before)
    }

    @Test func aVeryLongLoopIsNotBrokenApart() {
        var l = Looped(to: 100 + 10 * 600)
        #expect(l.project.breakingApartRefusal(of: l.clip) != nil)
        l.project.breakApartLoop(l.clipID, in: l.timelineID, layer: l.layerID)
        #expect(l.clips.count == 1)
        #expect(Looped().project.breakingApartRefusal(of: Looped().clip) == nil)
    }

    /// The first whole iteration is kept, where it plays.
    @Test func removingALoopLeavesOneIteration() {
        for start in [Int64(100), 93] {
            var l = Looped(from: start)
            l.project.removeLoop(l.clipID, in: l.timelineID, layer: l.layerID)
            #expect(l.clips.count == 1 && l.clip.loop == nil)
            #expect(l.clip.startOffset == time(100) && l.clip.endOffset == time(110))
            #expect(l.clip.trimStart == time(40) && l.clip.trimEnd == time(50))
        }
    }

    /// Sound is cut on its samples, a hair either side of a loop point:
    /// every piece is an ordinary clip all the same.
    @Test func aPieceAHairPastItsIterationIsOrdinary() {
        let hair = CMTime(value: 3, timescale: 240_000)
        for sign in [1.0, -1] {
            let off = CMTimeMultiply(hair, multiplier: sign > 0 ? -1 : 1)
            var clip = TimelineClip(
                source: .media(UUID()), startOffset: time(110), trimStart: CMTimeAdd(time(50), off), trimEnd: CMTimeAdd(time(60), off)
            )
            clip.time.speed = AnimatedValue(100 * sign)
            clip.loop = ClipLoop(start: time(40), length: time(10))
            let piece = clip.unlooped(within: hair)
            #expect(piece.loop == nil && piece.trimStart == CMTimeAdd(time(40), off) && piece.trimEnd == CMTimeAdd(time(50), off))
        }
    }

    /// The names of the undo steps.
    @Test func undoSaysWhatWasDone() {
        let l = Looped()
        func name(_ change: (inout EditingProject) -> Void) -> String? {
            var after = l.project
            change(&after)
            return ProjectChange.step(from: l.project, to: after)?.name
        }
        let id = l.clipID, timeline = l.timelineID, layer = l.layerID
        #expect(name { $0.trimLoop(id, in: timeline, layer: layer, edge: .trailing, to: time(145)) } == "Trim End of Shot")
        #expect(name { $0.trimLoop(id, in: timeline, layer: layer, edge: .leading, to: time(95)) } == "Trim Start of Shot")
        #expect(name { $0.breakApartLoop(id, in: timeline, layer: layer) } == "Break Apart Loop of Shot")
        #expect(name { $0.removeLoop(id, in: timeline, layer: layer) } == "Remove Loop from Shot")
        #expect(name { $0.slipClip(id, in: timeline, layer: layer, by: time(3)) } == "Slip Shot")
        #expect(name { $0.setIteration(of: id, in: timeline, layer: layer, lasting: time(12)) } == "Change Loop of Shot")
    }
}
