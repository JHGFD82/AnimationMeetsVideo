import CoreMedia
import Foundation

// The Trim tool's edits of a clip and the cuts beside it (docs/timeline.md,
// "Trimming with the Trim tool"). Its fourth, the slip, is `resolvedSlip`.

/// An edit that changes a cut, or the clips on both sides of one.
enum TrimEdit: Hashable, Sendable {
    /// Trims one edge of the clip, and every later clip on its layer
    /// follows, so no gap opens and nothing is covered, up to one tied to
    /// the music, which holds still. At the leading edge
    /// the clip still starts where it did, on another frame of its source.
    case ripple(ClipEdge)
    /// Moves the cut at one edge of the clip: one of the two clips that
    /// meet there gets as much longer as the other gets shorter.
    case roll(ClipEdge)
    /// Moves the clip with its footage. The clips that meet it are trimmed
    /// to go on meeting it, and nothing else moves.
    case slide
}

/// One edge of one clip.
struct ClipEdgeID: Hashable, Sendable {
    var clipID: UUID
    var edge: ClipEdge
}

/// What a `TrimEdit` comes to, before or as it is made.
struct TrimEditResult {
    /// The layer as the edit leaves it.
    var layer: TimelineLayer
    /// The clips it changes, other than those that only follow a ripple.
    var changed: [TimelineClip]
    /// The clips following a ripple: all that started at or after `after`,
    /// and before `before`, where a clip tied to the music holds still,
    /// start `by` later (or earlier, when negative).
    var following: (after: CMTime, before: CMTime, by: CMTime)?
    /// How far the edge, the cut or the clip got.
    var moved: CMTime
    /// The edges that have come to the end of their footage.
    var atFootageEnd: Set<ClipEdgeID>

    func clip(_ id: UUID) -> TimelineClip? { changed.first { $0.id == id } }
}

