import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

@Suite struct SnappingTests {
    private let clipA = UUID()
    private let clipB = UUID()

    private var targets: SnapTargets {
        SnapTargets(targets: [
            .init(time: .zero, ownerID: nil),
            .init(time: seconds(2), ownerID: clipA),
            .init(time: seconds(5), ownerID: clipA),
            .init(time: seconds(8), ownerID: clipB),
            .init(time: seconds(6), ownerID: nil),
        ])
    }

    @Test func snapsToTheNearestTargetWithinTheTolerance() {
        #expect(targets.nearest(to: seconds(5.2), within: seconds(0.3)) == seconds(5))
        #expect(targets.nearest(to: seconds(5.6), within: seconds(0.5)) == seconds(6))
        #expect(targets.nearest(to: seconds(3.5), within: seconds(0.3)) == nil)
    }

    @Test func aClipDoesNotSnapToItsOwnEdges() {
        #expect(targets.nearest(to: seconds(2.1), within: seconds(0.3), excluding: clipA) == nil)
        #expect(targets.nearest(to: seconds(7.9), within: seconds(0.3), excluding: clipA) == seconds(8))
    }

    @Test func aMovedSpanSnapsByWhicheverEndIsNearer() {
        let byStart = targets.snappedStart(seconds(2.2), duration: seconds(1), within: seconds(0.3))
        #expect(byStart?.start == seconds(2) && byStart?.target == seconds(2))
        // Start 0.3 s from 2, end 0.1 s from 8: the end wins.
        let byEnd = targets.snappedStart(seconds(1.7), duration: seconds(6.2), within: seconds(0.3))
        #expect(byEnd?.target == seconds(8))
        #expect(byEnd?.start == seconds(1.8))
        #expect(targets.snappedStart(seconds(3.4), duration: seconds(1), within: seconds(0.3)) == nil)
        #expect(targets.snappedStart(seconds(2.1), duration: seconds(1), within: seconds(0.3), excluding: clipA) == nil)
    }

    @Test func targetsComeFromEveryLayerThePlayheadAndMarkers() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(name: "Clip", kind: .video, url: nil, duration: seconds(4), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        _ = project.importClip(media, intoTimeline: t)
        let placed = project.importClip(media, intoTimeline: t)
        let second = try #require(placed)
        project.moveClip(second.clipID, in: t, layer: second.layerID, to: seconds(10))

        let times = Set(project.snapTargets(in: t, playhead: seconds(7), markers: [seconds(1.5)]).targets.map(\.time.seconds))

        #expect(times == [0, 4, 10, 14, 7, 1.5])
    }

    /// A framed snap to a beat takes the frame the beat goes on: the one it
    /// falls in, or the next for one in its last fifth; to anything else, and unframed,
    /// it takes the target itself.
    @Test func aFramedSnapToABeatTakesTheFrameItGoesOn() {
        let frame = CMTime(value: 1, timescale: 24)
        let early = CMTime(value: 24 * 1000 + 100, timescale: 24_000), late = CMTime(value: 48 * 1000 - 300, timescale: 24_000)
        let last = CMTime(value: 72 * 1000 + 900, timescale: 24_000)
        let edge = CMTime(value: 3, timescale: 1)
        let snap = SnapTargets(targets: [
            .init(time: early, ownerID: nil, isBeat: true),
            .init(time: late, ownerID: nil, isBeat: true),
            .init(time: last, ownerID: nil, isBeat: true),
            .init(time: edge, ownerID: clipA),
        ], frame: frame)
        let window = seconds(0.2)
        #expect(snap.nearest(to: early, within: window, framed: true) == CMTime(value: 24, timescale: 24))
        #expect(snap.nearest(to: late, within: window, framed: true) == CMTime(value: 47, timescale: 24))
        #expect(snap.nearest(to: last, within: window, framed: true) == CMTime(value: 73, timescale: 24))
        #expect(snap.nearest(to: late, within: window) == late)
        #expect(snap.nearest(to: edge, within: window, framed: true) == edge)
        // A span snapping by its end puts the end on the frame.
        let span = snap.snappedStart(seconds(1.5), duration: seconds(0.5), within: window, framed: true)
        #expect(span?.target == CMTime(value: 47, timescale: 24))
        // Without a frame length, there is nothing to put it on.
        #expect(SnapTargets(targets: snap.targets).nearest(to: late, within: window, framed: true) == late)
        #expect(snap != SnapTargets(targets: snap.targets, frame: CMTime(value: 1, timescale: 30)))
    }

