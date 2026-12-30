import Foundation

/// What a copied clip needs from the project it was copied in, so it can
/// be pasted into another project: the media it plays and the timelines
/// it embeds, with everything those need in turn, and what its effects
/// take as inputs and its matte wipes as mattes. Pasting adds whatever the project lacks, by ID, so
/// pasting into the same project adds nothing.
struct PasteSources: Equatable {
    var media: [MediaClip] = []
    var timelines: [Timeline] = []

    func hasMedia(_ id: UUID) -> Bool { media.contains { $0.id == id } }
    func hasTimeline(_ id: UUID) -> Bool { timelines.contains { $0.id == id } }
}

extension EditingProject {
    /// What `clips` need from this project to be pasted into another.
    func pasteSources(for clips: [TimelineClip]) -> PasteSources {
        var sources = PasteSources()
        var seenMedia: Set<UUID> = []
        var seenTimelines: Set<UUID> = []

        func needMedia(_ id: UUID) {
            guard seenMedia.insert(id).inserted, let media = mediaClip(id: id) else { return }
            sources.media.append(media)
        }
        func needTimeline(_ id: UUID) {
            guard seenTimelines.insert(id).inserted, let nested = timeline(id: id) else { return }
            sources.timelines.append(nested)
            for clip in nested.layers.flatMap(\.clips) { need(clip) }
        }
        func need(_ clip: TimelineClip) {
            switch clip.source {
            case .media(let id): needMedia(id)
            case .timeline(let id): needTimeline(id)
            case .adjustment, .graphic: break
            }
            for effect in clip.effects + clip.audioEffects {
                switch effect.input?.source {
                case .asset(let id)?: needMedia(id)
                case .timeline(let id)?: needTimeline(id)
                case nil: break
                }
            }
            for (_, transition) in clip.transitions { transition.matteAsset.map(needMedia) }
        }
        for clip in clips { need(clip) }
        return sources
    }

    /// Adds the media and timelines of `sources` this project doesn't have.
    /// Returns the IDs of the media added.
    @discardableResult
    mutating func adopt(_ sources: PasteSources) -> [UUID] {
        var added: [UUID] = []
        for media in sources.media where mediaClip(id: media.id) == nil {
            clips.append(media)
            added.append(media.id)
        }
        for nested in sources.timelines where timeline(id: nested.id) == nil {
            timelines.append(nested)
        }
        return added
    }

    /// The names of the patterns, nested timelines and media of `sources`
    /// this project has too and that aren't as they were where they were
    /// copied: a paste plays the project's. None for a clip copied here.
    func differing(from sources: PasteSources, copiedIn timelineID: UUID) -> [String] {
        guard timeline(id: timelineID) == nil else { return [] }
        let changed = sources.timelines.filter { copied in timeline(id: copied.id).map { $0 != copied } ?? false }
        let media = sources.media.filter { copied in
            mediaClip(id: copied.id).map { $0.kind != copied.kind || $0.duration != copied.duration || $0.alignmentOffset != copied.alignmentOffset } ?? false
        }
        return changed.map(\.name) + media.map(\.name)
    }

    /// What to say of a paste of `bundles` that plays things of this
    /// project's that aren't as they were copied; nil when all are.
    func differenceNote(pasting bundles: [ClipBundle]) -> String? {
        var names: [String] = []
        for bundle in bundles {
            for name in differing(from: bundle.sources, copiedIn: bundle.timelineID) where !names.contains(name) { names.append(name) }
        }
        guard !names.isEmpty else { return nil }
        let quoted = names.map { "\u{201C}\($0)\u{201D}" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let kept = "This project has its own \(quoted), which differ\(names.count == 1 ? "s" : "") from what was copied, and the paste uses \(names.count == 1 ? "it" : "them")."
        return bundles.contains { $0.pattern != nil } ? kept + " Paste as New Pattern brings in the pattern as copied." : kept
    }
}

extension ClipBundle {
    /// The pattern its clip places; nil for any other clip.
    var pattern: Timeline? {
        guard case .timeline(let id) = clip.source else { return nil }
        return sources.timelines.first { $0.id == id && $0.isPattern }
    }

