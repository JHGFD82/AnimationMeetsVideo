import CoreMedia
import Foundation

// Where a song is sung, corrected by the person (docs/project-music.md,
// "Where the singing is"): what is found by listening is often a little
// early or late, or bridges a short break. The first correction takes a
// copy of all that was found; from then on the song has the person's.

/// What a clip's menu and VoiceOver do to its singing at the playhead, in
/// place of dragging on the marks.
enum SingingCommand: CaseIterable {
    /// The singing under the playhead starts there; in a gap, a new
    /// stretch does.
    case start
    /// The singing under the playhead ends there; in a gap, the stretch
    /// before it goes on to there.
    case end
    /// A break in the singing starts at the playhead.
    case pause
    /// The stretch under the playhead isn't sung.
    case remove

    var name: String {
        switch self {
        case .start: "Start Singing at Playhead"
        case .end: "End Singing at Playhead"
        case .pause: "Break in Singing at Playhead"
        case .remove: "Not Sung at Playhead"
        }
    }
}

extension SungRanges {
    /// Seconds. What an edit leaves shorter than this is gone.
    static let shortest = 0.05
    /// How long a stretch or a break made at the playhead is, until its
    /// other end is set.
    static let madeLength = 1.0

    func adding(_ range: ClosedRange<Double>) -> SungRanges { SungRanges(ranges + [range]) }

    func removing(_ cut: ClosedRange<Double>) -> SungRanges {
        SungRanges(ranges.flatMap { range -> [ClosedRange<Double>] in
            guard range.overlaps(cut) else { return [range] }
            var left: [ClosedRange<Double>] = []
            if range.lowerBound < cut.lowerBound { left.append(range.lowerBound...cut.lowerBound) }
            if cut.upperBound < range.upperBound { left.append(cut.upperBound...range.upperBound) }
            return left.filter { $0.upperBound - $0.lowerBound >= Self.shortest }
        })
    }

    /// The singing after `command` at `time`, in seconds of the file; the
    /// same when there is nothing there for it to do. `backwards` is for a
    /// clip that plays so, whose singing starts where the file's ends.
    func applying(_ command: SingingCommand, at time: Double, backwards: Bool = false) -> SungRanges {
        if backwards { return mirrored.applying(command, at: -time).mirrored }
        let under = ranges.first { $0.lowerBound <= time && time < $0.upperBound }
        switch command {
        case .start:
            if let under { return under.lowerBound < time ? removing(under.lowerBound...time) : self }
            let next = ranges.first { $0.lowerBound > time }?.lowerBound ?? .infinity
            return adding(time...min(time + Self.madeLength, next))
        case .end:
            if let under { return under.lowerBound < time ? removing(time...under.upperBound) : self }
            guard let before = ranges.last(where: { $0.upperBound < time }) else { return self }
            return adding(before.upperBound...time)
        case .pause:
            return under.map { removing(time...min(time + Self.madeLength, $0.upperBound)) } ?? self
        case .remove:
            return under.map { under in SungRanges(ranges.filter { $0 != under }) } ?? self
        }
    }

    private var mirrored: SungRanges { SungRanges(ranges.map { -$0.upperBound ... -$0.lowerBound }) }
}

/// One drag on a song's marks: from near the end of a stretch it moves that
/// end, from a gap it marks what it covers as sung, and from inside a
/// stretch it clears what it covers. Times are seconds of the file.
enum SungStroke: Equatable {
    case moveStart(of: ClosedRange<Double>)
    case moveEnd(of: ClosedRange<Double>)
    case mark(from: Double)
    case clear(from: Double)

    var movesEnd: Bool {
        switch self {
        case .moveStart, .moveEnd: true
        case .mark, .clear: false
        }
    }

    /// The drag begun at `time`, where `near` are the stretches of the file
    /// shown within reach of the pointer.
    init(at time: Double, near: [ClosedRange<Double>], in sung: SungRanges) {
        var nearest: (stroke: SungStroke, distance: Double)?
        for range in sung.ranges {
            for (end, stroke) in [(range.lowerBound, SungStroke.moveStart(of: range)), (range.upperBound, .moveEnd(of: range))]
            where near.contains(where: { $0.contains(end) }) && abs(end - time) < nearest?.distance ?? .infinity {
                nearest = (stroke, abs(end - time))
            }
        }
        self = nearest?.stroke ?? (sung.ranges.contains { $0.contains(time) } ? .clear(from: time) : .mark(from: time))
    }

    /// The singing with the drag at `time`, from `sung` as it was when the
    /// drag began. An end dragged past the stretch's other end takes the
    /// stretch away, and one dragged into another stretch joins them.
    func result(of sung: SungRanges, at time: Double) -> SungRanges {
        func others(than range: ClosedRange<Double>) -> SungRanges { SungRanges(sung.ranges.filter { $0 != range }) }
        switch self {
        case .moveStart(let range):
            let left = others(than: range)
            return range.upperBound - time >= SungRanges.shortest ? left.adding(time...range.upperBound) : left
        case .moveEnd(let range):
            let left = others(than: range)
            return time - range.lowerBound >= SungRanges.shortest ? left.adding(range.lowerBound...time) : left
        case .mark(let from):
            return abs(time - from) >= SungRanges.shortest ? sung.adding(min(from, time)...max(from, time)) : sung
        case .clear(let from):
            return abs(time - from) >= SungRanges.shortest ? sung.removing(min(from, time)...max(from, time)) : sung
        }
    }
}

extension MediaClip {
    /// The person's corrections of where it is sung, in the file's own
    /// time; nil when there are none.
    var correctedSinging: SungRanges? {
        sungEdits.map { edits in
            SungRanges(edits.map { fileTime(forSourceTime: $0.start).seconds...fileTime(forSourceTime: $0.end).seconds })
        }
    }

    /// Takes `sung`, in the file's own time, as the person's word on where
    /// it is sung; nil goes back to what listening finds.
    mutating func correctSinging(_ sung: SungRanges?) {
        let whole = CMTimeRange(start: .zero, end: sourceEnd)
        sungEdits = sung.map { sung in
            TimeRanges.union(sung.ranges.map { range in
                let start = CMTime(seconds: range.lowerBound, preferredTimescale: 48_000), end = CMTime(seconds: range.upperBound, preferredTimescale: 48_000)
                return TimeRanges.clamp(CMTimeRange(start: start - alignmentOffset, end: end - alignmentOffset), to: whole)
            })
        }
    }
}

extension EditingProject {
    /// Corrects where a song is sung, in every clip of it; nil goes back to
    /// what listening finds.
    mutating func correctSinging(_ sung: SungRanges?, ofAsset id: UUID) {
        guard let index = clips.firstIndex(id: id) else { return }
        clips[index].correctSinging(sung)
    }
}