extension EditingProject {
    /// What `edit` by `delta` (later when positive) makes of the layer, held
    /// to what the clips allow: their footage (their scenes, given the
    /// assets' scores), their minimum lengths, and for a slide, the clips
    /// either side of a gap. Clips with pictures stay on frames. A
    /// transition at a cut the edit touches is fitted to the spare footage
    /// left, and the edit stops while there is a frame of it.
    ///
    /// Nil when the edit can't be made at all: see `refusal(of:to:in:layer:)`.
    func resolvedTrimEdit(
        _ edit: TrimEdit, of id: UUID, in timelineID: UUID, layer layerID: UUID, by delta: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TrimEditResult? {
        guard delta.isNumeric,
              let (timeline, clip, others) = placementContext(id, in: timelineID, layer: layerID),
              !timeline.isOnePicture,
              let layerIndex = timeline.layers.firstIndex(id: layerID),
              refusal(of: edit, to: id, in: timelineID, layer: layerID) == nil,
              let span = trimSpan(of: edit, clip: clip, others: others, in: timeline, layer: layerID, sceneTracks: sceneTracks)
        else {
            return nil
        }
        // An edit of nothing changes nothing, even off a frame.
        let wanted = delta == .zero
            ? span.origin : timeline.placementTime(CMTimeAdd(span.origin, delta), .nearest, frameLocked: span.isFrameLocked)
        let furthest = CMTimeMinimum(CMTimeMaximum(wanted, span.lowest), span.highest)

        func edited(at place: CMTime) -> (timeline: Timeline, fits: Bool) {
            var copy = timeline
            let changed = place == span.origin ? [] : trimmed(edit, clip: clip, span: span, to: place, in: timeline)
            guard !changed.isEmpty else { return (copy, true) }
            if case .ripple = edit {
                var project = self
                project.applyRipple(changed[0], in: timelineID, layer: layerID)
                copy = project.timeline(id: timelineID) ?? copy
            } else {
                for clip in changed {
                    guard let index = copy.layers[layerIndex].clips.firstIndex(id: clip.id) else { continue }
                    copy.layers[layerIndex].clips[index] = clip
                }
            }
            let fits = refitJoints(beside: changed.map(\.id), in: &copy, layer: layerIndex, from: timeline, sceneTracks: sceneTracks)
            return (copy, fits)
        }

        var place = furthest
        var result = edited(at: place)
        if !result.fits {
            // Back to the furthest place, in steps, that leaves a frame for
            // each transition. Where it is now does.
            let step = span.isFrameLocked ? timeline.frameDuration : CMTime(value: 1, timescale: Self.audioPlacementTimescale)
            let way = CMTimeSubtract(furthest, span.origin)
            var (fitting, failing) = (0, max(1, Int((abs(way.seconds) / step.seconds).rounded(.up))))
            while failing - fitting > 1 {
                let middle = (fitting + failing) / 2
                let offset = CMTimeMultiply(step, multiplier: Int32(clamping: way < .zero ? -middle : middle))
                if edited(at: CMTimeAdd(span.origin, offset)).fits { fitting = middle } else { failing = middle }
            }
            place = CMTimeAdd(span.origin, CMTimeMultiply(step, multiplier: Int32(clamping: way < .zero ? -fitting : fitting)))
            result = edited(at: place)
        }

        let layer = result.timeline.layers[layerIndex]
        let was = timeline.layers[layerIndex].clips
        var following: (after: CMTime, before: CMTime, by: CMTime)?
        if case .ripple = edit, let now = layer.clips.first(id: id) {
            let held = rippleRoom(after: clip, among: was, in: timeline)?.held ?? .positiveInfinity
            following = (clip.endOffset, held, CMTimeSubtract(now.endOffset, clip.endOffset))
        }
        // By their place in the layer, which no edit here changes.
        let changed = zip(was, layer.clips).compactMap { old, new -> TimelineClip? in
            guard old != new else { return nil }
            var moved = old
            moved.startOffset = new.startOffset
            return following != nil && old.id != id && moved == new ? nil : new
        }
        let stops = Set(span.footage.compactMap { edge, limit in CMTimeCompare(limit, place) == 0 ? edge : nil })
        return TrimEditResult(
            layer: layer, changed: changed, following: following, moved: CMTimeSubtract(place, span.origin), atFootageEnd: stops
        )
    }

    /// Makes `edit` as `resolvedTrimEdit` describes it.
    mutating func applyTrimEdit(
        _ edit: TrimEdit, of id: UUID, in timelineID: UUID, layer layerID: UUID, by delta: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let result = resolvedTrimEdit(edit, of: id, in: timelineID, layer: layerID, by: delta, sceneTracks: sceneTracks),
              result.moved != .zero
        else {
            return
        }
        updateLayer(layerID, in: timelineID) { $0.clips = result.layer.clips }
    }

    /// Why `edit` can't be made to a clip, in words for the person; nil
    /// when it can, or when there is simply no cut there to roll.
    ///
    /// A looped clip's edge says how often it repeats, which is the Loop
    /// tool's to change, and its in point is where its iterations begin.
    func refusal(of edit: TrimEdit, to id: UUID, in timelineID: UUID, layer layerID: UUID) -> String? {
        guard let (_, clip, others) = placementContext(id, in: timelineID, layer: layerID) else { return nil }
        let cuts: [TimelineClip?] = switch edit {
        case .ripple: [clip]
        case .roll(let edge): [clip, neighbour(of: clip, at: edge, among: others)]
        case .slide: [neighbour(of: clip, at: .leading, among: others), neighbour(of: clip, at: .trailing, among: others)]
        }
        guard cuts.contains(where: { $0?.loop != nil }) else { return nil }
        if clip.loop != nil, edit != .slide {
            return "A looped clip's edges are the Loop tool's to move. To trim it here, choose Break Apart Loop first."
        }
        return "The clip beside this one is looped, and only the Loop tool moves its edges. To trim it here, choose Break Apart Loop first."
    }

    /// The clip that meets `clip` at an edge, if any does.
    func neighbour(of clip: TimelineClip, at edge: ClipEdge, among clips: [TimelineClip]) -> TimelineClip? {
        clips.first { other in
            other.id != clip.id
                && (edge == .leading ? Self.meet(other.endOffset, clip.startOffset) : Self.meet(clip.endOffset, other.startOffset))
        }
    }

    // MARK: - How far

    /// The place an edit moves (an edge, a cut, or a clip's start), and how
    /// far it can go.
    private struct TrimSpan {
        var origin: CMTime
        var lowest: CMTime
        var highest: CMTime
        var isFrameLocked: Bool
        /// The clips meeting there, whose edges the edit moves too.
        var before: TimelineClip?
        var after: TimelineClip?
        /// Where each edge it moves would be out of footage, as a place.
        var footage: [ClipEdgeID: CMTime] = [:]
    }

    private func trimSpan(
        of edit: TrimEdit, clip: TimelineClip, others: [TimelineClip], in timeline: Timeline, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]?
    ) -> TrimSpan? {
        let far = Self.unboundedLength
        func limit(_ clip: TimelineClip, _ edge: ClipEdge) -> CMTime? {
            footageLimit(of: clip.id, in: timeline.id, layer: layerID, atStart: edge == .leading, sceneTracks: sceneTracks)
        }
        /// The furthest the trailing edge of a clip can go in either direction.
        func trailing(_ clip: TimelineClip) -> (lowest: CMTime, highest: CMTime, footage: CMTime?) {
            let end = limit(clip, .trailing)
            return (CMTimeAdd(clip.startOffset, minimumDuration(of: clip, in: timeline)), end ?? CMTimeAdd(clip.endOffset, far), end)
        }
        func leading(_ clip: TimelineClip) -> (lowest: CMTime, highest: CMTime, footage: CMTime?) {
            let start = limit(clip, .leading)
            return (start ?? CMTimeSubtract(clip.startOffset, far), CMTimeSubtract(clip.endOffset, minimumDuration(of: clip, in: timeline)), start)
        }

        var span: TrimSpan
        switch edit {
        case .ripple(.trailing):
            let room = trailing(clip)
            span = TrimSpan(origin: clip.endOffset, lowest: room.lowest, highest: room.highest, isFrameLocked: isFrameLocked(clip))
            span.footage[ClipEdgeID(clipID: clip.id, edge: .trailing)] = room.footage
            if let ripple = rippleRoom(after: clip, among: others, in: timeline) {
                span.highest = CMTimeMinimum(span.highest, CMTimeAdd(clip.endOffset, ripple.room))
            }
        case .ripple(.leading):
            let room = leading(clip)
            span = TrimSpan(origin: clip.startOffset, lowest: room.lowest, highest: room.highest, isFrameLocked: isFrameLocked(clip))
            span.footage[ClipEdgeID(clipID: clip.id, edge: .leading)] = room.footage
            // Drawn out, its end goes as far later as its start does earlier.
            if let ripple = rippleRoom(after: clip, among: others, in: timeline) {
                span.lowest = CMTimeMaximum(span.lowest, CMTimeSubtract(clip.startOffset, ripple.room))
            }
        case .roll(let edge):
            guard let other = neighbour(of: clip, at: edge, among: others) else { return nil }
            let (before, after) = edge == .leading ? (other, clip) : (clip, other)
            let out = trailing(before), into = leading(after)
            span = TrimSpan(
                origin: after.startOffset, lowest: CMTimeMaximum(out.lowest, into.lowest), highest: CMTimeMinimum(out.highest, into.highest),
                isFrameLocked: isFrameLocked(before) || isFrameLocked(after), before: before, after: after
            )
            // A transition there keeps to the scenes the clips show, which
            // are told more closely than a trim's.
            if let joint = joint(at: after.id, in: timeline.id, layer: layerID, sceneTracks: sceneTracks) {
                span.lowest = CMTimeMaximum(span.lowest, CMTimeSubtract(joint.cut, joint.spareHead))
                span.highest = CMTimeMinimum(span.highest, CMTimeAdd(joint.cut, joint.spareTail))
            }
            span.footage[ClipEdgeID(clipID: before.id, edge: .trailing)] = out.footage
            span.footage[ClipEdgeID(clipID: after.id, edge: .leading)] = into.footage
        case .slide:
            let before = neighbour(of: clip, at: .leading, among: others), after = neighbour(of: clip, at: .trailing, among: others)
            let start = clip.startOffset, length = clip.placedDuration
            span = TrimSpan(
                origin: start, lowest: timeline.layer(id: layerID)?.earliestStart ?? .zero, highest: CMTimeAdd(start, far),
                isFrameLocked: [clip, before, after].contains { $0.map(isFrameLocked) ?? false }, before: before, after: after
            )
            if let before {
                let room = trailing(before)
                span.lowest = CMTimeMaximum(span.lowest, room.lowest)
                span.highest = CMTimeMinimum(span.highest, room.highest)
                span.footage[ClipEdgeID(clipID: before.id, edge: .trailing)] = room.footage
            } else if let end = others.filter({ $0.endOffset <= start }).map(\.endOffset).max() {
                span.lowest = CMTimeMaximum(span.lowest, end)
            }
            // What bounds the clip's end bounds its start by its length less.
            if let after {
                let room = leading(after)
                span.lowest = CMTimeMaximum(span.lowest, CMTimeSubtract(room.lowest, length))
                span.highest = CMTimeMinimum(span.highest, CMTimeSubtract(room.highest, length))
                span.footage[ClipEdgeID(clipID: after.id, edge: .leading)] = room.footage.map { CMTimeSubtract($0, length) }
            } else if let next = others.filter({ $0.startOffset >= clip.endOffset }).map(\.startOffset).min() {
                span.highest = CMTimeMinimum(span.highest, CMTimeSubtract(next, length))
            }
        }
        span.lowest = timeline.placementTime(span.lowest, .up, frameLocked: span.isFrameLocked)
        span.highest = timeline.placementTime(span.highest, .down, frameLocked: span.isFrameLocked)
        // Where it is now is always allowed, even for a clip that is past
        // its scene already: no edit moves it the other way from the drag.
        span.lowest = CMTimeMinimum(span.lowest, span.origin)
        span.highest = CMTimeMaximum(span.highest, span.origin)
        return span
    }

