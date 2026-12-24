import CoreMedia
import Foundation

// The Loop tool (docs/clip-loop.md): dragging a clip's edge repeats the
// part of its source it plays, rather than showing more of the source.

/// What a tool's drag asks of a clip, for saying why it can't have it
/// (`EditingProject.refusal(of:for:on:)`).
enum ClipToolEdit: Sendable {
    case trim, slip, retime, loop
}

extension EditingProject {
    /// Whether the clip's source goes anywhere, so there is something to
    /// repeat. A still, shapes, text, an adjustment and a pattern whose
    /// picture never changes last as long as they are asked to already.
    func hasFootageToRepeat(_ clip: TimelineClip) -> Bool {
        switch resolvedInfo(for: clip.source) {
        case .media(let media): media.kind != .image
        case .timeline: !isStillPattern(clip)
        case .adjustment, .graphic, nil: false
        }
    }

    /// Why a tool can't do its edit to a clip on a layer of a kind, in
    /// words for the person; nil when it can.
    ///
    /// A song can't be looped, since music followed from one timeline into
    /// another is taken to play straight through.
    func refusal(of edit: ClipToolEdit, for clip: TimelineClip, on kind: LayerKind) -> String? {
        switch edit {
        case .loop:
            guard hasFootageToRepeat(clip) else { return nil }
            if kind == .music { return "A song on a Music layer can't be looped. Put it on a Sound layer to loop it." }
            return nil
        case .trim, .slip, .retime:
            return nil
        }
    }

    /// The clip after the Loop tool drags its `edge` toward the timeline
    /// time `proposedEdge`. The other edge stays put:
    ///
    /// - Drawn out, the clip repeats the part of its source it plays. It is
    ///   looped from then on, if it wasn't, with that part as its iteration.
    /// - Drawn in, it repeats it fewer times, stopping on any frame. Once it
    ///   plays no more than a part of one iteration it is an ordinary clip
    ///   again, as one that wasn't looped stays, trimmed.
    ///
    /// Every frame that was there and still is shows what it did: drawn out
    /// to the left, the pattern goes on backwards. It is bounded by the
    /// clip's neighbours, the start of its layer and the minimum length, but
    /// not by its footage. A clip with nothing to repeat is trimmed. Nil
    /// for a clip that can't be looped (`refusal(of:for:on:)`), and when no
    /// length fits.
    func resolvedLoopEdge(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime
    ) -> TimelineClip? {
        guard let (timeline, clip, others) = placementContext(id, in: timelineID, layer: layerID),
              let layer = timeline.layer(id: layerID),
              refusal(of: .loop, for: clip, on: layer.kind) == nil
        else {
            return nil
        }
        guard hasFootageToRepeat(clip) else {
            let source = clip.sourceTime(atTimelineTime: proposedEdge)
            return edge == .leading
                ? resolvedTrimStart(of: id, in: timelineID, layer: layerID, to: source)
                : resolvedTrimEnd(of: id, in: timelineID, layer: layerID, to: source)
        }
        // An edge left where it is changes nothing, even off a frame.
        if CMTimeCompare(proposedEdge, edge == .leading ? clip.startOffset : clip.endOffset) == 0 { return clip }

        let locked = isFrameLocked(clip)
        let minimum = minimumDuration(of: clip, in: timeline)
        var lowest: CMTime, highest: CMTime
        switch edge {
        case .leading:
            lowest = CMTimeMaximum(layer.earliestStart, CMTimeSubtract(clip.endOffset, Self.unboundedLength))
            if let previousEnd = others.filter({ $0.endOffset <= clip.startOffset }).map(\.endOffset).max() {
                lowest = CMTimeMaximum(lowest, previousEnd)
            }
            highest = CMTimeSubtract(clip.endOffset, minimum)
        case .trailing:
            lowest = CMTimeAdd(clip.startOffset, minimum)
            highest = CMTimeAdd(clip.startOffset, Self.unboundedLength)
            if let nextStart = others.filter({ $0.startOffset >= clip.endOffset }).map(\.startOffset).min() {
                highest = CMTimeMinimum(highest, nextStart)
            }
        }
        let lower = timeline.placementTime(lowest, .up, frameLocked: locked)
        let upper = timeline.placementTime(highest, .down, frameLocked: locked)
        guard upper >= lower else { return nil }
        let wanted = CMTimeMinimum(CMTimeMaximum(timeline.placementTime(proposedEdge, .nearest, frameLocked: locked), lower), upper)

        var looped = clip
        let lengthens = edge == .leading ? wanted < clip.startOffset : wanted > clip.endOffset
        if clip.loop == nil, lengthens {
            // An iteration is a whole number of frames, so each begins on
            // one and all look alike.
            looped = coveringWholeFrames(clip, in: timeline).withoutNanosecondTrims
            let length = CMTimeSubtract(looped.trimEnd, looped.trimStart)
            guard length > .zero else { return nil }
            looped.loop = ClipLoop(start: looped.trimStart, length: length)
        }
        switch edge {
        case .leading: looped.setLeadingEdge(at: wanted)
        case .trailing: looped.setTrailingEdge(at: wanted)
        }
        return looped.unloopedWithinOneIteration
    }

