import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Loop tool on a clip's edge (docs/clip-loop.md): `resolvedLoopEdge`
/// and `loopClip`, and what the other tools' edits do to a looped clip.
@Suite struct ClipLoopingTests {
    private static func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 24) }
    private func time(_ value: Int64) -> CMTime { Self.time(value) }

    /// Ten frames of a shot, 40 to 50 of it, at frame 100 of a layer.
    private struct Looping {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID: UUID
        let source: ClipSource
        var timelineID: UUID { project.rootTimelineID }

        init(kind: MediaKind = .video, on layerKind: LayerKind = .video, speed: Double = 100) {
            let media = MediaClip(
                name: "Shot", kind: kind, url: nil, duration: ClipLoopingTests.time(400), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            project.addMedia(media)
            project.timelines[0].frameRate = 24
            source = .media(media.id)
            var clip = TimelineClip(
                source: source, startOffset: ClipLoopingTests.time(100), trimStart: ClipLoopingTests.time(40), trimEnd: ClipLoopingTests.time(50)
            )
            clip.time.speed = AnimatedValue(speed)
            clipID = clip.id
            project.timelines[0].layers = [TimelineLayer(id: layerID, customName: nil, kind: layerKind, clips: [clip])]
        }

        var clip: TimelineClip { project.timelines[0].layers[0].clips.first { $0.id == clipID }! }

        mutating func edit(_ change: (inout TimelineClip) -> Void) {
            project.updateClip(clipID, in: timelineID, layer: layerID, change)
        }

        mutating func loop(_ edge: ClipEdge, to frame: Int64) {
            project.loopClip(clipID, in: timelineID, layer: layerID, edge: edge, to: ClipLoopingTests.time(frame))
        }

        func resolved(_ edge: ClipEdge, to frame: Int64) -> TimelineClip? {
            project.resolvedLoopEdge(of: clipID, in: timelineID, layer: layerID, edge: edge, to: ClipLoopingTests.time(frame))
        }

        func dragged(_ index: Int, to frame: Int64) -> IterationEdit? {
            project.resolvedLoopPoint(of: clipID, in: timelineID, layer: layerID, index: index, to: ClipLoopingTests.time(frame))
        }

        /// The source frame shown at each frame of the timeline the clip is
        /// on, read a quarter into the frame.
        var shown: [Int64: Int] {
            let clip = clip, fold = project.sourceFold(of: clip)
            var frames: [Int64: Int] = [:]
            var frame = Int64((clip.startOffset.seconds * 24).rounded())
            while frame < Int64((clip.endOffset.seconds * 24).rounded()) {
                let source = clip.sourceTime(atTimelineTime: CMTime(value: 4 * frame + 1, timescale: 96))
                frames[frame] = Int(((fold?.time(source) ?? source).seconds * 24).rounded(.down))
                frame += 1
            }
            return frames
        }
    }

    // MARK: Transitions

    /// A loop has footage for a transition of any length, so one on it is
    /// two seconds at most, however it is made longer.
    @Test func transitionsAreTwoSecondsAtMost() throws {
        var l = Looping()
        l.loop(.trailing, to: 340)
        let next = TimelineClip(source: l.source, startOffset: time(340), trimStart: time(100), trimEnd: time(300))
        l.project.timelines[0].layers[0].clips.append(next)
        let timeline = l.timelineID, layer = l.layerID
        func joint() -> TransitionJoint? { l.project.joint(at: next.id, in: timeline, layer: layer) }
        l.project.setTransition(.crossDissolve, at: .leading, of: next.id, in: timeline, layer: layer)
        #expect(joint()?.transition.duration == time(24))
        l.project.setTransitionDuration(time(120), at: .leading, of: next.id, in: timeline, layer: layer)
        #expect(joint()?.transition.duration == time(48))
        #expect(joint()?.transition.lead == time(24))
        l.project.applyJointEdit(.widen(time(10)), at: next.id, in: timeline, layer: layer)
        #expect(joint()?.transition.duration == time(48))
        for edge in [TransitionEdge.leading, .trailing] {
            l.project.applyJointEdit(.resize(edge, edge == .leading ? time(-30) : time(30)), at: next.id, in: timeline, layer: layer)
            #expect(joint()?.transition.duration == time(48))
            #expect(joint()?.transition.lead == time(24))
        }
        l.project.applyJointEdit(.resize(.leading, time(10)), at: next.id, in: timeline, layer: layer)
        l.project.applyJointEdit(.resize(.trailing, time(30)), at: next.id, in: timeline, layer: layer)
        #expect(joint()?.transition.lead == time(14))
        #expect(joint()?.transition.duration == time(48))

        // At an end that joins nothing.
        l.project.setTransition(.dipToColor, at: .leading, of: l.clipID, in: timeline, layer: layer)
        l.project.setTransitionDuration(time(120), at: .leading, of: l.clipID, in: timeline, layer: layer)
        #expect(l.clip.transitionIn?.duration == time(48))
        // The footage without a loop goes on as it did.
        let looped = l.clipID
        l.project.timelines[0].layers[0].clips.removeAll { $0.id == looped }
        l.project.setTransitionDuration(time(120), at: .leading, of: next.id, in: timeline, layer: layer)
        #expect(l.project.timelines[0].layers[0].clips[0].transitionIn?.duration == time(120))
    }

    // MARK: One frame

    /// A clip that loops one frame becomes a freeze frame of it, as long,
    /// with its effects and their keyframes where they were.
    @Test(arguments: [100.0, -100]) func aLoopOfOneFrameBecomesAFreezeFrame(speed: Double) throws {
        var l = Looping(speed: speed)
        l.edit { clip in
            clip.trimStart = time(44)
            clip.trimEnd = time(45)
            var transform = Effect(kind: .transform, controls: [])
            var control = EffectControl(kind: .scale)
            control.number = AnimatedValue(ComponentValue(values: [100, 100]))
            transform.controls = [control]
            clip.effects = [transform]
        }
        let timeline = l.project.timelines[0]
        #expect(!l.project.loopsOneFrame(l.clip, in: timeline))
        l.loop(.trailing, to: 130)
        let loop = l.clip
        #expect(l.project.loopsOneFrame(loop, in: timeline))
        // Twelve frames in.
        let key = loop.sourceTime(atTimelineTime: time(112))
        l.edit {
            $0.effects[0].controls[0].number = AnimatedValue(
                ComponentValue(values: [100, 100]), keyframes: [Keyframe(time: key, value: ComponentValue(values: [50, 50]))]
            )
        }
        let keyed = l.clip
        let source = try #require(l.project.freezeFrameSource(ofClip: l.clipID, in: l.timelineID, at: keyed.startOffset))
        guard case .footage(let target) = source else {
            Issue.record("no footage")
            return
        }
        #expect(target.shownTime == time(44))

        let still = MediaClip(
            name: "Freeze", kind: .image, url: nil, duration: MediaClip.stillLength, frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        var moved = l.project
        moved.editClip(l.clipID, in: l.timelineID) { $0.loop = ClipLoop(start: time(44), length: time(3)) }
        let before = moved
        let late = moved.freezeLoop(keyed, in: l.timelineID, as: still, from: source)
        #expect(!late)
        #expect(moved == before)

        let froze = l.project.freezeLoop(keyed, in: l.timelineID, as: still, from: source)
        #expect(froze)
        let clip = l.clip
        #expect(clip.source == .media(still.id) && clip.loop == nil && !clip.isReversed)
        #expect(clip.startOffset == time(100) && clip.endOffset == time(130))
        #expect(clip.effects[0].controls[0].number.keyframes.first.map { clip.timelineTime(forSourceTime: $0.time) } == time(112))
        #expect(l.project.mediaClip(id: still.id)?.frozenFrom?.time == time(44))
    }

    // MARK: Extending and shortening

    @Test func tenFramesDrawnOutToFortyPlayFourTimes() {
        var l = Looping()
        l.loop(.trailing, to: 140)
        #expect(l.clip.loop == ClipLoop(start: time(40), length: time(10)))
        #expect(l.clip.startOffset == time(100) && l.clip.endOffset == time(140))
        #expect(l.clip.trimStart == time(40) && l.clip.trimEnd == time(80))
        #expect(l.clip.iterationsText == "4")
        #expect(l.clip.loopPoints() == [time(110), time(120), time(130)])
        for frame in Int64(100)..<140 { #expect(l.shown[frame] == 40 + Int(frame - 100) % 10) }
    }

    /// To the left the pattern goes on backwards: the first iteration is
    /// the end of one, and what was there shows what it did.
    @Test func drawnOutToTheLeftNothingThereChanges() {
        var l = Looping()
        let before = l.shown
        l.loop(.leading, to: 73)
        #expect(l.clip.startOffset == time(73) && l.clip.endOffset == time(110))
        #expect(l.clip.loopPoints() == [time(80), time(90), time(100)])
        #expect(l.shown[73] == 43 && l.shown[79] == 49 && l.shown[80] == 40)
        #expect(before.allSatisfy { l.shown[$0.key] == $0.value })
    }

    @Test(arguments: [100.0, -100, 50, 200])
    func framesThatStayShowWhatTheyDid(speed: Double) {
        var l = Looping(speed: speed)
        for (edge, frame): (ClipEdge, Int64) in [(.trailing, 157), (.leading, 61), (.trailing, 93), (.leading, 88), (.trailing, 121)] {
            let before = l.shown
            l.loop(edge, to: frame)
            let after = l.shown
            for (frame, source) in after { #expect(before[frame] == nil || before[frame] == source) }
            #expect(!after.isEmpty)
        }
    }

    /// Backwards, an iteration still starts on the last frame of its part.
    @Test func aBackwardsClipRepeatsBackwards() {
        var l = Looping(speed: -100)
        l.loop(.trailing, to: 125)
        #expect(l.shown[100] == 49 && l.shown[109] == 40 && l.shown[110] == 49 && l.shown[124] == 45)
        #expect(l.clip.loopPoints() == [time(110), time(120)])
    }

    @Test func aPartIsSaidAsOne() {
        var l = Looping()
        l.loop(.trailing, to: 133)
        #expect(l.clip.iterationsText == "3.3")
        l.loop(.trailing, to: 199)
        #expect(l.clip.iterationsText == "9.9")
        #expect(Looping().clip.iterationsText == nil)
    }

    /// Within one iteration it is an ordinary clip, on the footage that
    /// iteration plays and with its keyframes moved to match.
    @Test func oneIterationIsAnOrdinaryClipAgain() {
        var l = Looping()
        l.edit { $0.volume = AnimatedValue(100, keyframes: [Keyframe(time: ClipLoopingTests.time(65), value: 50)]) }
        l.loop(.trailing, to: 140)
        let keyed = l.clip.timelineTime(forSourceTime: time(65))
        l.loop(.leading, to: 122)
        l.loop(.trailing, to: 128)
        #expect(l.clip.loop == nil)
        #expect(l.clip.trimStart == time(42) && l.clip.trimEnd == time(48))
        #expect(l.shown[122] == 42 && l.shown[127] == 47)
        #expect(l.clip.volume.keyframes.map(\.time) == [time(45)])
        #expect(l.clip.timelineTime(forSourceTime: time(45)) == keyed)
    }

    /// Drawn in, a clip that isn't looped is trimmed, and stays unlooped.
    @Test func drawnInItIsOnlyTrimmed() {
        var l = Looping()
        l.loop(.trailing, to: 106)
        #expect(l.clip.loop == nil && l.clip.trimEnd == time(46))
        l.loop(.trailing, to: 118)
        #expect(l.clip.loop?.length == time(6))
    }

    // MARK: Bounds and refusals

    @Test func itStopsAtItsNeighboursAndZero() {
        var l = Looping()
        #expect(l.resolved(.leading, to: -20)?.startOffset == .zero)
        for start in [Int64(80), 130] {
            l.project.timelines[0].layers[0].clips.append(
                TimelineClip(source: l.source, startOffset: time(start), trimStart: .zero, trimEnd: time(10))
            )
        }
        #expect(l.resolved(.leading, to: 0)?.startOffset == time(90))
        #expect(l.resolved(.trailing, to: 500)?.endOffset == time(130))
        #expect(l.resolved(.trailing, to: 20)?.placedDuration == time(1))
    }

    /// Past its footage, where a trim would stop.
    @Test func footageDoesNotHoldItBack() {
        #expect(Looping().resolved(.trailing, to: 1000)?.endOffset == time(1000))
    }

    @Test func stillsAreTrimmed() throws {
        let l = Looping(kind: .image)
        let longer = try #require(l.resolved(.trailing, to: 140))
        #expect(longer.loop == nil && longer.endOffset == time(140))
        #expect(!l.project.hasFootageToRepeat(l.clip))
    }

    @Test func songsAndSpeedRampsAreRefused() {
        let song = Looping(kind: .audio, on: .music)
        #expect(song.resolved(.trailing, to: 140) == nil)
        #expect(song.project.refusal(of: .loop, for: song.clip, on: .music) != nil)
        #expect(Looping(kind: .audio, on: .sound).resolved(.trailing, to: 140)?.loop != nil)

        var ramped = Looping()
        ramped.edit {
            $0.time.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: ClipLoopingTests.time(42), value: 100.0), Keyframe(time: ClipLoopingTests.time(47), value: 200.0),
            ])
        }
        #expect(ramped.resolved(.trailing, to: 140)?.loop != nil)
        #expect(ramped.project.refusal(of: .loop, for: ramped.clip, on: .video) == nil)
    }

    /// No tool refuses a looped clip. Retime is in `ClipLoopRetimingTests`.
    @Test func everyToolTakesALoopedClip() {
        var l = Looping()
        for edit in [ClipToolEdit.trim, .slip, .retime, .loop] { #expect(l.project.refusal(of: edit, for: l.clip, on: .video) == nil) }
        l.loop(.trailing, to: 140)
        for edit in [ClipToolEdit.trim, .slip, .retime, .loop] { #expect(l.project.refusal(of: edit, for: l.clip, on: .video) == nil) }
    }

    // MARK: Loop points

    /// The example in docs/clip-loop.md: 40 frames of ten, given twelve
    /// each, hold three and a third.
    @Test func aLoopPointGivesEveryIterationItsLength() throws {
        var l = Looping()
        l.loop(.trailing, to: 140)
        #expect(l.clip.loopPointIndexes(from: .zero, to: time(1000)) == 1..<4)
        #expect(l.clip.loopPoint(2) == time(120))
        for (index, frame): (Int, Int64) in [(1, 112), (2, 124), (3, 136)] {
            let edit = try #require(l.dragged(index, to: frame))
            #expect(edit.length == time(12) && !edit.isOutOfFootage)
            #expect(edit.clip.startOffset == time(100) && edit.clip.endOffset == time(140))
            #expect(edit.clip.loopPoints() == [time(112), time(124), time(136)])
            #expect(edit.clip.iterationsText == "3.3")
        }
        l.project.setIteration(of: l.clipID, in: l.timelineID, layer: l.layerID, lasting: time(12))
        for frame in Int64(100)..<140 { #expect(l.shown[frame] == 40 + Int(frame - 100) % 12) }
    }

    /// Backwards, iterations go on starting at the footage's out point, and
    /// their in point moves.
    @Test func backwardsTheInPointMoves() throws {
        var l = Looping(speed: -100)
        l.loop(.trailing, to: 140)
        l.project.setIteration(of: l.clipID, in: l.timelineID, layer: l.layerID, lasting: time(12))
        #expect(l.clip.loop == ClipLoop(start: time(38), length: time(12)))
        #expect(l.clip.endOffset == time(140))
        for frame in Int64(100)..<140 { #expect(l.shown[frame] == 49 - Int(frame - 100) % 12) }
    }

    /// A first iteration played in part goes on beginning where it did,
    /// before the clip; its keyframes stay where they are on the timeline.
    @Test func aPartialFirstIterationKeepsItsPlace() {
        var l = Looping()
        l.edit { $0.volume = AnimatedValue(100, keyframes: [Keyframe(time: ClipLoopingTests.time(45), value: 50)]) }
        l.loop(.leading, to: 73)
        #expect(l.clip.firstIterationStart == time(70))
        let keyed = l.clip.volume.keyframes.map { l.clip.timelineTime(forSourceTime: $0.time) }
        l.project.setIteration(of: l.clipID, in: l.timelineID, layer: l.layerID, lasting: time(15))
        #expect(l.clip.startOffset == time(73) && l.clip.endOffset == time(110))
        #expect(l.clip.firstIterationStart == time(70))
        #expect(l.shown[73] == 43 && l.shown[84] == 54 && l.shown[85] == 40)
        #expect(l.clip.volume.keyframes.map { l.clip.timelineTime(forSourceTime: $0.time) } == keyed)
    }

    /// The same backwards, where the clip starts nearer its out point.
    @Test func backwardsAPartialFirstIterationKeepsItsPlace() {
        var l = Looping(speed: -100)
        l.loop(.leading, to: 73)
        l.project.setIteration(of: l.clipID, in: l.timelineID, layer: l.layerID, lasting: time(15))
        #expect(l.clip.startOffset == time(73) && l.clip.endOffset == time(110))
        #expect(l.clip.firstIterationStart == time(70))
        #expect(l.shown[73] == 46 && l.shown[84] == 35 && l.shown[85] == 49)
    }

    @Test func anIterationIsAFrameAtLeastAndTheClipAtMost() throws {
        var l = Looping()
        l.loop(.trailing, to: 140)
        #expect(try #require(l.dragged(1, to: 20)).length == time(1))
        // Past the clip's end: one iteration is all it plays.
        let one = try #require(l.dragged(1, to: 900))
        #expect(one.length == time(40) && one.clip.loop == nil)
        #expect(one.clip.trimStart == time(40) && one.clip.trimEnd == time(80))
        #expect(Looping().dragged(1, to: 112) == nil)
        #expect(l.dragged(0, to: 112) == nil)
    }

    @Test func itStopsAtTheEndOfTheFootage() throws {
        var l = Looping()
        l.edit {
            $0.trimStart = ClipLoopingTests.time(380)
            $0.trimEnd = ClipLoopingTests.time(390)
        }
        l.loop(.trailing, to: 160)
        let edit = try #require(l.dragged(1, to: 150))
        #expect(edit.length == time(20) && edit.isOutOfFootage)
        #expect(edit.clip.loop?.range.end == time(400))
    }

    // MARK: Snapping

    @Test func iterationEndsAreSnappedTo() {
        var l = Looping()
        // Before it is looped, its own length on.
        #expect(l.clip.iterationEnd(nearest: time(128)) == time(130))
        #expect(l.clip.iterationEnd(nearest: time(82)) == time(80))
        l.loop(.trailing, to: 133)
        #expect(l.clip.iterationEnd(nearest: time(138)) == time(140))
        let targets = l.project.snapTargets(in: l.timelineID, playhead: nil, markers: [])
        #expect(targets.nearest(to: time(119), within: time(2)) == time(120))
        #expect(targets.nearest(to: time(119), within: time(2), excluding: l.clipID) == nil)
    }
}
