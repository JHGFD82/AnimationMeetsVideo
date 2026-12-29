import CoreMedia
import Foundation

// Working on several clips at once: the clips a lasso picks up are copied,
// pasted, duplicated, deleted or put in a timeline of their own together
// (see docs/timeline.md, "Selecting several clips").

/// Clips copied together from a timeline, keeping where they sit relative
/// to each other in time and across layers.
struct ClipGroupBundle: Equatable {
    /// In the order they should be pasted: by start, then top layer first.
    var bundles: [ClipBundle]
    /// Where the earliest of them starts.
    var start: CMTime
    /// Where the latest of them ends.
    var end: CMTime
}

extension EditingProject {
    /// The clips with these IDs in a timeline, for a copy; nil when none of
    /// them is there.
    func clipGroup(_ ids: Set<UUID>, in timelineID: UUID) -> ClipGroupBundle? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        var found: [(layer: Int, bundle: ClipBundle)] = []
        for (index, layer) in timeline.layers.enumerated() {
            for clip in layer.clips where ids.contains(clip.id) {
                found.append((index, ClipBundle(
                    clip: clip, layerKind: layer.kind, timelineID: timelineID, layerID: layer.id,
                    sources: pasteSources(for: [clip])
                )))
            }
        }
        guard let first = found.first else { return nil }
        found.sort { ($0.bundle.clip.startOffset, $0.layer) < ($1.bundle.clip.startOffset, $1.layer) }
        let start = found.map(\.bundle.clip.startOffset).reduce(first.bundle.clip.startOffset) { CMTimeMinimum($0, $1) }
        let end = found.map(\.bundle.clip.endOffset).reduce(first.bundle.clip.endOffset) { CMTimeMaximum($0, $1) }
        return ClipGroupBundle(bundles: found.map(\.bundle), start: start, end: end)
    }

    /// Whether every clip of `group` can go into a timeline.
    func canPaste(_ group: ClipGroupBundle, into timelineID: UUID) -> Bool {
        !group.bundles.isEmpty && group.bundles.allSatisfy { canPaste($0, into: timelineID) }
    }

    /// Pastes copies of a group's clips with the earliest at `start`, each
    /// as `paste(_:in:onto:at:)` places one. Clips that came from one layer
    /// go onto one layer: back onto it in the timeline they came from, else
    /// onto a new layer made for the first of them. Returns where each went
    /// (empty when the group can't go into this timeline).
    @discardableResult
    mutating func paste(_ group: ClipGroupBundle, in timelineID: UUID, at start: CMTime) -> [(layerID: UUID, clipID: UUID)] {
        guard canPaste(group, into: timelineID) else { return [] }
        var placed: [(layerID: UUID, clipID: UUID)] = []
        var layerFor: [UUID: UUID] = [:]
        for bundle in group.bundles {
            let at = CMTimeAdd(start, CMTimeSubtract(bundle.clip.startOffset, group.start))
            guard let result = paste(bundle, in: timelineID, onto: layerFor[bundle.layerID], at: at) else { continue }
            layerFor[bundle.layerID] = result.layerID
            placed.append(result)
        }
        return placed
    }

    /// Puts copies of the clips right after the group on their own layers,
    /// moving what follows along. Returns the copies.
    @discardableResult
    mutating func duplicateClips(_ ids: Set<UUID>, in timelineID: UUID) -> [(layerID: UUID, clipID: UUID)] {
        guard let group = clipGroup(ids, in: timelineID) else { return [] }
        return paste(group, in: timelineID, at: group.end)
    }

    /// Copies of the clips, `delta` later (as far as `groupMoveDelta` lets
    /// them go), each onto its own layer or with `shift` onto the layer
    /// the shift takes its layer to: an Option-drag of clips picked
    /// together, which leaves them where they are. Each lands as a pasted
    /// clip does, making room on its layer. Returns the copies; none when
    /// the drag went nowhere.
    @discardableResult
    mutating func copyClips(_ ids: Set<UUID>, in timelineID: UUID, by delta: CMTime, across shift: LayerShift? = nil) -> [(layerID: UUID, clipID: UUID)] {
        guard let group = clipGroup(ids, in: timelineID), let tIndex = timelines.firstIndex(id: timelineID) else { return [] }
        guard let delta = groupMoveDelta(ids, in: timelineID, toward: delta, across: shift, copying: true) else { return [] }
        let grown = timelines[tIndex].withNewLayer(for: shift)
        let targets = shift.map { grown.layerTargets(of: ids, shiftedBy: $0) } ?? [:]
        guard delta != .zero || !targets.isEmpty else { return [] }
        if !targets.isEmpty { timelines[tIndex].layers = grown.layers }
        var placed: [(layerID: UUID, clipID: UUID)] = []
        for bundle in group.bundles {
            let onto = targets[bundle.layerID] ?? bundle.layerID
            if let copy = paste(bundle, in: timelineID, onto: onto, at: CMTimeAdd(bundle.clip.startOffset, delta)) {
                placed.append(copy)
            }
        }
        return placed
    }

    /// Removes the clips from their layers, which stay.
    mutating func deleteClips(_ ids: Set<UUID>, in timelineID: UUID) {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return }
        for l in timelines[tIndex].layers.indices {
            timelines[tIndex].layers[l].clips.removeAll { ids.contains($0.id) }
        }
    }

    /// Gives the clips with these IDs a color, or with nil their tone by
    /// kind back: the clips picked, or a layer's (its Color menu).
    mutating func setColor(_ color: BarColor?, ofClips ids: Set<UUID>, in timelineID: UUID) {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return }
        for layer in timelines[tIndex].layers.indices {
            for clip in timelines[tIndex].layers[layer].clips.indices where ids.contains(timelines[tIndex].layers[layer].clips[clip].id) {
                timelines[tIndex].layers[layer].clips[clip].color = color
            }
        }
    }

    /// Clear Layer: every clip of the layer deleted, as deleting them by
    /// hand does, and the layer kept with its name, kind, height, sound
    /// and settings.
    mutating func clearLayer(_ layerID: UUID, in timelineID: UUID) {
        guard let layer = timeline(id: timelineID)?.layer(id: layerID), !layer.clips.isEmpty else { return }
        deleteClips(Set(layer.clips.map(\.id)), in: timelineID)
    }

    /// Takes the clips out of a timeline into a new one of its own, with the
    /// same frame size, rate and colors, their layers and their places in
    /// time and across layers kept, starting at zero; then puts that
    /// timeline in their place as one clip, starting where the first of
    /// them did, on the lowest of their layers with room for it
    /// (`lowestLayer(taking:of:)`), or on a new one over them all when none
    /// has. A layer between two of theirs comes too, blank, so what is on
    /// either side stays as far apart. Songs among them stay: the
    /// music is the whole project's. Returns the new timeline and its clip;
    /// nil when none of the clips is there.
    @discardableResult
    mutating func nestClips(_ ids: Set<UUID>, in timelineID: UUID, named name: String) -> (timelineID: UUID, layerID: UUID, clipID: UUID)? {
        let songs = timeline(id: timelineID)?.layers.filter { $0.kind == .music }.flatMap(\.clips).map(\.id) ?? []
        let ids = ids.subtracting(songs)
        guard let group = clipGroup(ids, in: timelineID),
              let tIndex = timelines.firstIndex(id: timelineID)
        else { return nil }
        let source = timelines[tIndex]
        let nestedID = addTimeline(name: name, frameSize: source.frameSize, frameRate: source.frameRate, colorSpace: source.colorSpace)
        guard let nIndex = timelines.firstIndex(id: nestedID) else { return nil }

        // Their layers, topmost first, holding only the picked clips and
        // starting at zero; an adjustment's reach down to a layer left
        // behind goes back to every layer below.
        var layers: [TimelineLayer] = []
        let picking = source.layers.indices.filter { l in source.layers[l].clips.contains { ids.contains($0.id) } }
        for (l, layer) in source.layers.enumerated() {
            let picked = layer.clips.filter { ids.contains($0.id) }
            // Between two of a kind: pictures and sound are apart.
            let ofKind = picking.filter { source.layers[$0].kind == layer.kind }
            guard let first = ofKind.first, let last = ofKind.last, first <= l, l <= last else { continue }
            var copy = layer
            copy.clips = picked.map { clip in
                var moved = clip
                moved.startOffset = CMTimeSubtract(clip.startOffset, group.start)
                return moved
            }
            layers.append(copy)
        }
        let kept = Set(layers.map(\.id))
        let filled = Set(picking.map { source.layers[$0].id })
        for l in layers.indices {
            // One masked by a layer whose clips are left behind is no
            // longer cut: a blank mask would hide it.
            if layers[l].mask != nil, source.maskLayer(of: layers[l].id).map({ filled.contains($0.id) }) != true { layers[l].mask = nil }
            for c in layers[l].clips.indices {
                if let reach = layers[l].clips[c].reach, !kept.contains(reach) { layers[l].clips[c].reach = nil }
            }
        }
        timelines[nIndex].layers = layers
        deleteClips(ids, in: timelineID)

        let nested = timelines[nIndex]
        let clip = coveringWholeFrames(
            TimelineClip(source: .timeline(nestedID), startOffset: group.start, trimStart: .zero, trimEnd: nested.duration),
            in: timelines[tIndex]
        )
        if let onto = timelines[tIndex].lowestLayer(taking: clip, of: picking.map { source.layers[$0].id }) {
            timelines[tIndex].layers[onto].clips.append(clip)
            timelines[tIndex].layers[onto].clips.sort { $0.startOffset < $1.startOffset }
            return (nestedID, timelines[tIndex].layers[onto].id, clip.id)
        }
        let layer = TimelineLayer(customName: nil, kind: .video, clips: [clip])
        // Over them all, and under what was over them; of sound alone, at
        // the top.
        let above = picking.first { source.layers[$0].kind == .video } ?? 0
        timelines[tIndex].layers.insert(layer, at: above)
        return (nestedID, layer.id, clip.id)
    }
}