    /// The clips `edit` trims or moves, once what it moves is at `place`.
    private func trimmed(_ edit: TrimEdit, clip: TimelineClip, span: TrimSpan, to place: CMTime, in timeline: Timeline) -> [TimelineClip] {
        func ending(_ clip: TimelineClip, at time: CMTime) -> TimelineClip {
            var changed = clip
            changed.setTrailingEdge(at: time)
            return changed
        }
        func beginning(_ clip: TimelineClip, at time: CMTime) -> TimelineClip {
            var changed = clip
            changed.setLeadingEdge(at: time)
            return beginningAgain(changed)
        }
        switch edit {
        case .ripple(.trailing):
            return [ending(clip, at: place)]
        case .ripple(.leading):
            var changed = beginning(clip, at: place)
            changed.startOffset = clip.startOffset
            return [changed]
        case .roll:
            return [span.before.map { ending($0, at: place) }, span.after.map { beginning($0, at: place) }].compactMap(\.self)
        case .slide:
            var moved = clip
            moved.startOffset = place
            // A retimed end can be a hair off its frame; the next clip isn't.
            let end = span.after.map { timeline.placementTime(moved.endOffset, .nearest, frameLocked: isFrameLocked($0)) }
            return [span.before.map { ending($0, at: place) }, moved, span.after.flatMap { after in end.map { beginning(after, at: $0) } }]
                .compactMap(\.self)
        }
    }

