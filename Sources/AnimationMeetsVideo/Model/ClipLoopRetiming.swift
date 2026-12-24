import CoreMedia
import Foundation

// A looped clip's speed (docs/clip-loop.md): every iteration plays alike,
// so what is retimed is one iteration, and the clip is as many as it was.

extension EditingProject {
    /// A looped clip after the Retime tool drags its `edge` toward the
    /// timeline time `proposedEdge`. Every iteration takes the same new
    /// length, by the rules of `resolvedRetime` for one alone, and the clip
    /// plays as many of them as it did.
    ///
    /// The loop point that stays put is the nearest to the edge with at
    /// least a whole iteration between them, so the edge follows the pointer
    /// by about one iteration's change, and the rest comes out at the other
    /// end: of 4 iterations of 10 frames, the end drawn out by 2 makes 4 of
    /// 12, starting 6 frames earlier. With no such point the other end stays
    /// put, as on an ordinary clip.
    ///
    /// An iteration is a whole number of frames for a clip with pictures. It
    /// stops where either end meets a neighbour or the start of the layer,
    /// and at the speeds allowed. Keyframes keep to the footage they are on.
    /// Nil when no length fits.
    func resolvedLoopRetime(
        of clip: TimelineClip, in timeline: Timeline, layer layerID: UUID, among others: [TimelineClip], edge: ClipEdge, to proposedEdge: CMTime
    ) -> TimelineClip? {
        let locked = isFrameLocked(clip)
        let current = edge == .leading ? clip.startOffset : clip.endOffset
        let pointer = timeline.placementTime(proposedEdge, .nearest, frameLocked: locked)
        if CMTimeCompare(proposedEdge, current) == 0 || CMTimeCompare(pointer, current) == 0 { return clip }
        // A steady speed is one for all the footage, whichever end moves.
        let one = clip.oneIteration
        let side: ClipEdge = one.time.speed.isAnimated ? edge : one.isReversed ? .leading : .trailing
        // A keyframe right at one end leaves nothing there to retime.
        guard let retime = ClipRetime(one, edge: side) ?? ClipRetime(one, edge: side == .leading ? .trailing : .leading),
              one.placedDuration > .zero
        else { return nil }

        let fixed = fixedPoint(of: clip, draggedAt: edge)
        let previousEnd = others.filter { $0.endOffset <= clip.startOffset }.map(\.endOffset).max() ?? .zero
        let earliest = CMTimeMaximum(timeline.layer(id: layerID)?.earliestStart ?? .zero, previousEnd)
        let latest = others.filter { $0.startOffset >= clip.endOffset }.map(\.startOffset).min()

        // Iterations in frames, or for sound the ticks it is placed on.
        let unit = locked ? timeline.frameDuration : CMTime(value: 1, timescale: Self.audioPlacementTimescale)
        func placed(_ count: Int64) -> TimelineClip? {
            let length = CMTime(value: count * unit.value, timescale: unit.timescale)
            guard let retimed = retime.lasting(length, accepting: { fitsFootage($0) }) else { return nil }
            var changed = clip.takingIteration(retimed)
            changed.time.design = nil
            changed.startOffset = .zero
            changed.startOffset = CMTimeSubtract(fixed.time, changed.timelineTime(forSourceTime: clip.movedToIteration(retimed, fixed.source)))
            return coveringFrames(changed, in: timeline, holding: fixed.time)
        }
        func fits(_ tried: TimelineClip) -> Bool {
            tried.startOffset >= earliest && latest.map { tried.endOffset <= $0 } ?? true
        }

        let minimum = CMTimeMaximum(minimumDuration(of: clip, in: timeline), retime.lengths.shortest)
        let shortest = max(1, Int64((minimum.seconds / unit.seconds - 1e-6).rounded(.up)))
        let longest = Int64((min(retime.lengths.longest.seconds, Self.unboundedLength.seconds) / unit.seconds + 1e-6).rounded(.down))
        guard longest >= shortest else { return nil }
        let now = min(max(Int64((one.placedDuration.seconds / unit.seconds).rounded()), shortest), longest)
        let grows = edge == .leading ? pointer < current : pointer > current
        func edgeTime(_ tried: TimelineClip) -> CMTime { edge == .leading ? tried.startOffset : tried.endOffset }

        // The dragged edge goes one way as iterations get longer, so the
        // length whose edge is nearest the pointer is found by halving.
        /// The last length from `now` on, going the pointer's way, that fits
        /// and whose edge isn't past `target`.
        func last(notPast target: CMTime) -> Int64 {
            var low = now, high = grows ? longest : shortest
            while low != high {
                let middle = grows ? (low + high + 1) / 2 : (low + high) / 2
                let isThere = placed(middle).map { tried in
                    // A ramp's end can be a tick off its frame.
                    let past = CMTimeSubtract(edgeTime(tried), target)
                    return fits(tried) && ((edge == .trailing) == grows ? past <= SourceFold.tolerance : CMTimeAdd(past, SourceFold.tolerance) >= .zero)
                } ?? false
                if isThere { low = middle } else { high = grows ? middle - 1 : middle + 1 }
            }
            return low
        }
        let low = last(notPast: pointer)
        var best = low == now ? clip : placed(low) ?? clip
        let next = grows ? low + 1 : low - 1
        if next >= shortest, next <= longest, let beyond = placed(next), fits(beyond) {
            let short = CMTimeAbsoluteValue(CMTimeSubtract(pointer, edgeTime(best)))
            let over = CMTimeAbsoluteValue(CMTimeSubtract(edgeTime(beyond), pointer))
            // As near past it as before it, it goes the way it was dragged,
            // so a key's one frame always does something. Of several lengths
            // with that edge it is the last, as asking for that edge gives.
            if over <= CMTimeAdd(short, SourceFold.tolerance) { best = placed(last(notPast: edgeTime(beyond))) ?? beyond }
        }
        // Stopped at once, it isn't left at another speed for nothing.
        return CMTimeCompare(edgeTime(best), current) == 0 ? clip : best
    }

