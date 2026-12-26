import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

private let tick = CMTime(value: 1, timescale: 240_000)

private func near(_ a: CMTime, _ b: CMTime, within limit: CMTime = tick) -> Bool {
    CMTimeAbsoluteValue(CMTimeSubtract(a, b)) <= limit
}

/// One clip of a 20-second video on a video layer, playing `trim` of it
/// from `start`, and anything else put on the layer.
private struct Retiming {
    var project = EditingProject.empty
    let layerID = UUID()
    let clipID: UUID
    let source: ClipSource
    var timelineID: UUID { project.rootTimelineID }

    init(start: Double = 10, trim: ClosedRange<Double> = 2...6, frameRate: Double = 24) {
        let media = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: seconds(20), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.addMedia(media)
        project.timelines[0].frameRate = frameRate
        source = .media(media.id)
        let clip = TimelineClip(source: source, startOffset: seconds(start), trimStart: seconds(trim.lowerBound), trimEnd: seconds(trim.upperBound))
        clipID = clip.id
        project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip]))
    }

    var timeline: Timeline { project.timeline(id: timelineID)! }
    var clip: TimelineClip { timeline.layer(id: layerID)!.clips.first { $0.id == clipID }! }
    var frame: CMTime { timeline.frameDuration }

    mutating func edit(_ change: (inout TimelineClip) -> Void) {
        project.updateClip(clipID, in: timelineID, layer: layerID, change)
    }

    mutating func addNeighbor(at start: Double, length: Double) -> UUID {
        let neighbor = TimelineClip(source: source, startOffset: seconds(start), trimStart: .zero, trimEnd: seconds(length))
        project.updateLayer(layerID, in: timelineID) { $0.clips.append(neighbor) }
        return neighbor.id
    }

    func resolved(_ edge: ClipEdge, to time: CMTime) -> TimelineClip? {
        project.resolvedRetime(of: clipID, in: timelineID, layer: layerID, edge: edge, to: time)
    }

    mutating func retime(_ edge: ClipEdge, to time: CMTime) {
        project.retimeClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time)
    }

    /// Speed keyframes at 3 s (100%) and 5 s (200%) of the source, inside
    /// the 2...6 trim, blended linearly.
    mutating func keyframeSpeed() {
        edit { clip in
            clip.time.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: seconds(3), value: 100.0),
                Keyframe(time: seconds(5), value: 200.0),
            ])
        }
    }
}

@Suite struct ClipRetimingTests {
    // MARK: Steady clips

    @Test func draggingTheEndOfASteadyClipSlowsAllOfIt() throws {
        var r = Retiming()
        r.retime(.trailing, to: seconds(18))
        let clip = r.clip
        #expect(clip.time.speed == AnimatedValue(50))
        #expect(clip.startOffset == seconds(10))
        #expect(clip.endOffset == seconds(18))
        #expect(clip.trimStart == seconds(2))
        #expect(clip.trimEnd == seconds(6))
    }

    @Test func draggingTheStartOfASteadyClipSpeedsUpAllOfIt() throws {
        var r = Retiming()
        r.retime(.leading, to: seconds(12))
        let clip = r.clip
        #expect(clip.time.speed == AnimatedValue(200))
        #expect(clip.startOffset == seconds(12))
        #expect(clip.endOffset == seconds(14))
        #expect(clip.trimStart == seconds(2))
        #expect(clip.trimEnd == seconds(6))
    }

    /// 4 s of footage over 103 frames at 24 fps is 9600/103 %, which the
    /// timeline places exactly: the end is on its frame, not a hair off.
    @Test func anEdgeDraggedBetweenFramesLandsExactlyOnTheNearest() throws {
        var r = Retiming()
        // 10 s is frame 240; 7.4 frames past the clip's 4 s is nearest 7.
        let proposed = CMTimeAdd(seconds(14), CMTimeMultiplyByFloat64(r.frame, multiplier: 7.4))
        r.retime(.trailing, to: proposed)
        let clip = r.clip
        let end = CMTime(value: 343, timescale: 24)
        #expect(CMTimeCompare(clip.endOffset, end) == 0)
        #expect(near(clip.trimEnd, seconds(6)))
        #expect(clip.trimStart == seconds(2))
    }

