import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Retime tool on a looped clip, and speed keyframes that repeat in
/// every iteration (docs/clip-loop.md): `resolvedLoopRetime`, and what the
/// other edits do to a looped clip whose speed changes.
@Suite struct ClipLoopRetimingTests {
    private static func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 24) }
    private func time(_ value: Int64) -> CMTime { Self.time(value) }
    private func frame(_ time: CMTime) -> Double { time.seconds * 24 }
    private func isFrame(_ time: CMTime, _ frame: Double) -> Bool { abs(time.seconds * 24 - frame) < 1e-4 }

    /// Ten frames of a shot, 40 to 50 of it, at frame 100, looped from
    /// `start` to `end`.
    private struct Looped {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID: UUID
        var timelineID: UUID { project.rootTimelineID }

        init(from start: Int64 = 100, to end: Int64 = 140, speed: AnimatedValue<Double> = AnimatedValue(100)) {
            let media = MediaClip(
                name: "Shot", kind: .video, url: nil, duration: ClipLoopRetimingTests.time(400), frameRate: 24, colorSpace: .rec709,
                codecName: "ProRes 422"
            )
            project.addMedia(media)
            project.timelines[0].frameRate = 24
            var clip = TimelineClip(
                source: .media(media.id), startOffset: ClipLoopRetimingTests.time(100), trimStart: ClipLoopRetimingTests.time(40),
                trimEnd: ClipLoopRetimingTests.time(50)
            )
            clip.time.speed = speed
            clipID = clip.id
            project.timelines[0].layers = [TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip])]
            project.loopClip(clipID, in: timelineID, layer: layerID, edge: .trailing, to: ClipLoopRetimingTests.time(end))
            project.loopClip(clipID, in: timelineID, layer: layerID, edge: .leading, to: ClipLoopRetimingTests.time(start))
        }

        var clips: [TimelineClip] { project.timelines[0].layers[0].clips }
        var clip: TimelineClip { clips.first { $0.id == clipID }! }

        /// Another clip of the shot, from `start` to `end`.
        mutating func add(from start: Int64, to end: Int64) {
            project.timelines[0].layers[0].clips.append(TimelineClip(
                source: clip.source, startOffset: ClipLoopRetimingTests.time(start), trimStart: .zero, trimEnd: ClipLoopRetimingTests.time(end - start)
            ))
        }

        func retimed(_ edge: ClipEdge, to frame: Int64) -> TimelineClip? {
            project.resolvedRetime(of: clipID, in: timelineID, layer: layerID, edge: edge, to: ClipLoopRetimingTests.time(frame))
        }

        mutating func editTime(_ change: (inout ClipTime) -> Void) {
            project.editTime(ofClip: clipID, in: timelineID, layer: layerID, change)
        }
    }

    /// 100% for five of the ten frames, then 50%: iterations of 15 frames.
    private static let step = AnimatedValue(100, keyframes: [
        Keyframe(time: time(40), value: 100.0, hold: true), Keyframe(time: time(45), value: 50.0, hold: true),
    ])

    // MARK: A steady speed

    /// The owner's example: 4 iterations of 10 frames, the right edge drawn
    /// out by 2, are 4 of 12, the rest coming out at the other end.
    @Test func theRestComesOutAtTheOtherEnd() throws {
        let l = Looped()
        let longer = try #require(l.retimed(.trailing, to: 142))
        #expect(longer.startOffset == time(94) && longer.endOffset == time(142))
        #expect(longer.iterations == 4 && longer.placedIteration == time(12))
        #expect(longer.loopPoints() == [time(106), time(118), time(130)])
        #expect(longer.loop == l.clip.loop)

        let mirrored = try #require(l.retimed(.leading, to: 98))
        #expect(mirrored.startOffset == time(98) && mirrored.endOffset == time(146))
        #expect(mirrored.iterations == 4 && mirrored.placedIteration == time(12))

        let shorter = try #require(l.retimed(.trailing, to: 138))
        #expect(shorter.startOffset == time(106) && shorter.endOffset == time(138))
        #expect(shorter.placedIteration == time(8))
        #expect(l.retimed(.trailing, to: 140) == l.clip)
    }

    @Test func aBackwardsClipDoesTheSame() throws {
        let l = Looped(speed: AnimatedValue(-100))
        let longer = try #require(l.retimed(.trailing, to: 142))
        #expect(longer.startOffset == time(94) && longer.endOffset == time(142))
        #expect(longer.iterations == 4 && longer.placedIteration == time(12) && longer.isReversed)
        #expect(longer.loop == l.clip.loop)
    }

    /// It stops at another clip, whichever end meets it, and at the
    /// timeline's start, with as many iterations.
    @Test func itStopsAtWhatEitherEndMeets() throws {
        var l = Looped()
        l.add(from: 80, to: 97)
        let before = try #require(l.retimed(.trailing, to: 150))
        #expect(before.startOffset == time(97) && before.endOffset == time(141))
        #expect(before.iterations == 4 && before.placedIteration == time(11))
        l.add(from: 141, to: 150)
        #expect(l.retimed(.trailing, to: 150)?.endOffset == time(141))
        #expect(l.retimed(.leading, to: 90)?.endOffset == l.clip.endOffset)

        var first = Looped()
        first.project.updateClip(first.clipID, in: first.timelineID, layer: first.layerID) { $0.startOffset = ClipLoopRetimingTests.time(3) }
        let atZero = try #require(first.retimed(.trailing, to: 80))
        #expect(atZero.startOffset == .zero && atZero.placedIteration == time(11))
    }

    /// With 3 frames of an iteration at the dragged edge, what stays put is
    /// a whole iteration in, not the loop point 3 frames away.
    @Test func aPartAtTheEdgeCannotMakeTheSpeedLeap() throws {
        let l = Looped(to: 133)
        let longer = try #require(l.retimed(.trailing, to: 136))
        #expect(longer.loopPoints().contains(time(120)))
        #expect(longer.placedIteration == time(12))
        #expect(abs(frame(longer.endOffset) - 136) <= 1)
    }

    /// Keyframes stay on the footage they were on, in the iteration they
    /// were in: nothing but the speed changes at a steady one.
    @Test func keyframesKeepToTheirIteration() throws {
        var l = Looped()
        l.project.updateClip(l.clipID, in: l.timelineID, layer: l.layerID) {
            $0.volume = AnimatedValue(0, keyframes: [
                Keyframe(time: ClipLoopRetimingTests.time(45), value: 0.0), Keyframe(time: ClipLoopRetimingTests.time(75), value: -12.0),
            ])
        }
        let longer = try #require(l.retimed(.trailing, to: 142))
        #expect(longer.volume == l.clip.volume)
        // Halfway into the first iteration and the fourth.
        #expect(longer.timelineTime(forSourceTime: time(45)) == time(100))
        #expect(longer.timelineTime(forSourceTime: time(75)) == time(136))
    }

    /// A speed set in the Time rows leaves as many iterations, each of
    /// whole frames.
    @Test func aSpeedTypedKeepsWholeFrames() {
        var l = Looped()
        l.editTime { $0.speed = AnimatedValue(200) }
        #expect(l.clip.placedIteration == time(5) && l.clip.iterations == 4)
        #expect(l.clip.startOffset == time(100) && l.clip.endOffset == time(120))

        l = Looped()
        l.editTime { $0.speed = AnimatedValue(130) }
        let iteration = frame(l.clip.placedIteration)
        #expect(abs(iteration - iteration.rounded()) < 1e-4)
        #expect(abs((l.clip.iterations ?? 0) - 4) < 0.01)
        for point in l.clip.loopPoints() { #expect(abs(frame(point) - frame(point).rounded()) < 1e-3) }
    }

    // MARK: Speed keyframes

    /// They play in every iteration, which all last the same.
    @Test func speedKeyframesRepeatInEveryIteration() throws {
        let l = Looped(to: 160, speed: Self.step)
        #expect(l.clip.placedIteration == time(15) && l.clip.iterations == 4)
        #expect(l.clip.loopPoints() == [time(115), time(130), time(145)])
        for round in Int64(0)..<4 {
            for (into, source) in [(Int64(0), 0.0), (3, 3), (5, 5), (7, 6), (14, 9.5)] {
                let shown = frame(l.clip.sourceTime(atTimelineTime: time(100 + 15 * round + into)))
                #expect(abs(shown - (40 + 10 * Double(round) + source)) < 1e-3, "round \(round), frame \(into)")
            }
        }
        #expect(l.clip.speed(atSource: time(63)) == 100 && l.clip.speed(atSource: time(67)) == 50)
        #expect(l.clip.speedKeyframeTimes().map(frame).map { $0.rounded() }.filter { $0 < 80 } == [40, 45, 50, 55, 60, 65, 70, 75])
    }

    /// The Retime tool changes the stretch by the dragged edge, as in an
    /// ordinary clip with speed keyframes, in every iteration.
    @Test func retimingARampChangesEveryIteration() throws {
        let l = Looped(to: 160, speed: Self.step)
        let longer = try #require(l.retimed(.trailing, to: 162))
        #expect(isFrame(longer.startOffset, 94) && isFrame(longer.endOffset, 162))
        #expect(isFrame(longer.placedIteration, 17))
        #expect(abs(longer.speed(atSource: time(42)) - 100) < 0.01)
        #expect(longer.speed(atSource: time(47)) < 50)
        #expect(abs(longer.speed(atSource: time(47)) - longer.speed(atSource: time(77))) < 1e-9)
    }

    /// Broken apart, or with one iteration kept, every clip plays what it
    /// did, at the speeds it did.
    @Test func brokenApartEachPlaysTheRamp() {
        var l = Looped(to: 160, speed: Self.step)
        let clip = l.clip
        l.project.breakApartLoop(l.clipID, in: l.timelineID, layer: l.layerID)
        #expect(l.clips.count == 4)
        for (index, piece) in l.clips.sorted(by: { $0.startOffset < $1.startOffset }).enumerated() {
            #expect(piece.loop == nil && isFrame(piece.startOffset, 100 + 15 * Double(index)) && isFrame(piece.placedDuration, 15))
            for into in Int64(0)..<15 {
                let at = time(100 + 15 * Int64(index) + into)
                #expect(abs(frame(piece.sourceTime(atTimelineTime: at)) + 10 * Double(index) - frame(clip.sourceTime(atTimelineTime: at))) < 1e-3)
            }
        }
    }

    /// A loop point dragged gives iterations of footage up to there, at the
    /// speeds it has; the clip starts and lasts as it did.
    @Test func aLoopPointMovesOnARamp() throws {
        var l = Looped(to: 160, speed: Self.step)
        l.project.setIteration(of: l.clipID, in: l.timelineID, layer: l.layerID, lasting: time(19))
        #expect(isFrame(l.clip.placedIteration, 19))
        #expect(isFrame(l.clip.startOffset, 100) && isFrame(l.clip.endOffset, 160))
        // Four more frames at 50% are two of the footage.
        #expect(abs(frame(l.clip.loop?.length ?? .zero) - 12) < 1e-3)
        #expect(abs(frame(l.clip.loop?.start ?? .zero) - 40) < 1e-3)
    }

    /// Slipped, the speed goes with the footage, as on any clip.
    @Test func slippingTakesTheSpeedAlong() throws {
        var l = Looped(to: 160, speed: Self.step)
        l.project.slipClip(l.clipID, in: l.timelineID, layer: l.layerID, by: time(4))
        let loop = try #require(l.clip.loop)
        #expect(loop.start != time(40) && l.clip.time.speed.keyframes[0].time == loop.start)
        #expect(isFrame(l.clip.placedIteration, 15) && isFrame(l.clip.endOffset, 160))
    }

    /// The speed's graph and lane show one iteration as an ordinary clip:
    /// the first played whole. The playhead is in it wherever it is.
    @Test func theSpeedIsEditedInOneIteration() throws {
        let l = Looped(from: 94, to: 160, speed: Self.step)
        #expect(l.clip.shownIteration.loop == nil && isFrame(l.clip.shownIteration.startOffset, 100))
        let key = ParameterKey(timelineID: l.timelineID, parameter: .speed(clipID: l.clipID))
        let axis = try #require(l.project.timeAxis(of: key))
        #expect(isFrame(axis.timelineTime(atKey: time(45)), 105))
        #expect(isFrame(axis.playheadKeyTime(atTimeline: time(137)), 46))
        #expect(abs(axis.span.lowerBound - 40.0 / 24) < 1e-6 && abs(axis.span.upperBound - 50.0 / 24) < 1e-6)
        // Every other parameter's runs across the clip.
        let volume = ParameterKey(timelineID: l.timelineID, parameter: .clipVolume(clipID: l.clipID))
        #expect(l.project.timeAxis(of: volume)?.clip == l.clip)
    }

    /// The names of the undo steps.
    @Test func undoSaysTheSpeedChanged() {
        func name(_ l: Looped, _ change: (inout EditingProject) -> Void) -> String? {
            var after = l.project
            change(&after)
            return ProjectChange.step(from: l.project, to: after)?.name
        }
        for l in [Looped(), Looped(to: 160, speed: Self.step)] {
            let id = l.clipID, timeline = l.timelineID, layer = l.layerID, end = l.clip.endOffset
            #expect(name(l) { $0.retimeClip(id, in: timeline, layer: layer, edge: .trailing, to: end + time(2)) } == "Change Speed of Shot")
            #expect(name(l) { $0.setIteration(of: id, in: timeline, layer: layer, lasting: time(12)) } == "Change Loop of Shot")
            #expect(name(l) { $0.removeLoop(id, in: timeline, layer: layer) } == "Remove Loop from Shot")
        }
    }
}
