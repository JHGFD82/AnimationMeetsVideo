import CoreMedia

/// The stretch of the timeline the playhead is held to while a designer
/// works on one clip: it can't be moved out of it, whichever way it is
/// moved, and playing stops at its end (`PlaybackModel.hold(playheadTo:)`).
/// Outside the clip there is nothing of what the designer changes to see.
/// See docs/timeline.md, "In the designers".
struct PlayheadHold: Equatable {
    let range: CMTimeRange
    let frame: CMTime
    /// The last place the playhead may be: the last frame, or `range`'s end
    /// too, the first frame after it, for a designer that times a move to
    /// that one.
    let last: CMTime

    init(_ range: CMTimeRange, frame: CMTime, withEnd: Bool = false) {
        self.range = range
        self.frame = frame
        lastFrame = CMTimeMaximum(range.start, CMTimeSubtract(range.end, frame))
        last = withEnd ? range.end : lastFrame
    }

    /// Where the last frame starts, which playing stops on.
    let lastFrame: CMTime

    /// `time`, or the nearest the playhead may be to it.
    func held(_ time: CMTime) -> CMTime {
        guard time.isNumeric else { return time }
        return CMTimeMaximum(range.start, CMTimeMinimum(time, last))
    }

    /// Whether playing forward from `time` starts over from the start, as
    /// at a timeline's end.
    func startsOver(from time: CMTime) -> Bool { !time.isNumeric || time >= lastFrame || time < range.start }

    /// Where playing that has come to `time` stops, if it does: on the last
    /// frame, or the first going backward. The player is heard from 30
    /// times a second, so with shorter frames it stops up to that much
    /// before, rather than show a frame from outside.
    func stop(at time: CMTime, forward: Bool) -> CMTime? {
        let near = CMTimeMaximum(frame, CMTime(value: 1, timescale: 30))
        if forward { return time >= CMTimeSubtract(range.end, near) ? lastFrame : nil }
        return time < CMTimeAdd(range.start, near) ? range.start : nil
    }
}