private extension Timeline {
    /// The lowest of the layers with these IDs that can take `clip`, a
    /// nested timeline of what was on them: a video layer with nothing left
    /// where it plays. A layer that is hidden, masked or a mask does
    /// something to all that is on it, which the others' clips had no part
    /// in, so it takes the clip only when all of it was there.
    func lowestLayer(taking clip: TimelineClip, of layerIDs: [UUID]) -> Int? {
        let masks = maskLayerIDs
        return layers.indices.last { l in
            let layer = layers[l]
            guard layerIDs.contains(layer.id), layer.kind == .video, !layer.isAdjustment else { return false }
            if layerIDs.count > 1, layer.isHidden || layer.mask != nil || masks.contains(layer.id) { return false }
            return layer.clips.allSatisfy { other in
                let start = CMTimeMaximum(other.startOffset, clip.startOffset), end = CMTimeMinimum(other.endOffset, clip.endOffset)
                return CMTimeSubtract(end, start) <= Self.abutmentTolerance
            }
        }
    }
}

extension EditingProject {
    /// Turns the clips with these IDs in a timeline off, or on again when
    /// all of them are off already, as V does. False when none is there.
    @discardableResult
    mutating func toggleEnabled(ofClips ids: Set<UUID>, in timelineID: UUID) -> Bool {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return false }
        let clips = timelines[tIndex].layers.flatMap(\.clips).filter { ids.contains($0.id) }
        guard !clips.isEmpty else { return false }
        let enabled = clips.allSatisfy { !$0.enabled }
        for layer in timelines[tIndex].layers.indices {
            for clip in timelines[tIndex].layers[layer].clips.indices where ids.contains(timelines[tIndex].layers[layer].clips[clip].id) {
                timelines[tIndex].layers[layer].clips[clip].enabled = enabled
            }
        }
        return true
    }

    /// How far the clips with these IDs can move together toward `delta`:
    /// whole frames of the timeline, and no further back than the earliest
    /// of them starting at zero.
    func groupMoveDelta(_ ids: Set<UUID>, in timelineID: UUID, toward delta: CMTime) -> CMTime {
        guard let timeline = timeline(id: timelineID) else { return .zero }
        let room = timeline.layers.flatMap { layer in
            layer.clips.filter { ids.contains($0.id) }.map { CMTimeSubtract(layer.earliestStart, $0.startOffset) }
        }
        guard let furthestBack = room.max() else { return .zero }
        let frame = timeline.frameDuration
        let whole = CMTimeMultiplyByFloat64(frame, multiplier: (delta.seconds / frame.seconds).rounded())
        return CMTimeMaximum(whole, furthestBack)
    }

    /// The same for clips and `sections` picked together, with `shift`
    /// taking the clips across layers. They keep clear of what stays:
    ///
    /// - Clips tied to the music that aren't among them hold their places,
    ///   so the clips stop at the nearest place, as near as one of them is
    ///   long, where none lands on one.
    /// - Sections stop at the ones before and after that aren't among them,
    ///   as one moved alone does.
    ///
    /// What is tied to a song that moves with them goes with it, and isn't
    /// in the way. Nil without such a place, which there always is on their
    /// own layers, where they are. `copying`, copies land and the clips
    /// themselves stay.
    func groupMoveDelta(
        _ ids: Set<UUID>, sections: Set<UUID> = [], in timelineID: UUID, toward delta: CMTime, across shift: LayerShift?,
        copying: Bool = false
    ) -> CMTime? {
        guard let timeline = timeline(id: timelineID) else { return groupMoveDelta(ids, in: timelineID, toward: delta) }
        let bounds = timeline.moveBounds(ofSections: sections, with: ids)
        let frame = timeline.frameDuration
        /// `delta`, in whole frames, as near as the timeline's start and the
        /// sections in the way let it be.
        func clamped(_ delta: CMTime) -> CMTime {
            var result = ids.isEmpty ? timeline.frameAligned(delta, .nearest) : groupMoveDelta(ids, in: timelineID, toward: delta)
            // Sound can stop between frames at the start; sections can't.
            if !sections.isEmpty { result = timeline.frameAligned(result, .up) }
            return CMTimeMinimum(CMTimeMaximum(result, bounds.earliest), bounds.latest)
        }
        func frames(_ time: CMTime) -> Double { time.seconds / frame.seconds }

        let asked = clamped(delta)
        let grown = timeline.withNewLayer(for: shift)
        let targets = shift.map { grown.layerTargets(of: ids, shiftedBy: $0) } ?? [:]
        // The deltas, in frames, that would land one on one that stays:
        // those between `low` and `high`.
        var taken: [(low: Double, high: Double)] = []
        var longest = 0.0
        for layer in timeline.layers {
            let moving = layer.clips.filter { ids.contains($0.id) }
            guard !moving.isEmpty, let onto = targets[layer.id] == nil ? layer : timeline.layer(id: targets[layer.id]!) else { continue }
            let held = onto.clips.filter { $0.isHeldByMusic && (copying || !timeline.goes($0, with: ids)) }
            for clip in moving {
                longest = max(longest, frames(clip.placedDuration))
                for other in held {
                    // A hair of overlap is rounding (F140), not a clip there.
                    taken.append((
                        (frames(CMTimeSubtract(other.startOffset, clip.endOffset)) + 1e-3).rounded(.down),
                        (frames(CMTimeSubtract(other.endOffset, clip.startOffset)) - 1e-3).rounded(.up)
                    ))
                }
            }
        }
        guard !taken.isEmpty else { return asked }
        let wanted = frames(asked).rounded()
        var later = wanted, earlier = wanted
        for span in taken.sorted(by: { $0.low < $1.low }) where span.low < later && later < span.high { later = span.high }
        for span in taken.sorted(by: { $0.high > $1.high }) where span.low < earlier && earlier < span.high { earlier = span.low }
        if later == wanted { return asked }
        // Of those they can go to together.
        let free = [earlier, later].filter { place in
            frames(clamped(CMTimeMultiplyByFloat64(frame, multiplier: place))).rounded() == place
        }
        guard let nearest = free.min(by: { abs($0 - wanted) < abs($1 - wanted) }),
              abs(nearest - wanted) < longest || (targets.isEmpty && !copying)
        else { return nil }
        return CMTimeMultiplyByFloat64(frame, multiplier: nearest)
    }

    /// Moves the clips with these IDs, and `sections`, by `delta` together
    /// (see `groupMoveDelta`), each clip on its own layer, or with `shift`
    /// across layers too (see `LayerShift`). Clips not among them that would be
    /// covered are pushed later on their layer, but for those tied to the
    /// music, which stay. Songs among them carry the
    /// footage attached to them, picked or not, as `followMusic(from:)`
    /// runs after the edit. False when nothing moved.
    @discardableResult
    mutating func moveClips(
        _ ids: Set<UUID>, sections: Set<UUID> = [], in timelineID: UUID, by delta: CMTime, across shift: LayerShift? = nil
    ) -> Bool {
        guard let delta = groupMoveDelta(ids, sections: sections, in: timelineID, toward: delta, across: shift),
              let tIndex = timelines.firstIndex(id: timelineID)
        else { return false }
        let grown = timelines[tIndex].withNewLayer(for: shift)
        let targets = shift.map { grown.layerTargets(of: ids, shiftedBy: $0) } ?? [:]
        guard delta != .zero || !targets.isEmpty else { return false }
        if !targets.isEmpty { timelines[tIndex].layers = grown.layers }
        let timeline = timelines[tIndex]
        // All lifted off their layers first, so one clip never lands on
        // another that is on its way off.
        var landing: [UUID: [TimelineClip]] = [:]
        for layer in timeline.layers {
            let target = targets[layer.id].flatMap { timeline.layer(id: $0) } ?? layer
            for var clip in layer.clips where ids.contains(clip.id) {
                let start = CMTimeMaximum(target.earliestStart, CMTimeAdd(clip.startOffset, delta))
                clip.startOffset = timeline.placementTime(start, .nearest, frameLocked: isFrameLocked(clip))
                landing[target.id, default: []].append(clip)
            }
        }
        let moved = timeline.sections.contains { sections.contains($0.id) }
        guard !landing.isEmpty || moved else { return false }
        if moved, delta != .zero {
            for s in timeline.sections.indices where sections.contains(timeline.sections[s].id) {
                timelines[tIndex].sections[s].start = CMTimeAdd(timeline.sections[s].start, delta)
                timelines[tIndex].sections[s].end = CMTimeAdd(timeline.sections[s].end, delta)
            }
        }
        for l in timeline.layers.indices {
            let staying = timeline.layers[l].clips.filter { !ids.contains($0.id) }
            let arriving = landing[timeline.layers[l].id] ?? []
            if arriving.isEmpty {
                // Only left: nothing to make room for.
                if staying.count != timeline.layers[l].clips.count { timelines[tIndex].layers[l].clips = staying }
            } else {
                let held = staying.filter { $0.isHeldByMusic && !timeline.goes($0, with: ids) }.map(\.id)
                timelines[tIndex].layers[l].clips = makingRoom(for: ids.union(held), among: staying + arriving, in: timeline)
            }
        }
        return true
    }
}

