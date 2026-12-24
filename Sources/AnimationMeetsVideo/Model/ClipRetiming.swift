import CoreMedia
import Foundation

// The Retime tool (docs/timeline.md, "Retime"): dragging a clip's edge
// changes how fast it plays rather than how much of its footage it plays.

/// One end of a clip on the timeline.
enum ClipEdge: Sendable, Equatable {
    case leading, trailing
}

extension EditingProject {
    /// The clip after the Retime tool drags its `edge` toward the timeline
    /// time `proposedEdge`. The other edge stays put and the clip keeps the
    /// footage it plays, playing it faster or slower to fill its new length:
    ///
    /// - With no speed keyframes the whole clip takes one new speed.
    /// - With speed keyframes, only the stretch of footage from the dragged
    ///   edge to the nearest keyframe inside the clip changes, and it plays
    ///   at one steady speed. Every keyframe keeps its value, so the rest of
    ///   the clip plays as it did and stays where it was on the timeline.
    ///   With no keyframe inside the clip, that stretch is all of it.
    ///
    /// The edge lands on the timeline's frames (on the audio grid for
    /// sound), and the speed is worked out from that frame, so the clip
    /// ends exactly on it rather than a hair either side (F164). It is
    /// bounded like a trim, by its neighbours, zero and the minimum length,
    /// and by `ClipTime.speedRange` for the stretch that changes. A speed
    /// the Motion Designer wrote no longer is that speed afterwards, so its
    /// design is cleared. Nil when no length fits.
    ///
    /// A looped clip has every iteration retimed alike, and grows at its
    /// other end too (`resolvedLoopRetime`).
    func resolvedRetime(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime
    ) -> TimelineClip? {
        guard let (timeline, clip, others) = placementContext(id, in: timelineID, layer: layerID) else { return nil }
        if clip.loop != nil {
            return resolvedLoopRetime(of: clip, in: timeline, layer: layerID, among: others, edge: edge, to: proposedEdge)
        }
        guard let retime = ClipRetime(clip, edge: edge) else { return nil }
        // An edge left where it is changes nothing, even off a frame.
        if CMTimeCompare(proposedEdge, edge == .leading ? clip.startOffset : clip.endOffset) == 0 { return clip }
        let locked = isFrameLocked(clip)
        let lengths = retime.lengths
        let minimum = minimumDuration(of: clip, in: timeline)
        var lowest: CMTime, highest: CMTime
        switch edge {
        case .leading:
            let end = clip.endOffset
            lowest = CMTimeMaximum(timeline.layer(id: layerID)?.earliestStart ?? .zero, CMTimeSubtract(end, lengths.longest))
            if let previousEnd = others.filter({ $0.endOffset <= clip.startOffset }).map(\.endOffset).max() {
                lowest = CMTimeMaximum(lowest, previousEnd)
            }
            highest = CMTimeSubtract(end, CMTimeMaximum(minimum, lengths.shortest))
        case .trailing:
            let start = clip.startOffset
            lowest = CMTimeAdd(start, CMTimeMaximum(minimum, lengths.shortest))
            highest = CMTimeAdd(start, lengths.longest)
            if let nextStart = others.filter({ $0.startOffset >= clip.endOffset }).map(\.startOffset).min() {
                highest = CMTimeMinimum(highest, nextStart)
            }
        }
        let lower = timeline.placementTime(lowest, .up, frameLocked: locked)
        let upper = timeline.placementTime(highest, .down, frameLocked: locked)
        guard upper >= lower else { return nil }

        let wanted = CMTimeMinimum(CMTimeMaximum(timeline.placementTime(proposedEdge, .nearest, frameLocked: locked), lower), upper)
        let length = edge == .leading ? CMTimeSubtract(clip.endOffset, wanted) : CMTimeSubtract(wanted, clip.startOffset)
        if CMTimeCompare(length, clip.placedDuration) == 0 { return clip }
        guard var retimed = retime.lasting(length, accepting: { fitsFootage($0) }) else { return nil }
        // The fixed edge stays exactly where it was.
        if edge == .leading { retimed.startOffset = CMTimeSubtract(clip.endOffset, retimed.placedDuration) }
        retimed.time.design = nil
        return retimed
    }

    /// Retimes a clip by dragging an edge with the Retime tool; see
    /// `resolvedRetime`. Nothing else on the layer moves.
    mutating func retimeClip(_ id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime) {
        guard let retimed = resolvedRetime(of: id, in: timelineID, layer: layerID, edge: edge, to: proposedEdge) else { return }
        updateClip(id, in: timelineID, layer: layerID) { if $0 != retimed { $0 = retimed } }
    }
}

/// How a retime of one edge rewrites a clip's speed: which stretch of its
/// footage takes the new speed, and how long the clip lasts for a speed.
struct ClipRetime {
    let clip: TimelineClip
    /// Whether the dragged edge is at the start of the trim in the source:
    /// the leading edge forwards, the trailing one backwards.
    let atTrimStart: Bool
    /// The source seconds that take the new speed.
    let stretch: Double
    /// The timeline seconds the rest of the clip lasts, whatever the speed.
    let rest: Double