    /// Paste as New Pattern, of one clip (`asNewPatterns`).
    func asNewPattern(in project: EditingProject) -> ClipBundle? {
        [self].asNewPatterns(in: project)?.first
    }
}

extension ClipGroupBundle {
    func asNewPatterns(in project: EditingProject) -> ClipGroupBundle? {
        guard let renewed = bundles.asNewPatterns(in: project) else { return nil }
        return ClipGroupBundle(bundles: renewed, start: start, end: end)
    }
}

extension [ClipBundle] {
    /// The bundles with the patterns their clips place, and every timeline
    /// in those, as new ones: Paste as New Pattern. A pattern placed by
    /// two of them is one new pattern. Each pattern's name gets a number no
    /// timeline of `project` has. Nil when no clip places one.
    func asNewPatterns(in project: EditingProject) -> [ClipBundle]? {
        let placing = filter { $0.pattern != nil }
        guard !placing.isEmpty else { return nil }
        var ids: [UUID: UUID] = [:]
        for timeline in placing.flatMap(\.sources.timelines) where ids[timeline.id] == nil { ids[timeline.id] = UUID() }
        func renewed(_ clip: TimelineClip) -> TimelineClip {
            var clip = clip
            if case .timeline(let id) = clip.source, let new = ids[id] { clip.source = .timeline(new) }
            for e in clip.effects.indices {
                if case .timeline(let id)? = clip.effects[e].input?.source, let new = ids[id] { clip.effects[e].input?.source = .timeline(new) }
            }
            return clip
        }
        let placed = Set(placing.compactMap(\.pattern?.id))
        var copies: [UUID: Timeline] = [:], named: Set<String> = []
        for timeline in placing.flatMap(\.sources.timelines) where copies[timeline.id] == nil {
            var new = timeline.duplicated(as: ids[timeline.id] ?? UUID())
            for l in new.layers.indices { new.layers[l].clips = new.layers[l].clips.map(renewed) }
            if placed.contains(timeline.id) {
                new.name = project.numberedName(like: timeline.name, besides: named)
                named.insert(new.name)
            }
            copies[timeline.id] = new
        }
        return map { bundle in
            guard bundle.pattern != nil else { return bundle }
            var bundle = bundle
            bundle.clip = renewed(bundle.clip)
            bundle.sources.timelines = bundle.sources.timelines.compactMap { copies[$0.id] }
            return bundle
        }
    }
}

extension Timeline {
    /// A copy with new IDs for its layers, clips, sections and guides, what
    /// points from one layer to another pointing at the copies.
    func duplicated(as id: UUID = UUID()) -> Timeline {
        var layerIDs: [UUID: UUID] = [:]
        for layer in layers { layerIDs[layer.id] = UUID() }
        let layers = layers.map { layer in
            var layer = layer
            layer.id = layerIDs[layer.id] ?? UUID()
            layer.clips = zip(layer.clips, layer.clips.duplicated(keepingJoins: true)).map { clip, copy in
                var copy = copy
                copy.reach = clip.reach.flatMap { layerIDs[$0] }
                return copy
            }
            layer.audioEffects = layer.audioEffects.map { $0.duplicated() }
            if case .layer(let mask)? = layer.mask?.source, let new = layerIDs[mask] { layer.mask?.source = .layer(new) }
            return layer
        }
        var pattern = pattern
        pattern?.changeEffects { $0 = $0.duplicated() }
        var copy = Timeline(
            id: id, name: name, layers: layers, frameSize: frameSize, frameRate: frameRate, colorSpace: colorSpace,
            sections: sections.map { var section = $0; section.id = UUID(); return section }, previewBackground: previewBackground, dithers: dithers,
            guides: guides.map { var guide = $0; guide.id = UUID(); return guide }, markers: markers, pattern: pattern
        )
        copy.renewJoins(from: self)
        return copy
    }
}
