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
    /// another is taken to play straight through, nor can a clip with speed
    /// keyframes yet. A looped clip's trims run on past its footage, so the
    /// tools that read them as footage leave it alone for now.
    func refusal(of edit: ClipToolEdit, for clip: TimelineClip, on kind: LayerKind) -> String? {
        switch edit {
        case .loop:
            guard hasFootageToRepeat(clip) else { return nil }
            if kind == .music { return "A song on a Music layer can't be looped. Put it on a Sound layer to loop it." }
            if clip.time.speed.isAnimated { return "A clip with speed keyframes can't be looped." }
            return nil
        case .trim:
            return clip.loop == nil ? nil : "This clip is looped. Drag its edges with the Loop tool (O) to change how long it is."
        case .slip:
            return clip.loop == nil ? nil : "A looped clip can't be slipped."
        case .retime:
            return clip.loop == nil ? nil : "A looped clip can't be retimed."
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

extension TimelineClip {
    /// The part of its source an iteration plays: the loop's, or for a clip
    /// that isn't looped all it plays, which looping it would repeat.
    private var iteration: ClipLoop {
        loop ?? ClipLoop(start: trimStart, length: CMTimeSubtract(trimEnd, trimStart))
    }

    /// How long one iteration lasts on the timeline, for a clip at a steady
    /// speed; all of the clip when it isn't looped.
    var placedIteration: CMTime {
        timelineLength(ofSource: iteration.start, to: iteration.range.end)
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
    /// past its ends, for a dragged edge to snap to. Nil for a clip whose
    /// speed changes, which can't be looped.
    func iterationEnd(nearest time: CMTime) -> CMTime? {
        let fold = iteration.fold
        guard fold.length > .zero, !self.time.speed.isAnimated else { return nil }
        let round = fold.round(at: sourceTime(atTimelineTime: time))
        return [round, round + 1].map { timelineTime(forSourceTime: fold.start(ofRound: $0)) }.min {
            abs(CMTimeSubtract($0, time).seconds) < abs(CMTimeSubtract($1, time).seconds)
        }
    }

    /// The clip, or the ordinary one it is when it plays no more than a
    /// part of one iteration. Everything kept in its source time moves back
    /// with its trims onto the footage that iteration plays, so each frame
    /// looks as it did.
    var unloopedWithinOneIteration: TimelineClip {
        guard let fold = loop?.fold else { return self }
        let round = fold.round(at: trimStart)
        guard trimEnd <= CMTimeAdd(fold.start(ofRound: round + 1), SourceFold.tolerance) else { return self }
        var clip = self
        clip.loop = nil
        if round != 0 {
            let back = CMTimeSubtract(fold.start(ofRound: 0), fold.start(ofRound: round))
            clip.trimStart = CMTimeAdd(trimStart, back)
            clip.trimEnd = CMTimeAdd(trimEnd, back)
            clip.shiftSourceTimes(by: back)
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