    /// Fits the transitions joining any of `ids` to a clip beside it to the
    /// footage left in `edited`. False when one that had a frame of spare
    /// footage in `original` has none now.
    private func refitJoints(
        beside ids: [UUID], in edited: inout Timeline, layer index: Int, from original: Timeline, sceneTracks: [UUID: ChangeScoreTrack]?
    ) -> Bool {
        let was = original.layers[index].clips
        var incoming: [UUID] = []
        for id in ids {
            guard let clip = was.first(id: id) else { continue }
            for joined in [clip, successor(joining: clip, among: was)].compactMap(\.self) where joined.transitionIn != nil && !incoming.contains(joined.id) {
                incoming.append(joined.id)
            }
        }
        for id in incoming {
            guard let old = was.first(id: id), let transition = old.transitionIn,
                  let oldBefore = predecessor(joining: old, among: was),
                  fittedJoint(duration: transition.duration, lead: transition.lead, outgoing: oldBefore, incoming: old, in: original, sceneTracks: sceneTracks) != nil
            else {
                continue
            }
            let clips = edited.layers[index].clips
            guard let position = clips.firstIndex(id: id), let before = predecessor(joining: clips[position], among: clips) else { continue }
            guard let fit = fittedJoint(
                duration: transition.duration, lead: transition.lead, outgoing: before, incoming: clips[position], in: edited, sceneTracks: sceneTracks
            ) else {
                return false
            }
            edited.layers[index].clips[position].transitionIn?.duration = fit.duration
            edited.layers[index].clips[position].transitionIn?.lead = fit.lead
        }
        return true
    }