/// Clips moving up or down together: those on one sort of layer (a kind's
/// ordinary layers, or its adjustment layers) go `by` layers of that sort
/// down, or up when negative. Picked clips on other sorts stay on their
/// layers, since a video layer up has no meaning for sound.
struct LayerShift: Equatable {
    var kind: LayerKind
    var isAdjustment = false
    var by: Int
    /// The end a layer of that sort is made at first, for the clips that
    /// go past the last one there; nil while there are layers enough.
    var newLayerAt: LayerEnd?

    func moves(_ layer: TimelineLayer) -> Bool {
        layer.kind == kind && layer.isAdjustment == isAdjustment
    }
}

extension Timeline {
    /// Whether `clip` moves when the clips with these IDs do: one of them,
    /// or tied to a song that is.
    fileprivate func goes(_ clip: TimelineClip, with ids: Set<UUID>) -> Bool {
        if ids.contains(clip.id) { return true }
        guard let tie = clip.music, let song = song(following: tie, near: clip.startOffset) else { return false }
        return ids.contains(song.id)
    }

    /// How far the sections with these IDs can move together: up to the
    /// ones that aren't among them, or the timeline's start. Those following
    /// a song among `clips`, moving with them, go too and aren't in the way.
    func moveBounds(ofSections ids: Set<UUID>, with clips: Set<UUID>) -> (earliest: CMTime, latest: CMTime) {
        var bounds = (earliest: CMTime.negativeInfinity, latest: CMTime.positiveInfinity)
        guard !ids.isEmpty else { return bounds }
        let staying = sections.filter { section in
            guard !ids.contains(section.id) else { return false }
            guard section.followsMusic, let tie = section.music, let song = song(following: tie, near: section.start) else { return true }
            return !clips.contains(song.id)
        }
        for section in sections where ids.contains(section.id) {
            let before = staying.filter { $0.end <= section.start }.map(\.end).max() ?? .zero
            bounds.earliest = CMTimeMaximum(bounds.earliest, CMTimeSubtract(before, section.start))
            if let after = staying.filter({ $0.start >= section.end }).map(\.start).min() {
                bounds.latest = CMTimeMinimum(bounds.latest, CMTimeSubtract(after, section.end))
            }
        }
        return bounds
    }

