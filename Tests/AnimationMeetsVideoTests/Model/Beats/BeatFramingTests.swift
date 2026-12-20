import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The one rule for which frame a beat goes on, and that everything that
/// puts a beat on a frame follows it.
@Suite struct BeatFramingTests {
    @Test func aBeatGoesOnTheFrameItFallsInUntilPastTheThreshold() {
        let framing = BeatFraming()
        #expect(framing.threshold == 0.8)
        #expect(framing.wholeFrame(14) == 14)
        #expect(framing.wholeFrame(14.5) == 14)
        #expect(framing.wholeFrame(14.79) == 14)
        #expect(framing.wholeFrame(14.8) == 14)
        #expect(framing.wholeFrame(14.81) == 15)
        // Before zero too, as a beat before a clip's start is.
        #expect(framing.wholeFrame(-0.1) == 0)
        #expect(framing.wholeFrame(-0.5) == -1)
    }

    @Test func theEndsOfTheThresholdAreAlwaysBeforeAndAlwaysAfter() {
        let before = BeatFraming(threshold: 1), after = BeatFraming(threshold: 0)
        #expect(before.wholeFrame(3.99) == 3)
        #expect(after.wholeFrame(3.01) == 4)
        // A beat on a frame stays there, a tick's rounding off it included.
        for framing in [before, after] {
            #expect(framing.wholeFrame(3) == 3)
            #expect(framing.wholeFrame(2.9999) == 3)
            #expect(framing.wholeFrame(3.0001) == 3)
        }
        #expect(BeatFraming(threshold: 7).threshold == 1)
        #expect(BeatFraming(threshold: -1).threshold == 0)
    }

    /// The ruler's triangle and the frame grid's wash point at the very
    /// frame a cut snaps to, for a beat anywhere in a frame, at whole and
    /// NTSC rates and other thresholds.
    @Test(arguments: [24.0, 23.976, 29.97, 60], [0.0, 0.5, 0.8, 1])
    func theTrianglePointsWhereAClipSnaps(rate: Double, threshold: Double) throws {
        let frame = Timeline.frameDuration(for: rate)
        let framing = BeatFraming(threshold: threshold)
        for step in 0..<40 {
            let seconds = (3000 + (Double(step) + 0.5) / 40) * frame.seconds
            let beat = CMTime(value: Int64((seconds * 22_050).rounded()), timescale: 22_050)
            let snap = SnapTargets(targets: [.init(time: beat, ownerID: nil, isBeat: true)], frame: frame, framing: framing)
            let snapped = snap.nearest(to: beat, within: CMTime(value: 1, timescale: 10), framed: true)
            let landed = try #require(snapped)
            let pointed = FrameGridOverlay.frame(ofBeatAt: beat.seconds, frameSeconds: frame.seconds, framing: framing)
            #expect(abs(landed.seconds - (pointed ?? beat.seconds)) < frame.seconds * 0.002, "step \(step)")
        }
    }

    @Test func snapTargetsTakeTheProjectsFraming() {
        var project = EditingProject.empty
        project.beatFraming = BeatFraming(threshold: 0.3)
        let targets = project.snapTargets(in: project.rootTimelineID, playhead: nil, markers: [])
        #expect(targets.framing.threshold == 0.3)
        project.beatFraming = BeatFraming()
        #expect(project.snapTargets(in: project.rootTimelineID, playhead: nil, markers: []) != targets)
    }
}