    /// The moment of a looped clip that a retime by its `edge` leaves where
    /// it is: where it plays and its source time.
    private func fixedPoint(of clip: TimelineClip, draggedAt edge: ClipEdge) -> (time: CMTime, source: CMTime) {
        let far = edge == .leading ? clip.endOffset : clip.startOffset
        let farSource = (edge == .leading) != clip.isReversed ? clip.trimEnd : clip.trimStart
        guard let fold = clip.loop?.fold else { return (far, farSource) }
        let atTrimStart = (edge == .leading) != clip.isReversed
        // The round boundary a whole iteration in from the dragged edge.
        let near = atTrimStart ? clip.trimStart : clip.trimEnd
        let inward = atTrimStart ? CMTimeAdd(near, fold.length) : CMTimeSubtract(near, fold.length)
        var round = fold.round(at: inward)
        if atTrimStart, CMTimeSubtract(inward, fold.start(ofRound: round)) > SourceFold.tolerance { round += 1 }
        let source = fold.start(ofRound: round)
        guard source > clip.trimStart, source < clip.trimEnd else { return (far, farSource) }
        return (clip.timelineTime(forSourceTime: source), source)
    }

    /// A looped clip whose length came out between frames, on them at both
    /// ends: each the nearest, but at least a frame long. What plays at
    /// `held` stays there.
    private func coveringFrames(_ clip: TimelineClip, in timeline: Timeline, holding held: CMTime) -> TimelineClip {
        let locked = isFrameLocked(clip)
        var start = timeline.placementTime(clip.startOffset, .nearest, frameLocked: locked)
        var end = timeline.placementTime(clip.endOffset, .nearest, frameLocked: locked)
        if end <= start {
            if held <= start { end = CMTimeAdd(start, timeline.frameDuration) } else { start = CMTimeSubtract(end, timeline.frameDuration) }
        }
        var framed = onFramedLoopPoints(clip, in: timeline)
        if CMTimeCompare(start, framed.startOffset) != 0 { framed.setLeadingEdge(at: start) }
        if CMTimeCompare(end, framed.endOffset) != 0 { framed.setTrailingEdge(at: end) }
        return framed
    }

