import CoreMedia
import Foundation

/// Which frame a beat goes on. Nearly every beat falls between two frames,
/// and what lands on frames (a cut, a pulse of keyframes) has to take one
/// of them: the frame the beat falls in while the beat is within
/// `threshold` of that frame's length, and the next one past it.
///
/// One rule for the project (Project Settings), asked by everything that
/// puts a beat on a frame, so the ruler's triangles point where a clip
/// snaps and a Beat Keys pulse goes. Sound isn't framed: it lands on the
/// beat itself, and the beat tick is heard there.
struct BeatFraming: Equatable, Sendable {
    /// Mostly the frame on screen as the beat is heard, since picture after
    /// sound is noticed far sooner than picture before it; but a beat in
    /// the frame's last fifth is so near the next that a whole frame early
    /// shows more than a sliver late.
    static let defaultThreshold = 0.8

    /// The share of a frame, from its start, in which a beat goes on that
    /// frame: 0.5 is the nearest frame, 1 always the one it falls in.
    var threshold: Double {
        didSet { threshold = threshold.clamped(between: 0, and: 1) }
    }

    init(threshold: Double = BeatFraming.defaultThreshold) {
        self.threshold = threshold.clamped(between: 0, and: 1)
    }

    /// A beat this near a frame, in frames, is on it: beats come in ticks
    /// of the sound's rate, which NTSC frames don't fall on exactly.
    static let onFrame = 0.001

    /// The whole frame a beat `frames` frames in goes on.
    func wholeFrame(_ frames: Double) -> Double {
        let nearest = frames.rounded()
        if abs(frames - nearest) <= Self.onFrame { return nearest }
        let fallsIn = frames.rounded(.down)
        return frames - fallsIn <= threshold + 1e-9 ? fallsIn : fallsIn + 1
    }

    /// The start of the frame a beat at `time` goes on, on the grid of
    /// frames `frame` long that starts at zero, in exact frame counts.
    func frameTime(of time: CMTime, toFramesOf frame: CMTime) -> CMTime {
        guard time.isNumeric, frame.isNumeric, frame > .zero else { return time }
        let index = Int64(wholeFrame(time.seconds / frame.seconds))
        return CMTime(value: index * frame.value, timescale: frame.timescale)
    }
}
