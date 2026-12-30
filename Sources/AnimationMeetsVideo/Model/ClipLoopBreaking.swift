import CoreMedia
import Foundation

// What the other tools do to a looped clip (docs/clip-loop.md): the Arrow
// breaks off the iteration at an edge and trims it alone, Slip moves what
// every iteration plays, and the clip's menu takes the loop apart.

/// What an Arrow drag of a looped clip's edge makes of it.
struct LoopTrim: Equatable {
    /// The clip, without the iteration broken off; an ordinary one again if
    /// that leaves it one iteration.
    var rest: TimelineClip
    /// The iteration broken off, trimmed: an ordinary clip. Nil when none
    /// is, as the edge didn't move or the clip was in one iteration anyway.
    var piece: TimelineClip?
    /// Whether the edge is held at the end of the footage or its scene.
    var isOutOfFootage: Bool

    /// The clip whose edge was dragged.
    var trimmed: TimelineClip { piece ?? rest }

    /// Both, in the order they play.
    var clips: [TimelineClip] {
        [rest, piece].compactMap { $0 }.sorted { $0.startOffset < $1.startOffset }
    }
}

extension EditingProject {
    /// A looped clip after the Arrow drags its `edge` toward the timeline
    /// time `proposedEdge`, either way. The iteration at that edge breaks
    /// off as a clip of its own (`pieceID`) and is trimmed as any clip is:
    /// drawn out it plays the footage that follows, up to its scene's end
    /// given the assets' scores, and drawn in it stops at its minimum
    /// length. The rest keeps the clip's ID and goes on being looped.
    ///
    /// Nothing breaks off when the edge ends where it was. Every other
    /// frame shows what it did, with its keyframes' values then. Nil for a
    /// clip that isn't looped.
    func resolvedLoopTrim(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime, pieceID: UUID = UUID(),
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> LoopTrim? {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID), clip.loop != nil else { return nil }
        var rest: TimelineClip?
        var piece = clip
        // Where a loop point is off the frames, the piece is the frames
        // wholly in the iteration, or the first one if none is.
        let cuts = (edge == .trailing ? [.up] : [.down, .up] as [Timeline.FrameRounding])
            .compactMap { loopCuts(of: clip, in: timeline, from: edge, $0, atMost: 1).first }
        if let cut = cuts.min() {
            var halves = [clip]
            halves.splitClip(id, at: clip.sourceTime(atTimelineTime: cut), startingSecondAt: cut)
            guard halves.count == 2 else { return nil }
            rest = halves[edge == .leading ? 1 : 0]
            rest?.id = id
            rest?.splitFrom = clip.splitFrom
            piece = halves[edge == .leading ? 0 : 1]
            piece.id = pieceID
        }
        // Its last frame can run on past the iteration it starts in.
        piece = piece.unlooped(within: cutSlack(of: clip, in: timeline))
        guard piece.loop == nil else { return nil }

        // Trimmed where it will be, beside the rest.
        var broken = self
        broken.updateLayer(layerID, in: timelineID) { layer in
            layer.clips.removeAll { $0.id == id }
            layer.clips += [rest, piece].compactMap { $0 }
        }
        let source = piece.sourceTime(atTimelineTime: proposedEdge)
        let trimmed = edge == .leading
            ? broken.resolvedTrimStart(of: piece.id, in: timelineID, layer: layerID, to: source, sceneTracks: sceneTracks)
            : broken.resolvedTrimEnd(of: piece.id, in: timelineID, layer: layerID, to: source, sceneTracks: sceneTracks)
        guard let trimmed else { return LoopTrim(rest: clip, isOutOfFootage: false) }
        let limit = broken.footageLimit(of: piece.id, in: timelineID, layer: layerID, atStart: edge == .leading, sceneTracks: sceneTracks)
        let isOut = limit.map { edge == .leading ? trimmed.startOffset <= $0 : trimmed.endOffset >= $0 } ?? false
        let moved = edge == .leading ? CMTimeSubtract(trimmed.startOffset, clip.startOffset) : CMTimeSubtract(trimmed.endOffset, clip.endOffset)
        guard CMTimeAbsoluteValue(moved) > SourceFold.tolerance else { return LoopTrim(rest: clip, isOutOfFootage: isOut) }
        guard let rest else { return LoopTrim(rest: trimmed, isOutOfFootage: isOut) }
        return LoopTrim(rest: rest, piece: trimmed, isOutOfFootage: isOut)
    }