    /// Repeats a clip, or repeats it more or fewer times, by dragging an
    /// edge with the Loop tool; see `resolvedLoopEdge`. Nothing else on the
    /// layer moves.
    mutating func loopClip(_ id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime) {
        guard let looped = resolvedLoopEdge(of: id, in: timelineID, layer: layerID, edge: edge, to: proposedEdge) else { return }
        updateClip(id, in: timelineID, layer: layerID) { if $0 != looped { $0 = looped } }
    }
}

// MARK: - Loop points

/// What moving a loop point, or typing an iteration's length, makes of a
/// looped clip.
struct IterationEdit: Equatable {
    var clip: TimelineClip
    /// How long each iteration is, on the timeline.
    var length: CMTime
    /// Whether there is no more footage for a longer one: the end of the
    /// file, or of its scene.
    var isOutOfFootage: Bool
}

extension EditingProject {
    /// The clip after dragging its loop point `index`, the first inside it
    /// being 1, toward the timeline time `proposedTime`. Every iteration
    /// takes the same new length, so the point lands where that many of
    /// them end, counted from where the first begins, and the clip keeps
    /// its own length; see `resolvedIteration`. A loop point stays inside
    /// the clip.
    func resolvedLoopPoint(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, index: Int, to proposedTime: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> IterationEdit? {
        guard index > 0, let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID),
              let begins = clip.firstIterationStart
        else {
            return nil
        }
        let earliest = CMTimeAdd(clip.startOffset, minimumDuration(of: clip, in: timeline))
        let time = CMTimeMinimum(CMTimeMaximum(proposedTime, earliest), clip.endOffset)
        let each = CMTimeMultiplyByRatio(CMTimeSubtract(time, begins), multiplier: 1, divisor: Int32(clamping: index))
        return resolvedIteration(of: id, in: timelineID, layer: layerID, lasting: each, sceneTracks: sceneTracks)
    }