    /// A looped clip with pictures moved by the part of a frame that puts
    /// its loop points on frames, where a partial first iteration left them
    /// between two. Its edges are the caller's to put back.
    private func onFramedLoopPoints(_ clip: TimelineClip, in timeline: Timeline) -> TimelineClip {
        guard isFrameLocked(clip), let begins = clip.firstIterationStart else { return clip }
        let off = CMTimeSubtract(timeline.frameAligned(begins, .nearest), begins)
        guard CMTimeAbsoluteValue(off) > SourceFold.tolerance else { return clip }
        var moved = clip
        moved.startOffset = CMTimeAdd(clip.startOffset, off)
        return moved
    }

    /// A looped clip given other time settings: as many iterations, each a
    /// whole number of frames for a clip with pictures, from where it was.
    func loopedClip(_ clip: TimelineClip, taking time: ClipTime, in timeline: Timeline) -> TimelineClip {
        var one = clip.oneIteration
        one.time = time
        let retimed = coveringWholeFrames(one, in: timeline)
        let whole = clip.takingIteration(retimed)
        var framed = onFramedLoopPoints(whole, in: timeline)
        if CMTimeCompare(framed.startOffset, clip.startOffset) != 0 { framed.setLeadingEdge(at: clip.startOffset) }
        let end = timeline.placementTime(whole.endOffset, .nearest, frameLocked: isFrameLocked(clip))
        framed.setTrailingEdge(at: CMTimeMaximum(end, CMTimeAdd(clip.startOffset, minimumDuration(of: clip, in: timeline))))
        return framed
    }
}

extension TimelineClip {
    /// Where in the source the speed at `time` of the clip's own is kept:
    /// in the part a looped clip repeats.
    func speedTime(_ time: CMTime) -> CMTime {
        guard let loop, loop.length > .zero else { return time }
        return loop.fold.withinRound(time) ?? time
    }

    /// A looped clip playing the part it repeats once, as an ordinary clip.
    /// Where it is on the timeline is left as it was.
    var oneIteration: TimelineClip {
        guard let loop else { return self }
        var one = self
        one.loop = nil
        one.trimStart = loop.start
        one.trimEnd = loop.range.end
        return one
    }

    /// One iteration of a looped clip where it plays it: the first it plays
    /// whole, or the first when it plays none. The clip itself when it isn't
    /// looped. Its speed keyframes are shown there.
    var shownIteration: TimelineClip {
        guard let begins = firstIterationStart else { return self }
        var one = oneIteration
        one.startOffset = begins
        let next = CMTimeAdd(begins, one.placedDuration)
        if CMTimeSubtract(startOffset, begins) > SourceFold.tolerance,
           CMTimeAdd(next, one.placedDuration) <= CMTimeAdd(endOffset, SourceFold.tolerance) {
            one.startOffset = next
        }
        return one
    }

    /// How far ahead of the part repeated `shownIteration` is in the clip's
    /// own source time.
    var shownIterationAhead: CMTime {
        guard let loop else { return .zero }
        let shown = shownIteration
        let middle = CMTimeAdd(shown.startOffset, CMTimeMultiplyByRatio(shown.placedDuration, multiplier: 1, divisor: 2))
        return CMTimeSubtract(loop.fold.start(ofRound: loop.fold.round(at: sourceTime(atTimelineTime: middle))), loop.start)
    }

    /// The source times, in the clip's own, its speed keyframes play at
    /// inside it: once an iteration for a looped clip, or in its first alone
    /// past `most` iterations, which are too many to be of use.
    func speedKeyframeTimes(atMost most: Int = 200) -> [CMTime] {
        let times = time.speed.keyframes.map(\.time)
        guard let loop else { return times }
        let inside = times.filter { $0 >= loop.start && $0 < loop.range.end }
        let fold = loop.fold
        let first = fold.round(at: trimStart), last = fold.round(at: trimEnd)
        guard last - first <= most else {
            let ahead = shownIterationAhead
            return inside.map { CMTimeAdd($0, ahead) }
        }
        return (first...max(first, last)).flatMap { round in
            let ahead = CMTimeSubtract(fold.start(ofRound: round), loop.start)
            return inside.map { CMTimeAdd($0, ahead) }
        }
    }