    /// A clip of a source with no start, drawn out before zero in it, with
    /// its source time begun again at its start (see `trimClipStart`).
    /// Others as they are.
    func beginningAgain(_ clip: TimelineClip) -> TimelineClip {
        guard hasEndlessSource(clip), sourceFold(of: clip) == nil, !clip.isReversed, clip.trimStart < .zero else { return clip }
        var changed = clip
        let delta = CMTimeMultiply(clip.trimStart, multiplier: -1)
        changed.trimStart = .zero
        changed.trimEnd = CMTimeAdd(clip.trimEnd, delta)
        changed.shiftSourceTimes(by: delta)
        return changed
    }
}

// MARK: - Edit points

/// A side of an edit point picked with the Trim tool, for the keys to move:
/// `edit` is a ripple of one clip's edge, or a roll of the cut.
struct EditPoint: Hashable, Sendable {
    var layerID: UUID
    var clipID: UUID
    var edit: TrimEdit
}

/// Which part of an edit point the keys pick: the end of the clip before
/// it, the start of the clip after it, or both.
enum EditPointSide: Sendable {
    case left, right, both
}

extension EditingProject {
    /// The edit point nearest `time` on a layer, and `side` of it: where a
    /// clip ends for the left side, where one starts for the right, and
    /// where two meet for both. The first of two as near. Nil when the
    /// layer has none.
    func editPoint(nearest time: CMTime, side: EditPointSide, in timelineID: UUID, layer layerID: UUID) -> EditPoint? {
        guard let clips = timeline(id: timelineID)?.layer(id: layerID)?.clips else { return nil }
        let places: [(time: CMTime, clipID: UUID)] = clips.compactMap { clip in
            switch side {
            case .left: (clip.endOffset, clip.id)
            case .right: (clip.startOffset, clip.id)
            case .both: neighbour(of: clip, at: .leading, among: clips) == nil ? nil : (clip.startOffset, clip.id)
            }
        }
        func distance(_ place: CMTime) -> CMTime { CMTimeAbsoluteValue(CMTimeSubtract(place, time)) }
        guard let nearest = places.min(by: { (distance($0.time), $0.time) < (distance($1.time), $1.time) }) else { return nil }
        let edit: TrimEdit = switch side {
        case .left: .ripple(.trailing)
        case .right: .ripple(.leading)
        case .both: .roll(.leading)
        }
        return EditPoint(layerID: layerID, clipID: nearest.clipID, edit: edit)
    }

    /// The clips a trim preview compares for `edit`: the one that plays up
    /// to the cut (or before a clip that slides) and the one after it.
    func clipsBeside(_ edit: TrimEdit, of id: UUID, among clips: [TimelineClip]) -> (outgoing: TimelineClip?, incoming: TimelineClip?) {
        guard let clip = clips.first(id: id) else { return (nil, nil) }
        return switch edit {
        case .ripple(.trailing), .roll(.trailing): (clip, neighbour(of: clip, at: .trailing, among: clips))
        case .ripple(.leading), .roll(.leading): (neighbour(of: clip, at: .leading, among: clips), clip)
        case .slide: (neighbour(of: clip, at: .leading, among: clips), neighbour(of: clip, at: .trailing, among: clips))
        }
    }
}