    /// At 29.97 fps no frame is a whole number of nanoseconds or of any
    /// decimal unit; both edges still land exactly on frames, from a speed
    /// whose footage is within a tick of the clip's.
    @Test(arguments: [ClipEdge.leading, .trailing])
    func ntscEdgesLandExactlyOnFrames(edge: ClipEdge) throws {
        var r = Retiming(start: 10, trim: 2...6, frameRate: 29.97)
        let frame = r.frame
        let target = edge == .leading ? CMTimeMultiply(frame, multiplier: 333) : CMTimeMultiply(frame, multiplier: 451)
        let fixed = edge == .leading ? r.clip.endOffset : r.clip.startOffset
        r.retime(edge, to: target)
        let clip = r.clip
        let moved = edge == .leading ? clip.startOffset : clip.endOffset
        let stayed = edge == .leading ? clip.endOffset : clip.startOffset
        #expect(CMTimeCompare(moved, target) == 0)
        #expect(CMTimeCompare(stayed, fixed) == 0)
        #expect(CMTimeCompare(r.timeline.frameAligned(moved, .nearest), moved) == 0)
        #expect(near(clip.trimStart, seconds(2)))
        #expect(near(clip.trimEnd, seconds(6)))
        #expect(clip.isRetimed)
    }

    // MARK: Keyframed clips

    @Test func draggingTheStartOfAKeyframedClipRetimesOnlyUpToTheFirstKeyframe() throws {
        var r = Retiming()
        r.keyframeSpeed()
        let before = r.clip
        let firstKey = before.timelineTime(forSourceTime: seconds(3))
        let secondKey = before.timelineTime(forSourceTime: seconds(5))
        // The stretch 2...3 s played in 1 s; give it half a second.
        r.retime(.leading, to: CMTimeAdd(before.startOffset, seconds(0.5)))
        let clip = r.clip
        #expect(clip.startOffset == CMTimeAdd(before.startOffset, seconds(0.5)))
        #expect(clip.endOffset == before.endOffset)
        #expect(near(clip.timelineTime(forSourceTime: seconds(3)), firstKey))
        #expect(near(clip.timelineTime(forSourceTime: seconds(5)), secondKey))
        #expect(abs(clip.speed(atSource: seconds(2.5)) - 200) < 1e-6)
        #expect(clip.time.speed.keyframe(at: seconds(3))?.value == 100)
        #expect(clip.time.speed.keyframe(at: seconds(5))?.value == 200)
        #expect(abs(clip.speed(atSource: seconds(4)) - 150) < 1e-6)
        #expect(clip.trimStart == before.trimStart)
        #expect(clip.trimEnd == before.trimEnd)
    }

    @Test func draggingTheEndOfAKeyframedClipRetimesOnlyFromTheLastKeyframe() throws {
        var r = Retiming()
        r.keyframeSpeed()
        let before = r.clip
        let firstKey = before.timelineTime(forSourceTime: seconds(3))
        let secondKey = before.timelineTime(forSourceTime: seconds(5))
        // The stretch 5...6 s played in half a second at 200%; give it
        // about 1 s, which lands on the frame nearest.
        let end = r.timeline.frameAligned(CMTimeAdd(secondKey, seconds(1)), .nearest)
        r.retime(.trailing, to: CMTimeAdd(secondKey, seconds(1)))
        let clip = r.clip
        #expect(clip.startOffset == before.startOffset)
        #expect(CMTimeCompare(clip.endOffset, end) == 0)
        #expect(near(clip.timelineTime(forSourceTime: seconds(3)), firstKey))
        #expect(near(clip.timelineTime(forSourceTime: seconds(5)), secondKey))
        #expect(abs(clip.speed(atSource: seconds(5.5)) - 100) < 3)
        #expect(clip.time.speed.keyframe(at: seconds(5))?.value == 200)
        #expect(abs(clip.speed(atSource: seconds(4)) - 150) < 1e-6)
        #expect(clip.trimEnd == before.trimEnd)
    }