    /// The shift that takes the clips with these IDs `by` layers down (up
    /// when negative) with those on `layerID`, or as far that way as there
    /// are layers for all of them, so they keep their places among
    /// themselves. Nil when they can't move that way.
    func layerShift(of ids: Set<UUID>, with layerID: UUID, by: Int) -> LayerShift? {
        guard let layer = layer(id: layerID) else { return nil }
        var shift = LayerShift(kind: layer.kind, isAdjustment: layer.isAdjustment, by: by)
        let lanes = layers.filter(shift.moves)
        let held = lanes.indices.filter { index in lanes[index].clips.contains { ids.contains($0.id) } }
        guard let first = held.first, let last = held.last else { return nil }
        shift.by = by.clamped(between: -first, and: lanes.count - 1 - last)
        return shift.by == 0 ? nil : shift
    }

    /// The shift that takes the clips with these IDs past the layers at
    /// `end`, those furthest that way onto a layer made for them, with
    /// those on `layerID`. Nil where that gains nothing (`gainsLayer`).
    func layerShift(of ids: Set<UUID>, with layerID: UUID, past end: LayerEnd, copying: Bool = false) -> LayerShift? {
        guard let layer = layer(id: layerID),
              gainsLayer(at: NewLayerPlace(kind: layer.kind, end: end), movingClips: ids, copying: copying)
        else { return nil }
        var shift = LayerShift(kind: layer.kind, isAdjustment: layer.isAdjustment, by: 0, newLayerAt: end)
        let grown = withNewLayer(for: shift)
        let lanes = grown.layers.filter(shift.moves)
        guard let from = lanes.firstIndex(id: layerID),
              let past = grown.layerShift(of: ids, with: layerID, by: end == .top ? -from : lanes.count - 1 - from)
        else { return nil }
        shift.by = past.by
        return shift
    }