    /// A looped clip with iterations that each last about `proposedLength`
    /// on the timeline. The clip starts and ends where it did, and so does
    /// its first iteration begin; more or fewer of them fill it. They change
    /// where they stop playing the footage: at its out point, or for a clip
    /// that plays backwards its in point.
    ///
    /// The length is a whole number of frames for a clip with pictures, at
    /// least the shortest a clip can be, and at most the footage there is,
    /// kept to its scene given the assets' scores, as a trim is. It also
    /// stops at the clip's end, where one iteration is all the clip plays
    /// and it is an ordinary clip. Keyframes stay where they are on the
    /// timeline. Nil for a clip that isn't looped, or can't be.
    func resolvedIteration(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, lasting proposedLength: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> IterationEdit? {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID),
              let layer = timeline.layer(id: layerID), refusal(of: .loop, for: clip, on: layer.kind) == nil,
              let loop = clip.loop, let begins = clip.firstIterationStart
        else {
            return nil
        }
        let locked = isFrameLocked(clip)
        let minimum = minimumDuration(of: clip, in: timeline)
        let room = timeline.placementTime(CMTimeSubtract(clip.endOffset, begins), .down, frameLocked: locked)
        var longest = room
        var footage: CMTime?
        // One iteration by itself, whose footage is as a trim sees it.
        let one = clip.oneIteration
        if let available = footageForIteration(one, sceneTracks: sceneTracks) {
            let placed = timeline.placementTime(one.isReversed
                ? one.timelineLength(ofSource: CMTimeSubtract(one.trimEnd, available), to: one.trimEnd)
                : one.timelineLength(ofSource: one.trimStart, to: CMTimeAdd(one.trimStart, available)), .down, frameLocked: locked)
            footage = placed
            longest = CMTimeMinimum(longest, placed)
        }
        longest = CMTimeMaximum(longest, minimum)
        let wanted = timeline.placementTime(proposedLength, .nearest, frameLocked: locked)
        let length = CMTimeMinimum(CMTimeMaximum(wanted, minimum), longest)
        let isOutOfFootage = footage.map { $0 <= room && length >= $0 } ?? false
        if CMTimeCompare(length, clip.placedIteration) == 0 {
            return IterationEdit(clip: clip, length: length, isOutOfFootage: isOutOfFootage)
        }

        let source = one.sourceDuration(forPlaced: length)
        guard source > .zero else { return nil }
        if one.time.speed.isAnimated {
            // The clip plays other footage at its edges, at other speeds, so
            // both are found again from where the first iteration begins.
            var changed = clip
            let lasting = one.lasting(length)
            changed.trimStart = lasting.trimStart
            changed.trimEnd = lasting.trimEnd
            changed.loop = ClipLoop(start: lasting.trimStart, length: CMTimeSubtract(lasting.trimEnd, lasting.trimStart))
            changed.startOffset = begins
            let whole = changed
            changed.trimStart = whole.sourceTime(atTimelineTime: clip.isReversed ? clip.endOffset : clip.startOffset)
            changed.trimEnd = whole.sourceTime(atTimelineTime: clip.isReversed ? clip.startOffset : clip.endOffset)
            changed.startOffset = clip.startOffset
            changed.moveSourceTimes { whole.sourceTime(atTimelineTime: clip.timelineTime(forSourceTime: $0)) }
            return IterationEdit(
                clip: changed.settled(lasting: clip.placedDuration).unloopedWithinOneIteration, length: length, isOutOfFootage: isOutOfFootage
            )
        }
        // How far into its first iteration the clip starts, in the source,
        // whichever way it plays.
        let into = one.sourceDuration(forPlaced: CMTimeSubtract(clip.startOffset, begins))
        var changed = clip
        let shift: CMTime
        if clip.isReversed {
            changed.loop = ClipLoop(start: CMTimeSubtract(one.trimEnd, source), length: source)
            shift = CMTimeSubtract(CMTimeSubtract(one.trimEnd, into), clip.trimEnd)
        } else {
            changed.loop = ClipLoop(start: one.trimStart, length: source)
            shift = CMTimeSubtract(CMTimeAdd(one.trimStart, into), clip.trimStart)
        }
        if shift != .zero {
            // The first iteration is on the footage itself from here on,
            // and what is kept in source time goes with the trims, so it
            // stays where it was on the timeline.
            changed.trimStart = CMTimeAdd(clip.trimStart, shift)
            changed.trimEnd = CMTimeAdd(clip.trimEnd, shift)
            changed.shiftSourceTimes(by: shift)
        }
        return IterationEdit(clip: changed.unloopedWithinOneIteration, length: length, isOutOfFootage: isOutOfFootage)
    }

