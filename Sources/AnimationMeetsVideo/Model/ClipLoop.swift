import CoreMedia
import Foundation

/// The part of its source a looped clip repeats, in its source time (see
/// docs/clip-loop.md). The clip's trims, speed and keyframes run on past
/// it, as they do past the end of a source that goes round by itself
/// (`SourceFold`), so an effect can last the whole loop: 10 frames looped
/// four times are trimmed from 0 to 40, with a loop of 0 to 10.
struct ClipLoop: Equatable, Sendable {
    /// Where an iteration starts: the first of its frames in the file,
    /// whichever way the clip plays.
    var start: CMTime
    /// How long an iteration is, more than zero.
    var length: CMTime

    /// The part of the source repeated.
    var range: CMTimeRange { CMTimeRange(start: start, duration: length) }

    /// How the clip's source time falls in that part, whatever the source
    /// itself does past its end.
    var fold: SourceFold { SourceFold(mode: .loop, length: length, loopStart: start) }
}

extension TimelineClip {
    /// The moment of its source the clip plays at `time` of its own source
    /// time: the same, unless it is looped. A source that goes round by
    /// itself isn't looked at (`EditingProject.sourceFold(of:)` does).
    func loopedTime(_ time: CMTime) -> CMTime {
        loop?.fold.nearest(time) ?? time
    }

    /// The part of its source the clip plays: its trims, or what of the
    /// loop they reach. For what goes by footage rather than by the clip's
    /// own time, such as which copies are made and what the browser
    /// underlines.
    var playedRange: CMTimeRange {
        let start = CMTimeMinimum(trimStart, trimEnd), end = CMTimeMaximum(trimStart, trimEnd)
        return loop?.fold.used(from: start, to: end) ?? CMTimeRange(start: start, end: end)
    }

    /// Every moment of the clip's source time that plays `time` of its
    /// source, in order: once an iteration for a looped clip, and `time`
    /// itself for any other. Some may be just outside its trims.
    func sourceTimes(playing time: CMTime) -> [CMTime] {
        guard let loop else { return [time] }
        guard loop.range.containsTime(time) else { return [] }
        return loop.fold.times(of: time, from: CMTimeMinimum(trimStart, trimEnd), to: CMTimeMaximum(trimStart, trimEnd))
    }
}