    /// A tick of the grid a ramp's times are kept on: where a stretch at
    /// the end of the trim begins, after the keyframe before it.
    static let step = CMTime(value: 1, timescale: 240_000)

    init?(_ clip: TimelineClip, edge: ClipEdge) {
        self.clip = clip
        atTrimStart = (edge == .leading) != clip.isReversed
        guard clip.trimEnd > clip.trimStart else { return nil }
        guard clip.time.speed.isAnimated else {
            stretch = CMTimeSubtract(clip.trimEnd, clip.trimStart).seconds
            rest = 0
            return
        }
        guard let probe = Self.speed(of: clip, atTrimStart: atTrimStart, size: 100) else { return nil }
        let begins = probe.begins
        let ends = probe.ends
        stretch = CMTimeSubtract(ends, begins).seconds
        var shaped = clip
        shaped.time.speed = probe.speed
        rest = shaped.timelineLength(ofSource: clip.trimStart, to: begins).seconds
            + shaped.timelineLength(ofSource: ends, to: clip.trimEnd).seconds
    }

    /// The shortest and longest the clip can be: the stretch at the fastest
    /// and slowest speeds allowed. A steady clip's are exact; a ramp's are a
    /// hair inside, so rounding onto a frame can't ask for a speed just
    /// outside.
    var lengths: (shortest: CMTime, longest: CMTime) {
        if !clip.time.speed.isAnimated {
            let footage = CMTimeSubtract(clip.trimEnd, clip.trimStart)
            let fastest = Int32(ClipTime.speedRange.upperBound), slowest = Int32(ClipTime.speedRange.lowerBound)
            return (CMTimeMultiplyByRatio(footage, multiplier: 100, divisor: fastest),
                    CMTimeMultiplyByRatio(footage, multiplier: 100, divisor: slowest))
        }
        let shortest = rest + stretch * 100 / ClipTime.speedRange.upperBound
        let longest = rest + stretch * 100 / ClipTime.speedRange.lowerBound
        return (Self.time(shortest * (1 + 1e-9)), Self.time(longest * (1 - 1e-9)))
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 240_000)
    }

    /// The speed with the stretch at the dragged end of the trim playing
    /// steadily at `size` percent (in the clip's direction), and where that
    /// stretch begins and ends in the source. Every keyframe keeps its
    /// value, so nothing outside the stretch changes:
    ///
    /// - At the start of the trim the stretch runs to the first keyframe
    ///   inside it (or the end): a hold keyframe at the trim's start sets
    ///   it, as nothing before the trim plays.
    /// - At the end it runs from the last keyframe inside the trim. That
    ///   keyframe's value still ends the curve before it, so it holds, and
    ///   the new speed starts a tick later; unless the keyframe before it
    ///   holds too, when its value sets only the stretch and is changed.
    static func speed(
        of clip: TimelineClip, atTrimStart: Bool, size: Double
    ) -> (speed: AnimatedValue<Double>, begins: CMTime, ends: CMTime)? {
        let value = clip.isReversed ? -size : size
        var keys = clip.time.speed.keyframes
        let inner = keys.filter { $0.time > clip.trimStart && $0.time < clip.trimEnd }
        guard !keys.isEmpty else { return (AnimatedValue(value), clip.trimStart, clip.trimEnd) }
        if atTrimStart || inner.isEmpty {
            keys.append(Keyframe(time: clip.trimStart, value: value, hold: true))
            return (AnimatedValue(clip.time.speed.value, keyframes: keys), clip.trimStart, inner.first?.time ?? clip.trimEnd)
        }
        guard let last = inner.last, let index = keys.firstIndex(where: { $0.time == last.time }) else { return nil }
        if index > 0, keys[index - 1].hold {
            keys[index].value = value
            keys[index].hold = true
            return (AnimatedValue(clip.time.speed.value, keyframes: keys), last.time, clip.trimEnd)
        }
        let begins = CMTimeAdd(last.time, step)
        guard begins < clip.trimEnd else { return nil }
        keys[index].hold = true
        keys.append(Keyframe(time: begins, value: value, hold: true))
        return (AnimatedValue(clip.time.speed.value, keyframes: keys), begins, clip.trimEnd)
    }

    /// The clip lasting exactly `length` on the timeline, or as near as
    /// rounding allows, with the stretch retimed; nil if no speed allowed
    /// makes it. `accepting` says whether a trim is inside the footage.
    func lasting(_ length: CMTime, accepting: (TimelineClip) -> Bool) -> TimelineClip? {
        guard length > .zero, stretch > 0 else { return nil }
        // What either leaves to rounding, the trim's end makes up.
        let retimed = clip.time.speed.isAnimated ? ramped(lasting: length) : steady(lasting: length, accepting: accepting)
        return retimed?.settled(lasting: length)
    }

    // MARK: A steady clip

    /// A steady clip at the speed that fills `length` with its footage. A
    /// percentage that is a ratio of integers places the clip exactly
    /// (`TimelineClip.scaled`), and a Double one only to the nanosecond,
    /// where a frame at 24 fps never falls. So the speed is the first
    /// convergent of the ideal ratio whose footage for `length` is within a
    /// tick of the clip's: the trim's moving end shifts by at most that, too
    /// little to show another moment, and the edge lands on its frame.
    private func steady(lasting length: CMTime, accepting: (TimelineClip) -> Bool) -> TimelineClip? {
        let footage = CMTimeSubtract(clip.trimEnd, clip.trimStart)
        let ideal = 100 * footage.seconds / length.seconds
        let allowed = ClipTime.speedRange
        guard ideal >= allowed.lowerBound * (1 - 1e-9), ideal <= allowed.upperBound * (1 + 1e-9) else { return nil }
        let sign: Double = clip.isReversed ? -1 : 1
        for (numerator, denominator) in Self.convergents(of: ideal, maxDenominator: 10_000) {
            let size = Double(numerator) / Double(denominator)
            guard allowed.contains(size), numerator <= Int64(Int32.max), 100 * denominator <= Int64(Int32.max) else { continue }
            let played = CMTimeMultiplyByRatio(length, multiplier: Int32(numerator), divisor: Int32(100 * denominator))
            guard CMTimeAbsoluteValue(CMTimeSubtract(played, footage)) <= Self.step else { continue }
            var retimed = clip
            retimed.time.speed = AnimatedValue(sign * size)
            if atTrimStart { retimed.trimStart = CMTimeSubtract(clip.trimEnd, played) } else { retimed.trimEnd = CMTimeAdd(clip.trimStart, played) }
            if CMTimeCompare(retimed.placedDuration, length) == 0, accepting(retimed) { return retimed }
        }
        // No ratio close enough: the ideal speed, a hair off the grid.
        var retimed = clip
        retimed.time.speed = AnimatedValue(sign * ideal.clamped(between: allowed.lowerBound, and: allowed.upperBound))
        return retimed
    }

    /// The convergents of `value`'s continued fraction, as numerator and
    /// denominator, up to the denominator given: each the closest fraction
    /// for its size of denominator.
    static func convergents(of value: Double, maxDenominator: Int64) -> [(Int64, Int64)] {
        guard value.isFinite, value > 0, value < 1e9 else { return [] }
        var result: [(Int64, Int64)] = []
        var (h0, h1): (Int64, Int64) = (0, 1)
        var (k0, k1): (Int64, Int64) = (1, 0)
        var rest = value
        for _ in 0..<40 {
            let whole = rest.rounded(.down)
            guard whole < 1e12 else { break }
            let a = Int64(whole)
            (h0, h1) = (h1, a * h1 + h0)
            (k0, k1) = (k1, a * k1 + k0)
            guard k1 <= maxDenominator else { break }
            result.append((h1, k1))
            let fractional = rest - whole
            guard fractional > 1e-15 else { break }
            rest = 1 / fractional
        }
        return result
    }

    // MARK: A keyframed clip

    /// A keyframed clip with the stretch at the speed that makes it last
    /// `length`. A ramp's length is kept to 1/240000 s, on which every
    /// common frame rate's frames fall, so the speed is narrowed until the
    /// length rounds to `length` exactly. It falls as the speed rises.
    private func ramped(lasting length: CMTime) -> TimelineClip? {
        let target = length.seconds
        guard target > rest else { return nil }
        let allowed = ClipTime.speedRange
        func placed(_ size: Double) -> TimelineClip? {
            guard let made = Self.speed(of: clip, atTrimStart: atTrimStart, size: size) else { return nil }
            var retimed = clip
            retimed.time.speed = made.speed
            return retimed
        }
        let guess = (100 * stretch / (target - rest)).clamped(between: allowed.lowerBound, and: allowed.upperBound)
        guard var best = placed(guess) else { return nil }
        if CMTimeCompare(best.placedDuration, length) == 0 { return best }
        // In log space, from a bracket just around the guess when it holds.
        var low = log(max(allowed.lowerBound, guess * 0.999)), high = log(min(allowed.upperBound, guess * 1.001))
        if let slow = placed(exp(low)), let fast = placed(exp(high)),
           !(slow.placedDuration >= length && fast.placedDuration <= length) {
            low = log(allowed.lowerBound)
            high = log(allowed.upperBound)
        }
        var bestMiss = abs(best.placedDuration.seconds - target)
        for _ in 0..<80 {
            let middle = (low + high) / 2
            guard let tried = placed(exp(middle)) else { return nil }
            let comparison = CMTimeCompare(tried.placedDuration, length)
            if comparison == 0 { return tried }
            let miss = abs(tried.placedDuration.seconds - target)
            if miss < bestMiss { best = tried; bestMiss = miss }
            // Too long: play faster.
            if comparison > 0 { low = middle } else { high = middle }
            if high - low < 1e-15 { break }
        }
        return best
    }
}