    /// How much footage there is from where `iteration`, one by itself,
    /// starts playing, up to the end of the file or its scene that it plays
    /// toward; nil for a source that never runs out.
    private func footageForIteration(_ iteration: TimelineClip, sceneTracks: [UUID: ChangeScoreTrack]?) -> CMTime? {
        let scene = trimFootage(of: iteration, sceneTracks: sceneTracks)
        let end = hasEndlessSource(iteration) ? nil : sourceDuration(of: iteration)
        if iteration.isReversed {
            return end == nil ? nil : CMTimeSubtract(iteration.trimEnd, scene?.start ?? .zero)
        }
        return [end, scene?.end].compactMap { $0 }.min().map { CMTimeSubtract($0, iteration.trimStart) }
    }

    /// Gives a looped clip's iterations another length; see
    /// `resolvedIteration`. Nothing else on the layer moves.
    mutating func setIteration(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, lasting proposedLength: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let edit = resolvedIteration(of: id, in: timelineID, layer: layerID, lasting: proposedLength, sceneTracks: sceneTracks) else { return }
        updateClip(id, in: timelineID, layer: layerID) { if $0 != edit.clip { $0 = edit.clip } }
    }
}

extension TimelineClip {
    /// The part of its source an iteration plays: the loop's, or for a clip
    /// that isn't looped all it plays, which looping it would repeat.
    private var iteration: ClipLoop {
        loop ?? ClipLoop(start: trimStart, length: CMTimeSubtract(trimEnd, trimStart))
    }

    /// How long one iteration lasts on the timeline; all of the clip when it
    /// isn't looped.
    var placedIteration: CMTime {
        timelineLength(ofSource: iteration.start, to: iteration.range.end)
    }

    /// Where a looped clip's first iteration begins on the timeline: at the
    /// clip's start, or before it when that one is only played in part. Nil
    /// for a clip that isn't looped.
    var firstIterationStart: CMTime? {
        guard let fold = loop?.fold, fold.length > .zero else { return nil }
        guard isReversed else { return timelineTime(forSourceTime: fold.start(ofRound: fold.round(at: trimStart))) }
        // Backwards an iteration begins at the end of a round, which is the
        // start of the one after it.
        let round = fold.round(at: trimEnd)
        let starts = fold.start(ofRound: round)
        let isThere = CMTimeAbsoluteValue(CMTimeSubtract(trimEnd, starts)) <= SourceFold.tolerance
        return timelineTime(forSourceTime: isThere ? starts : fold.start(ofRound: round + 1))
    }

    /// Where loop point `index` of a looped clip is on the timeline, the
    /// first inside the clip being 1; past its end for one it doesn't reach.
    func loopPoint(_ index: Int) -> CMTime? {
        firstIterationStart.map { CMTimeAdd($0, CMTimeMultiply(placedIteration, multiplier: Int32(clamping: index))) }
    }

    /// The loop points of a looped clip from one timeline time to another,
    /// by index; empty where there are none.
    func loopPointIndexes(from start: CMTime, to end: CMTime) -> Range<Int> {
        let each = placedIteration.seconds
        guard let begins = firstIterationStart?.seconds, each > 0 else { return 0..<0 }
        let tick = SourceFold.tolerance.seconds
        let low = max(start.seconds, startOffset.seconds + tick), high = min(end.seconds, endOffset.seconds - tick)
        guard high >= low else { return 0..<0 }
        let first = max(1, Int(((low - begins) / each).rounded(.up)))
        let last = Int(((high - begins) / each).rounded(.down))
        return first <= last ? first..<last + 1 : 0..<0
    }

    /// How many times a looped clip plays its iteration, the last (or
    /// first) perhaps in part; nil for a clip that isn't looped.
    var iterations: Double? {
        guard loop != nil else { return nil }
        let length = placedIteration.seconds
        return length > 0 ? placedDuration.seconds / length : nil
    }

    /// `iterations` as it is read on the clip: "4", or "3.3" for three and a
    /// third. A part is rounded down, never to a whole number, so a clip
    /// that stops a frame short of its fourth doesn't say 4.
    var iterationsText: String? {
        iterations.map { count in
            let whole = count.rounded()
            if abs(count - whole) < 0.001 { return String(Int(whole)) }
            let tenths = max(1, Int((count * 10).rounded(.down)))
            // Just past a whole number, it isn't that number yet either.
            return "\(tenths / 10).\(max(1, tenths % 10))"
        }
    }