    /// Breaks the iteration at an edge off a looped clip and trims it; see
    /// `resolvedLoopTrim`. Nothing else on the layer moves.
    mutating func trimLoop(
        _ id: UUID, in timelineID: UUID, layer layerID: UUID, edge: ClipEdge, to proposedEdge: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let trim = resolvedLoopTrim(of: id, in: timelineID, layer: layerID, edge: edge, to: proposedEdge, sceneTracks: sceneTracks) else { return }
        replaceClip(id, in: timelineID, layer: layerID, with: trim.clips)
    }

    /// A looped clip after a slip by `proposedDelta` of timeline time: the
    /// in and out points of every iteration move together, and the clip
    /// stays where it is, as long as it was. Keyframes stay where they are
    /// on the timeline, being the loop's rather than the footage's. It
    /// stops where the footage does.
    func slippedLoop(_ clip: TimelineClip, in timeline: Timeline, by proposedDelta: CMTime) -> TimelineClip? {
        guard let loop = clip.loop else { return nil }
        let locked = isFrameLocked(clip)
        var one = clip
        one.loop = nil
        one.trimStart = loop.start
        one.trimEnd = loop.range.end
        guard let length = sourceDuration(of: one) else { return nil }
        var delta = locked ? timeline.frameAligned(proposedDelta, .nearest) : proposedDelta
        if !hasEndlessSource(one) {
            // How far there is footage before and after the part repeated,
            // as it plays: backwards, a slip later plays earlier footage.
            func room(_ from: CMTime, _ to: CMTime) -> CMTime {
                CMTimeMaximum(.zero, timeline.placementTime(one.timelineLength(ofSource: from, to: to), .down, frameLocked: locked))
            }
            let before = room(.zero, loop.start), after = room(loop.range.end, length)
            let (earlier, later) = clip.isReversed ? (after, before) : (before, after)
            delta = CMTimeMinimum(CMTimeMaximum(delta, CMTimeMultiply(earlier, multiplier: -1)), later)
        }
        var shift = clip.sourceDelta(forPlacedDelta: delta)
        if clip.time.speed.isAnimated, !hasEndlessSource(one) {
            // That goes by one speed, and the room was found by them all.
            shift = CMTimeMinimum(CMTimeMaximum(shift, CMTimeMultiply(loop.start, multiplier: -1)), CMTimeSubtract(length, loop.range.end))
        }
        guard shift != .zero else { return clip }
        var slipped = clip
        slipped.loop?.start = CMTimeAdd(loop.start, shift)
        slipped.trimStart = CMTimeAdd(clip.trimStart, shift)
        slipped.trimEnd = CMTimeAdd(clip.trimEnd, shift)
        slipped.shiftSourceTimes(by: shift)
        return slipped
    }

    // MARK: Taking a loop apart

    /// The most clips Break Apart Loop makes of one.
    static let mostBrokenApart = 500

    /// Why a looped clip can't be broken apart, in words for the person.
    func breakingApartRefusal(of clip: TimelineClip) -> String? {
        guard let fold = clip.loop?.fold, abs(fold.round(at: clip.trimEnd) - fold.round(at: clip.trimStart)) >= Self.mostBrokenApart else { return nil }
        return "This clip plays \(clip.iterationsText ?? "too many") times, more than the \(Self.mostBrokenApart) that can be broken apart at once."
    }