    /// When the keyframe before the stretch holds, the last keyframe's
    /// value sets only the stretch, so it is the one changed.
    @Test func aStretchAfterAHeldKeyframeChangesThatKeyframe() throws {
        var r = Retiming()
        r.edit { clip in
            clip.time.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: seconds(3), value: 100.0, hold: true),
                Keyframe(time: seconds(5), value: 200.0),
            ])
        }
        let before = r.clip
        let secondKey = before.timelineTime(forSourceTime: seconds(5))
        r.retime(.trailing, to: CMTimeAdd(secondKey, seconds(2)))
        let clip = r.clip
        #expect(clip.time.speed.keyframes.count == 2)
        #expect(abs((clip.time.speed.keyframe(at: seconds(5))?.value ?? 0) - 50) < 1e-3)
        #expect(near(clip.timelineTime(forSourceTime: seconds(5)), secondKey))
    }

    @Test func aKeyframedEdgeLandsExactlyOnAFrame() throws {
        var r = Retiming(frameRate: 29.97)
        r.keyframeSpeed()
        let target = CMTimeMultiply(r.frame, multiplier: 290)
        r.retime(.leading, to: target)
        #expect(CMTimeCompare(r.clip.startOffset, target) == 0)
    }

    // MARK: Bounds

    @Test func theNextClipStopsTheEnd() throws {
        var r = Retiming()
        _ = r.addNeighbor(at: 16, length: 2)
        r.retime(.trailing, to: seconds(20))
        #expect(r.clip.endOffset == seconds(16))
        #expect(r.clip.time.speed == AnimatedValue(200.0 / 3))
    }

    @Test func thePreviousClipAndZeroStopTheStart() throws {
        var r = Retiming(start: 2)
        r.retime(.leading, to: seconds(-3))
        #expect(r.clip.startOffset == .zero)
        var s = Retiming()
        _ = s.addNeighbor(at: 5, length: 3)
        s.retime(.leading, to: seconds(1))
        #expect(s.clip.startOffset == seconds(8))
    }

    @Test func noSlowerThanOnePercent() throws {
        var r = Retiming()
        r.retime(.trailing, to: seconds(5000))
        // 4 s of footage at 1% lasts 400 s.
        #expect(r.clip.endOffset == seconds(410))
        #expect(r.clip.time.speed == AnimatedValue(1))
    }

    @Test func noShorterThanAFrame() throws {
        var r = Retiming()
        r.retime(.leading, to: seconds(14))
        #expect(r.clip.placedDuration == r.frame)
        #expect(r.clip.endOffset == seconds(14))
    }

    /// 20 s of footage at 10 000% lasts 0.2 s, 4.8 frames: the end stops
    /// at the fifth frame, the nearest it can be without playing faster.
    @Test func noFasterThanTenThousandPercent() throws {
        var r = Retiming(start: 0, trim: 0...20)
        r.retime(.trailing, to: seconds(0.01))
        #expect(r.clip.placedDuration == CMTimeMultiply(r.frame, multiplier: 5))
        #expect(abs(r.clip.time.speed.value) <= ClipTime.speedRange.upperBound)
    }

    @Test func theOtherClipsStayWhereTheyAre() throws {
        var r = Retiming()
        let neighbor = r.addNeighbor(at: 15, length: 2)
        r.retime(.leading, to: seconds(11))
        let others = r.timeline.layer(id: r.layerID)!.clips.filter { $0.id == neighbor }
        #expect(others.first?.startOffset == seconds(15))
    }

    /// Nor do they with transitions at the clip's ends, joined or not, or
    /// in the edits that follow from one (the music, the transitions).
    @Test(arguments: [ClipEdge.leading, .trailing], [8.0, 11, 13, 19])
    func noOtherClipMovesWhenOneWithTransitionsIsRetimed(edge: ClipEdge, to time: Double) throws {
        var r = Retiming()
        let ids = [r.addNeighbor(at: 6, length: 4), r.addNeighbor(at: 14, length: 2), r.addNeighbor(at: 17, length: 2)]
        r.project.setTransition(.crossDissolve, at: .leading, of: r.clipID, in: r.timelineID, layer: r.layerID)
        r.project.setTransition(.crossDissolve, at: .leading, of: ids[1], in: r.timelineID, layer: r.layerID)
        r.project.setTransition(.crossDissolve, at: .trailing, of: ids[1], in: r.timelineID, layer: r.layerID)
        #expect(r.clip.transitionIn != nil)
        let before = r.project
        r.retime(edge, to: seconds(time))
        r.project.followMusic(from: before)
        _ = r.project.keepTransitionsWithinScenes(after: before, sceneTracks: [:])
        let starts = ids.map { id in r.timeline.layer(id: r.layerID)?.clips.first { $0.id == id }?.startOffset }
        #expect(starts == [seconds(6), seconds(14), seconds(17)])
    }

    // MARK: Direction and design

    @Test func aBackwardsClipStaysBackwards() throws {
        var r = Retiming()
        r.edit { $0.time.speed = AnimatedValue(-100) }
        r.retime(.trailing, to: seconds(18))
        #expect(r.clip.time.speed == AnimatedValue(-50))
        #expect(r.clip.isReversed)
        #expect(r.clip.trimStart == seconds(2))
        #expect(r.clip.trimEnd == seconds(6))
    }

    /// Backwards, the leading edge is the end of the footage, so the
    /// stretch it retimes runs from the last keyframe.
    @Test func aBackwardsKeyframedClipsStartRetimesFromItsLastKeyframe() throws {
        var r = Retiming()
        r.edit { clip in
            clip.time.speed = AnimatedValue(-100, keyframes: [
                Keyframe(time: seconds(3), value: -100.0),
                Keyframe(time: seconds(5), value: -200.0),
            ])
        }
        let before = r.clip
        let firstKey = before.timelineTime(forSourceTime: seconds(3))
        r.retime(.leading, to: CMTimeSubtract(before.startOffset, seconds(0.5)))
        let clip = r.clip
        #expect(clip.isReversed)
        #expect(clip.endOffset == before.endOffset)
        #expect(near(clip.timelineTime(forSourceTime: seconds(3)), firstKey))
        #expect(abs(clip.speed(atSource: seconds(5.5)) + 100) < 1e-3)
    }

    @Test func aRetimeClearsTheMotionDesignersDesign() throws {
        var r = Retiming()
        r.keyframeSpeed()
        r.edit { $0.time.design = MotionDesign(points: [.init(source: seconds(3))], speed: $0.time.speed) }
        r.retime(.trailing, to: seconds(17))
        #expect(r.clip.time.design == nil)
    }

    @Test func aDragBackWhereItWasChangesNothing() throws {
        var r = Retiming()
        r.keyframeSpeed()
        let before = r.clip
        #expect(r.resolved(.trailing, to: before.endOffset) == before)
    }

    @Test func soundModeAndStreamsCarryThrough() throws {
        var r = Retiming()
        r.edit { $0.time.sound = .changePitch }
        let streams = r.clip.streams
        r.retime(.trailing, to: seconds(12))
        #expect(r.clip.time.sound == .changePitch)
        #expect(r.clip.streams == streams)
    }

    // MARK: Music

    /// A clip following the music is attached again where it sits after a
    /// retime, as after a trim: its first frame on the song's moment under
    /// its new start. It goes on following the song.
    @Test func aRetimedClipFollowsTheMusicFromWhereItNowStarts() throws {
        var r = Retiming()
        let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(60), frameRate: 0, colorSpace: .rec709, codecName: "AAC")
        r.project.addMedia(song)
        var songClip = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(40))
        songClip.streams = .audio
        let musicLayer = TimelineLayer(customName: nil, kind: .music, clips: [songClip])
        var before = r.project
        r.project.timelines[0].layers.append(musicLayer)
        r.project.followMusic(from: before)
        #expect(r.clip.music?.songTime == seconds(10))

        before = r.project
        r.retime(.trailing, to: seconds(18))
        r.project.followMusic(from: before)
        #expect(r.clip.music?.songTime == seconds(10))

        before = r.project
        r.retime(.leading, to: seconds(12))
        r.project.followMusic(from: before)
        #expect(r.clip.music?.songTime == seconds(12))
        #expect(r.clip.endOffset == seconds(18))

        before = r.project
        r.project.updateClip(songClip.id, in: r.timelineID, layer: musicLayer.id) { $0.startOffset = seconds(1) }
        r.project.followMusic(from: before)
        #expect(r.clip.startOffset == seconds(13))
    }
}
