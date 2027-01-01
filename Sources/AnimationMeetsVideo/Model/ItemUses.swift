import CoreMedia
import Foundation

// Where the project's timelines use an asset or a timeline, for Find All
// and for removing one from the browser (see docs/browser.md, "Removing"
// and "Finding uses"). Removing one takes its uses with it, so no clip or
// effect is left pointing at nothing; it is undoable as any edit, and a
// removed asset's files stay in the package (docs/project-package.md).

/// Something the browser lists that timelines can use.
enum UsedItem: Hashable {
    case media(UUID)
    case timeline(UUID)
    /// A shape, or the pieces it was cut into, each a clip of its own.
    case shape(ShapeFamily)
}

/// One place a timeline uses an asset or a timeline: a clip of it, the
/// input of one of a clip's effects, or the matte of a clip's matte wipe.
/// The times are the clip's on its timeline.
struct ItemUse: Identifiable, Equatable {
    var timelineID: UUID
    var layerID: UUID
    var clipID: UUID
    /// The effect taking it as its input; nil for a clip of it.
    var effectID: UUID?
    /// The end of the clip whose matte wipe reads its map from it.
    var matteOf: TransitionEdge?
    var start: CMTime
    var end: CMTime

    var id: String { "\(clipID)|\(effectID?.uuidString ?? matteOf.map { "matte \($0)" } ?? "clip")" }
    var duration: CMTime { CMTimeSubtract(end, start) }
    var isEffectInput: Bool { effectID != nil }
    var isClip: Bool { effectID == nil && matteOf == nil }
}