    /// The loop points inside the clip, on the timeline and in order: where
    /// one iteration ends and the next begins. Empty for a clip that isn't
    /// looped, and past `most` of them, which are too many to be of use.
    func loopPoints(atMost most: Int = 1000) -> [CMTime] {
        guard let fold = loop?.fold else { return [] }
        let first = fold.round(at: trimStart), last = fold.round(at: trimEnd)
        guard first < last, last - first <= most else { return [] }
        let points = (first + 1...last).map { timelineTime(forSourceTime: fold.start(ofRound: $0)) }
            .filter { $0 > CMTimeAdd(startOffset, SourceFold.tolerance) && $0 < CMTimeSubtract(endOffset, SourceFold.tolerance) }
        return isReversed ? points.reversed() : points
    }

    /// Where an iteration would end nearest to `time`, inside the clip or
    /// past its ends, for a dragged edge to snap to. For a clip that isn't
    /// looped, where it would once it is.
    func iterationEnd(nearest time: CMTime) -> CMTime? {
        let fold = iteration.fold
        guard fold.length > .zero else { return nil }
        var looped = self
        looped.loop = iteration
        let round = fold.round(at: looped.sourceTime(atTimelineTime: time))
        return [round, round + 1].map { looped.timelineTime(forSourceTime: fold.start(ofRound: $0)) }.min {
            abs(CMTimeSubtract($0, time).seconds) < abs(CMTimeSubtract($1, time).seconds)
        }
    }

    /// The clip, or the ordinary one it is when it plays no more than a
    /// part of one iteration. Everything kept in its source time moves back
    /// with its trims onto the footage that iteration plays, so each frame
    /// looks as it did.
    var unloopedWithinOneIteration: TimelineClip { unlooped(within: SourceFold.tolerance) }

    /// The same for a clip that may reach past its iteration by `slack` of
    /// its source.
    func unlooped(within slack: CMTime) -> TimelineClip {
        guard let fold = loop?.fold else { return self }
        // Backwards it starts at the end of its trim, so that says which
        // iteration it is in.
        var starts = fold.round(at: isReversed ? trimEnd : trimStart)
        if isReversed, trimEnd <= CMTimeAdd(fold.start(ofRound: starts), SourceFold.tolerance) { starts -= 1 }
        // Cut a hair the other side of a loop point, as sound is on its
        // samples, it is in the one its middle is in.
        let middle = fold.round(at: CMTimeAdd(trimStart, CMTimeMultiplyByRatio(CMTimeSubtract(trimEnd, trimStart), multiplier: 1, divisor: 2)))
        let within = [starts, middle].first { round in
            trimStart >= CMTimeSubtract(fold.start(ofRound: round), slack) && trimEnd <= CMTimeAdd(fold.start(ofRound: round + 1), slack)
        }
        guard let round = within else { return self }
        var clip = self
        clip.loop = nil
        if round != 0 {
            let back = CMTimeSubtract(fold.start(ofRound: 0), fold.start(ofRound: round))
            clip.trimStart = CMTimeAdd(trimStart, back)
            clip.trimEnd = CMTimeAdd(trimEnd, back)
            // Its speed is kept on that footage already.
            clip.moveSourceTimes { CMTimeAdd($0, back) }
        }
        return clip
    }
}

extension SourceFold {
    /// `fold`, a clip's as it is, for the same clip with `loop` in place of
    /// the loop it has: while a drag loops it, before the project does.
    static func changing(_ fold: SourceFold?, to loop: ClipLoop?) -> SourceFold? {
        guard let fold, fold.loopStart != nil else { return looping(loop, over: fold) }
        return looping(loop, over: fold.ownEnd.map { SourceFold(mode: $0.mode, length: $0.length) })
    }
}