    /// The timeline with the layer `shift` makes, if it makes one, empty.
    func withNewLayer(for shift: LayerShift?, id: UUID = UUID()) -> Timeline {
        guard let shift, let end = shift.newLayerAt else { return self }
        var grown = self
        var layer = TimelineLayer(customName: nil, kind: shift.kind, clips: [])
        layer.id = id
        layer.isAdjustment = shift.isAdjustment
        grown.addLayer(layer, at: end)
        return grown
    }

    /// The shift for a clip on `layerID` dragged onto `targetID`; nil onto
    /// its own layer, or one of another sort.
    func layerShift(of ids: Set<UUID>, from layerID: UUID, onto targetID: UUID) -> LayerShift? {
        guard let layer = layer(id: layerID) else { return nil }
        let lanes = layers.filter(LayerShift(kind: layer.kind, isAdjustment: layer.isAdjustment, by: 0).moves)
        guard let from = lanes.firstIndex(id: layerID), let to = lanes.firstIndex(id: targetID) else { return nil }
        return layerShift(of: ids, with: layerID, by: to - from)
    }

    /// Where `shift` takes the clips with these IDs: the layer each layer's
    /// go to, for the layers they leave.
    func layerTargets(of ids: Set<UUID>, shiftedBy shift: LayerShift) -> [UUID: UUID] {
        let lanes = layers.filter(shift.moves)
        var targets: [UUID: UUID] = [:]
        for (index, lane) in lanes.enumerated() where lane.clips.contains(where: { ids.contains($0.id) }) {
            // One out of reach moves none: they go together or not at all.
            guard shift.by != 0, lanes.indices.contains(index + shift.by) else { return [:] }
            targets[lane.id] = lanes[index + shift.by].id
        }
        return targets
    }
}

extension Timeline {
    /// The clips from one clip to another, as Shift-click picks them: on
    /// the layers from the first's to the second's, every clip that
    /// overlaps the time from the earlier start to the later end.
    func clipRange(from anchorID: UUID, to clipID: UUID) -> Set<UUID> {
        guard let a = layers.firstIndex(where: { $0.clips.contains { $0.id == anchorID } }),
              let b = layers.firstIndex(where: { $0.clips.contains { $0.id == clipID } }),
              let anchor = layers[a].clips.first(where: { $0.id == anchorID }),
              let clip = layers[b].clips.first(where: { $0.id == clipID })
        else { return [clipID] }
        let start = CMTimeMinimum(anchor.startOffset, clip.startOffset)
        let end = CMTimeMaximum(anchor.endOffset, clip.endOffset)
        var ids: Set<UUID> = [anchorID, clipID]
        for layer in layers[min(a, b)...max(a, b)] {
            for candidate in layer.clips where candidate.startOffset < end && start < candidate.endOffset {
                ids.insert(candidate.id)
            }
        }
        return ids
    }
}