    /// Makes each iteration of a looped clip an ordinary clip, in its place:
    /// every frame shows what it did. The first keeps the clip's ID and way
    /// in, the last its way out. A clip that isn't looped, or plays more
    /// iterations than `mostBrokenApart`, is left as it is.
    mutating func breakApartLoop(_ id: UUID, in timelineID: UUID, layer layerID: UUID) {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID),
              clip.loop != nil, breakingApartRefusal(of: clip) == nil
        else {
            return
        }
        replaceClip(id, in: timelineID, layer: layerID, with: iterations(of: clip, in: timeline, atMost: Self.mostBrokenApart))
    }

    /// Leaves one iteration of a looped clip, as an ordinary clip: the first
    /// it plays whole, where it plays, or the longer part when it plays
    /// none. It keeps the clip's ID and its transitions.
    mutating func removeLoop(_ id: UUID, in timelineID: UUID, layer layerID: UUID) {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID), clip.loop != nil else { return }
        // A partial first is followed by a whole one, if there is one.
        let parts = iterations(of: clip, in: timeline, atMost: 2)
        let longest = parts.map(\.placedDuration).max()
        guard let longest, var kept = parts.first(where: { CMTimeCompare($0.placedDuration, longest) == 0 }) else { return }
        kept.id = id
        kept.transitionIn = clip.transitionIn
        kept.transitionOut = clip.transitionOut
        replaceClip(id, in: timelineID, layer: layerID, with: [kept])
    }

    /// The first `most` iterations of a looped clip, each an ordinary clip.
    private func iterations(of clip: TimelineClip, in timeline: Timeline, atMost most: Int) -> [TimelineClip] {
        var parts = [clip]
        for cut in loopCuts(of: clip, in: timeline, from: .leading, .up, atMost: most) {
            guard let rest = parts.last else { break }
            let count = parts.count
            parts.splitClip(rest.id, at: rest.sourceTime(atTimelineTime: cut), startingSecondAt: cut)
            guard parts.count == count + 1 else { break }
        }
        parts[0].id = clip.id
        // Iterations that don't last whole frames were cut on the next, so
        // one can play a part of a frame of the one after it.
        let slack = cutSlack(of: clip, in: timeline)
        return parts.prefix(most).map { $0.loop == nil ? $0 : $0.unlooped(within: slack) }
    }

    /// How much of its source a piece cut from a looped clip can reach past
    /// its iteration, its cuts being on frames, or on samples for sound.
    /// More for sound took a piece shorter than a frame for the end of the
    /// iteration before.
    private func cutSlack(of clip: TimelineClip, in timeline: Timeline) -> CMTime {
        clip.unsignedSourceLength(ofPlaced: isFrameLocked(clip) ? timeline.frameDuration : CMTime(value: 2, timescale: Self.audioPlacementTimescale))
    }

    /// Where a looped clip can be cut at its loop points: on the timeline's
    /// frames if it has pictures, rounded as asked, and inside the clip.
    /// The `most` of them nearest `edge`, in order from it.
    private func loopCuts(of clip: TimelineClip, in timeline: Timeline, from edge: ClipEdge, _ rounding: Timeline.FrameRounding, atMost most: Int) -> [CMTime] {
        guard let fold = clip.loop?.fold else { return [] }
        let first = fold.round(at: clip.trimStart), last = fold.round(at: clip.trimEnd)
        guard first < last else { return [] }
        let locked = isFrameLocked(clip)
        // Backwards, the clip starts with its latest round.
        let descends = (edge == .trailing) != clip.isReversed
        var cuts: [CMTime] = []
        var round = descends ? last : first + 1
        while round > first, round <= last, cuts.count < most {
            defer { round += descends ? -1 : 1 }
            // A point a tick off a frame is on it.
            let point = clip.timelineTime(forSourceTime: fold.start(ofRound: round))
            let nudged = switch rounding {
            case .up: CMTimeSubtract(point, SourceFold.tolerance)
            case .down: CMTimeAdd(point, SourceFold.tolerance)
            case .nearest: point
            }
            let cut = timeline.placementTime(nudged, rounding, frameLocked: locked)
            guard cut > clip.startOffset, cut < clip.endOffset, cut != cuts.last else { continue }
            cuts.append(cut)
        }
        return cuts
    }

    /// Puts `clips` in a clip's place on its layer.
    private mutating func replaceClip(_ id: UUID, in timelineID: UUID, layer layerID: UUID, with clips: [TimelineClip]) {
        updateLayer(layerID, in: timelineID) { layer in
            guard let index = layer.clips.firstIndex(where: { $0.id == id }), [layer.clips[index]] != clips else { return }
            layer.clips.replaceSubrange(index...index, with: clips)
        }
    }
}

extension TimelineClip {
    /// How much source plays in a length of the timeline, whichever way: at
    /// the fastest it goes, where its speed changes.
    fileprivate func unsignedSourceLength(ofPlaced length: CMTime) -> CMTime {
        guard let fastest = time.speed.keyframes.map({ abs($0.value) }).max() else {
            return CMTimeAbsoluteValue(sourceDelta(forPlacedDelta: length))
        }
        return Self.scaled(length, byPercent: fastest)
    }
}