    /// The looped clip with its iterations as `iteration` plays its one:
    /// the same number of them, everything it keeps in its source time on
    /// the footage it was on. It starts where it did.
    func takingIteration(_ iteration: TimelineClip) -> TimelineClip {
        guard loop != nil else { return iteration }
        var clip = self
        clip.time = iteration.time
        clip.loop = ClipLoop(start: iteration.trimStart, length: CMTimeSubtract(iteration.trimEnd, iteration.trimStart))
        guard clip.loop != loop else { return clip }
        clip.trimStart = movedToIteration(iteration, trimStart)
        clip.trimEnd = movedToIteration(iteration, trimEnd)
        clip.moveSourceTimes { movedToIteration(iteration, $0) }
        return clip
    }

    /// The source time `time` of the looped clip once its iterations are
    /// `iteration`: as far into as late a one.
    func movedToIteration(_ iteration: TimelineClip, _ time: CMTime) -> CMTime {
        guard let loop else { return time }
        let fold = loop.fold
        let new = ClipLoop(start: iteration.trimStart, length: CMTimeSubtract(iteration.trimEnd, iteration.trimStart)).fold
        let round = fold.round(at: time)
        let into = CMTimeSubtract(time, fold.start(ofRound: round))
        if CMTimeAbsoluteValue(into) <= SourceFold.tolerance { return new.start(ofRound: round) }
        guard iteration.isReversed else { return CMTimeAdd(new.start(ofRound: round), CMTimeMinimum(into, new.length)) }
        // Backwards an iteration begins at the end of its footage.
        return CMTimeSubtract(new.start(ofRound: round + 1), CMTimeMinimum(CMTimeSubtract(fold.length, into), new.length))
    }
}

/// The time a looped clip whose speed changes takes to play, as a function
/// of its own source time, which runs on past the part repeated: whole
/// iterations, all alike, and the part of one.
///
/// An iteration's length is rounded to the 1/240000 s its ends are placed
/// on. It is meant to be whole frames, and what the integral is off by,
/// though far under a tick, would add up over hundreds of them until a loop
/// point fell on the wrong side of its frame.
struct LoopedRamp {
    private let integral: SpeedIntegral
    private let fold: SourceFold
    /// The integral where an iteration starts, over all of one, and that on
    /// the grid.
    private let begins: Double
    private let measured: Double
    private let length: Double

    /// Nil for a clip that isn't looped.
    init?(_ clip: TimelineClip, _ integral: SpeedIntegral) {
        guard let loop = clip.loop, loop.length > .zero else { return nil }
        self.integral = integral
        fold = loop.fold
        begins = integral.at(loop.start.seconds)
        measured = integral.at(loop.range.end.seconds) - begins
        let ticks = (measured * 240_000).rounded()
        length = ticks > 0 ? ticks / 240_000 : measured
    }

    /// The timeline seconds from where the first iteration starts to
    /// `time` of the clip's source.
    func at(_ time: CMTime) -> Double {
        var round = fold.round(at: time)
        var into = CMTimeSubtract(time, fold.start(ofRound: round))
        // A hair before a restart is still the end of the one before, which
        // plays at another speed.
        if into < .zero {
            round -= 1
            into = CMTimeSubtract(time, fold.start(ofRound: round))
        }
        if into == .zero { return Double(round) * length }
        let played = integral.at(CMTimeAdd(fold.start(ofRound: 0), into).seconds) - begins
        return Double(round) * length + played * length / measured
    }

    /// The source time `seconds` of the timeline from there: `at` turned
    /// round.
    func source(at seconds: Double) -> CMTime {
        var round = (seconds / length).rounded(.down)
        var into = seconds - round * length
        // Within a rounding of a loop point is on it.
        if length - into < 1e-7 {
            round += 1
            into = 0
        }
        let start = fold.start(ofRound: Int(round))
        guard into > 1e-7 else { return start }
        let found = TimelineClip.finely(integral.source(atIntegral: begins + into * measured / length))
        let within = CMTimeMinimum(CMTimeMaximum(CMTimeSubtract(found, fold.start(ofRound: 0)), .zero), fold.length)
        return CMTimeAdd(start, within)
    }
}