extension EditingProject {
    /// Every use of `item`, in the order of the timelines, top layer first,
    /// then by time. With `range` (an asset's original time, such as a
    /// scene's), only clips and inputs playing some of it count.
    func uses(of item: UsedItem, within range: CMTimeRange? = nil) -> [ItemUse] {
        var found: [ItemUse] = []
        var pieces: Set<UUID> = []
        if case .shape(let family) = item { pieces = clips(ofShape: family) }
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips.sorted(by: { $0.startOffset < $1.startOffset }) {
                    func use(_ effectID: UUID? = nil, matteOf edge: TransitionEdge? = nil) -> ItemUse {
                        ItemUse(
                            timelineID: timeline.id, layerID: layer.id, clipID: clip.id, effectID: effectID, matteOf: edge,
                            start: clip.startOffset, end: clip.endOffset
                        )
                    }
                    let played = clip.playedRange
                    if Self.source(clip.source, is: item) || pieces.contains(clip.id), Self.overlaps(played.start, played.end, range) {
                        found.append(use())
                    }
                    for effect in clip.effects {
                        guard let input = effect.input, Self.source(input.source, is: item) else { continue }
                        let end = input.loops ? CMTime.positiveInfinity : CMTimeAdd(input.offset, clip.placedDuration)
                        if Self.overlaps(input.offset, end, range) { found.append(use(effect.id)) }
                    }
                    // A matte wipe reads its video's first frame alone.
                    for (edge, transition) in clip.transitions where transition.matteAsset.map({ item == .media($0) }) == true {
                        // A map is the video's first frame; lines play it.
                        let start = CMTime(seconds: transition.fillFootage?.start ?? 0, preferredTimescale: 600)
                        let end = CMTimeAdd(start, transition.fillFootage == nil ? CMTime(value: 1, timescale: 1000) : transition.duration)
                        if Self.overlaps(start, end, range) { found.append(use(matteOf: edge)) }
                    }
                }
            }
        }
        return found
    }

    /// Whether anything uses `item`: `uses(of:)` isn't empty, found without
    /// listing them, since every browser row's menu asks.
    func isUsed(_ item: UsedItem) -> Bool {
        if case .shape(let family) = item { return !clips(ofShape: family).isEmpty }
        return timelines.contains { timeline in
            timeline.layers.contains { layer in
                layer.clips.contains { clip in
                    Self.source(clip.source, is: item) || clip.effects.contains { effect in
                        effect.input.map { Self.source($0.source, is: item) } ?? false
                    } || clip.transitions.contains { $0.transition.matteAsset.map { item == .media($0) } ?? false }
                }
            }
        }
    }

    private static func source(_ source: ClipSource, is item: UsedItem) -> Bool {
        switch item {
        case .media(let id): source == .media(id)
        case .timeline(let id): source == .timeline(id)
        // Known by the clip, not by what it plays.
        case .shape: false
        }
    }

    private static func source(_ source: EffectInput.Source, is item: UsedItem) -> Bool {
        switch item {
        case .media(let id): source == .asset(id)
        case .timeline(let id): source == .timeline(id)
        case .shape: false
        }
    }

    private static func overlaps(_ start: CMTime, _ end: CMTime, _ range: CMTimeRange?) -> Bool {
        guard let range else { return true }
        return start < range.end && end > range.start
    }

    /// Takes the assets out of the project with their uses: every clip of
    /// them is deleted (its layer stays), an effect taking one as its input
    /// lets go of it, a matte wipe reading one goes back to noise, a clip
    /// tied to one as its music is untied, and what the clip bin has of
    /// them goes.
    /// Returns those taken out.
    @discardableResult
    mutating func removeMedia(_ ids: some Sequence<UUID>) -> [UUID] {
        let removed = Set(ids.filter { mediaClip(id: $0) != nil })
        guard !removed.isEmpty else { return [] }
        removeUses { clip in
            if case .media(let id) = clip.source { return removed.contains(id) }
            return false
        } input: { source in
            if case .asset(let id) = source { return removed.contains(id) }
            return false
        }
        for t in timelines.indices {
            for s in timelines[t].sections.indices {
                if let music = timelines[t].sections[s].music, removed.contains(music.assetID) { timelines[t].sections[s].music = nil }
            }
            for l in timelines[t].layers.indices {
                for c in timelines[t].layers[l].clips.indices {
                    if let music = timelines[t].layers[l].clips[c].music, removed.contains(music.assetID) {
                        timelines[t].layers[l].clips[c].music = nil
                    }
                    for edge in [\TimelineClip.transitionIn, \.transitionOut] {
                        if case .clip(let id)? = timelines[t].layers[l].clips[c][keyPath: edge]?.options.matte, removed.contains(id) {
                            timelines[t].layers[l].clips[c][keyPath: edge]?.options.matte = .noise
                        }
                    }
                }
            }
        }
        clips.removeAll { removed.contains($0.id) }
        clipBin.removeAll { removed.contains($0.assetID) }
        return Array(removed)
    }

    /// Any timeline but the main one can be deleted.
    func canDeleteTimeline(_ timelineID: UUID) -> Bool {
        timelineID != rootTimelineID && timeline(id: timelineID) != nil
    }

    /// Deletes the timelines among `ids` that can be deleted, with their
    /// uses: every clip embedding one is deleted (its layer stays), and an
    /// effect taking one as its input lets go of it. What a deleted
    /// timeline embedded stays. Returns those deleted.
    @discardableResult
    mutating func deleteTimelines(_ ids: some Sequence<UUID>) -> [UUID] {
        let deleted = Set(ids.filter(canDeleteTimeline))
        guard !deleted.isEmpty else { return [] }
        timelines.removeAll { deleted.contains($0.id) }
        removeUses { clip in
            if case .timeline(let id) = clip.source { return deleted.contains(id) }
            return false
        } input: { source in
            if case .timeline(let id) = source { return deleted.contains(id) }
            return false
        }
        return Array(deleted)
    }

    /// Deletes a shape, with every piece it was cut into (their layers
    /// stay). Its copies are other shapes. Returns the clips deleted.
    @discardableResult
    mutating func deleteShapes(_ family: ShapeFamily) -> Set<UUID> {
        let deleted = clips(ofShape: family)
        guard !deleted.isEmpty else { return [] }
        removeUses { deleted.contains($0.id) } input: { _ in false }
        return deleted
    }

    /// Deletes the clips `clip` picks, and takes the inputs `input` picks
    /// off the effects of those left.
    private mutating func removeUses(clip picksClip: (TimelineClip) -> Bool, input picksInput: (EffectInput.Source) -> Bool) {
        for t in timelines.indices {
            for l in timelines[t].layers.indices {
                timelines[t].layers[l].clips.removeAll(where: picksClip)
                for c in timelines[t].layers[l].clips.indices {
                    for e in timelines[t].layers[l].clips[c].effects.indices
                    where timelines[t].layers[l].clips[c].effects[e].input.map({ picksInput($0.source) }) == true {
                        timelines[t].layers[l].clips[c].effects[e].input = nil
                    }
                }
            }
        }
    }
}