    /// A clip with pictures moved to snap to a beat starts up to 80% of a
    /// frame before it or 20% after, for a beat anywhere in a frame, at
    /// whole and NTSC rates; a sound clip starts on the beat to the sample.
    @Test(arguments: [CMTime(value: 1, timescale: 24), CMTime(value: 1001, timescale: 24_000)])
    func clipsSnappedToABeatCutOnTheFrameItGoesOn(frame: CMTime) throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameRate = Double(frame.timescale) / Double(frame.value)
        let video = MediaClip(name: "Clip", kind: .video, url: nil, duration: seconds(1), frameRate: project.timelines[0].frameRate, colorSpace: .rec709, codecName: "ProRes 422")
        var audio = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(1), frameRate: 0, colorSpace: .rec709, codecName: "PCM")
        audio.hasAudio = true
        let importedPictures = project.importClip(video, intoTimeline: t)
        let pictures = try #require(importedPictures)
        let importedSound = project.importClip(audio, intoTimeline: t)
        let sound = try #require(importedSound)
        let frameSeconds = frame.seconds
        for step in 0..<40 {
            // Beats at 22,050 Hz, as detection gives them, across a frame.
            let beatSeconds = 3 + (Double(step) + 0.5) / 40 * frameSeconds
            let beat = CMTime(value: Int64((beatSeconds * 22_050).rounded()), timescale: 22_050)
            // Only the beat: the other clip's edges, near it, are targets too.
            let all = project.snapTargets(in: t, playhead: nil, markers: [beat])
            let snap = SnapTargets(targets: all.targets.filter(\.isBeat), frame: all.frame)
            for placed in [pictures, sound] {
                let clip = try #require(project.timelines[0].layers.first { $0.id == placed.layerID }?.clips.first)
                let framed = project.isFrameLocked(clip)
                let start = try #require(snap.snappedStart(
                    CMTimeAdd(beat, seconds(0.01)), duration: clip.placedDuration, within: seconds(0.1), excluding: clip.id, framed: framed
                ))
                project.moveClip(placed.clipID, in: t, layer: placed.layerID, to: start.start)
                let landed = try #require(project.timelines[0].layers.first { $0.id == placed.layerID }?.clips.first).startOffset
                let error = CMTimeSubtract(landed, beat).seconds
                if framed {
                    #expect(error < 0.201 * frameSeconds && error > -0.801 * frameSeconds, "beat \(beatSeconds): cut \(error * 1000) ms from it")
                } else {
                    #expect(abs(error) <= 1 / 48_000, "beat \(beatSeconds): sound \(error * 1000) ms from it")
                }
            }
        }
    }

    /// A live playhead is snapped to where it is when asked, and moving it
    /// doesn't make the targets compare as changed, so timeline rows aren't
    /// redrawn as the playhead moves.
    @Test func aLivePlayheadSnapsWhereItIsNowWithoutChangingTheTargets() {
        let playhead = LivePlayhead()
        playhead.time = seconds(3)
        let before = SnapTargets(targets: targets.targets, playhead: playhead)
        #expect(before.nearest(to: seconds(3.1), within: seconds(0.3)) == seconds(3))

        playhead.time = seconds(4)
        let after = SnapTargets(targets: targets.targets, playhead: playhead)
        #expect(before == after)
        #expect(before.nearest(to: seconds(3.1), within: seconds(0.3)) == nil)
        #expect(before.nearest(to: seconds(4.2), within: seconds(0.3)) == seconds(4))
        #expect(before != SnapTargets(targets: targets.targets, playhead: LivePlayhead()))
    }
}
