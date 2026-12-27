import CoreMedia
import Foundation

/// A series' opening or ending as the Assets tab lists it: once, from the
/// first file that has it, over that file's scenes of it. See
/// docs/credits.md.
struct CreditsBlock: Equatable {
    var sequence: CreditsSequence
    /// The file its footage is taken from.
    var source: MediaClip
    var entries: [BrowserEntry]

    /// All of it, as one piece, or more where scenes were taken out of it.
    var pieces: [MediaPiece] {
        TimeRanges.union(entries.map(\.timeRange)).map { MediaPiece(assetID: source.id, start: $0.start, end: $0.end) }
    }
}

extension ClipsTabModel {
    /// A video's scenes as listed: parted where its credits start and end,
    /// each part told which it is in. The scenes themselves are unchanged.
    /// An end a few frames off a cut is taken as on it, or those frames
    /// would be listed as a scene.
    static func sceneEntries(of clip: MediaClip, scenes: [SceneRange]) -> [BrowserEntry] {
        let slack = clip.keywordSlack
        let marks = clip.credits.map { (sequence: $0.sequence, range: clip.onCuts($0.range, of: scenes)) }
        let edges = marks.flatMap { [$0.range.start, $0.range.end] }.sorted()
        return scenes.enumerated().flatMap { index, scene -> [BrowserEntry] in
            var bounds = [scene.start]
            for edge in edges where edge > bounds[bounds.count - 1] + slack && edge < scene.end - slack { bounds.append(edge) }
            bounds.append(scene.end)
            return zip(bounds, bounds.dropFirst()).map { start, end in
                // Named for where it starts, as a scene is.
                let part = SceneRange(start: start, end: end, origin: scene.origin)
                let inside = marks.first { TimeRanges.overlap($0.range, CMTimeRange(start: start, end: end)) > slack }
                return BrowserEntry(
                    id: .scene(asset: clip.id, scene: part.id), clip: clip, start: start, duration: part.duration,
                    sceneNumber: index + 1, setByHand: scene.origin == .manual, credits: inside?.sequence
                )
            }
        }
    }

    /// Lists each opening and ending once: those of a series under its
    /// Openings, over its seasons, and its Endings, under them; those of
    /// files in no series over or under the files that have it. Takes it
    /// out of every file's own scenes but those in `showing`. Then `order`
    /// and `entries` are what is listed, as drawn.
    static func placeCredits(in snapshot: inout Snapshot, project: [MediaClip], showing: Set<UUID>) {
        let sequences = CreditsSequence.all(in: project)
        guard !sequences.isEmpty else { return }
        let position = Dictionary(uniqueKeysWithValues: snapshot.clips.enumerated().map { ($0.element.id, $0.offset) })
        func series(_ clip: MediaClip) -> String? { clip.info.series.map(MediaInfo.seriesKey) }

        /// Each with the place of the first (or last) file that has it.
        var openings: [UUID: [(at: Int, block: CreditsBlock)]] = [:], endings = openings

        for sequence in sequences {
            guard let block = block(of: sequence, snapshot: snapshot) else { continue }
            let places = sequence.members.compactMap { position[$0] }
            guard let first = places.min(), let last = places.max() else { continue }
            var before = snapshot.clips[first], after = snapshot.clips[last]
            if snapshot.groupsBySeries, let key = series(before) {
                // Apart from the seasons, over and under them all.
                let files = snapshot.clips.filter { series($0) == key }
                before = files.first ?? before
                after = files.last ?? after
                snapshot.seriesCredits[sequence.id] = sequence.kind
            }
            switch sequence.kind {
            case .opening: openings[before.id, default: []].append((first, block))
            case .ending: endings[after.id, default: []].append((last, block))
            }
            for entry in block.entries {
                snapshot.creditsOf[entry.id] = sequence.id
                snapshot.byID[entry.id] = entry
            }
        }
        // Those of several seasons first, then as the episodes go.
        func ordered(_ placed: [(at: Int, block: CreditsBlock)]) -> [CreditsBlock] {
            let blocks = placed.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.block)
            return blocks.filter(\.sequence.spansSeasons) + blocks.filter { !$0.sequence.spansSeasons }
        }
        snapshot.creditsBefore = openings.mapValues(ordered)
        snapshot.creditsAfter = endings.mapValues(ordered)
        for clip in snapshot.clips where !clip.credits.isEmpty && snapshot.coverage[clip.id] != nil {
            snapshot.listed[clip.id] = snapshot.entriesByAsset[clip.id]?.filter { entry in
                entry.credits == nil || (showing.contains(clip.id) && snapshot.creditsOf[entry.id] == nil)
            }
        }
        snapshot.entries = drawnEntries(snapshot)
        snapshot.order = snapshot.entries.map(\.id)
    }

    /// `sequence` with the scenes of the first file that has it. A file
    /// shown whole, whose scenes aren't found, gives it as one.
    private static func block(of sequence: CreditsSequence, snapshot: Snapshot) -> CreditsBlock? {
        for id in sequence.members {
            guard let clip = snapshot.clips.first(where: { $0.id == id }) else { continue }
            var entries = snapshot.entriesByAsset[id]?.filter { $0.credits == sequence.id } ?? []
            if snapshot.coverage[id] == nil {
                entries = clip.credits.filter { $0.sequence == sequence.id }.enumerated().map { index, mark in
                    let whole = SceneRange(start: mark.range.start, end: mark.range.end, origin: .manual)
                    return BrowserEntry(
                        id: .scene(asset: id, scene: whole.id), clip: clip, start: whole.start, duration: whole.duration,
                        sceneNumber: index + 1, credits: sequence.id
                    )
                }
            }
            if !entries.isEmpty { return CreditsBlock(sequence: sequence, source: clip, entries: entries) }
        }
        return nil
    }

    /// What is listed, top to bottom as drawn.
    static func drawnEntries(_ snapshot: Snapshot) -> [BrowserEntry] {
        snapshot.clips.flatMap { clip in
            (snapshot.creditsBefore[clip.id] ?? []).flatMap(\.entries) + (snapshot.listed[clip.id] ?? [])
                + (snapshot.creditsAfter[clip.id] ?? []).flatMap(\.entries)
        }
    }

    /// The kinds of credits left out of `clip`'s own scenes, each once, in
    /// the order it has them.
    static func hiddenCredits(of clip: MediaClip, snapshot: Snapshot) -> [CreditsKind] {
        guard !clip.credits.isEmpty, snapshot.coverage[clip.id] != nil else { return [] }
        let shown = Set((snapshot.listed[clip.id] ?? []).compactMap(\.credits))
        var kinds: [CreditsKind] = []
        for mark in clip.credits where !shown.contains(mark.sequence) && !kinds.contains(mark.kind) { kinds.append(mark.kind) }
        return kinds
    }

    /// What Mark as Opening marks from `id`: the range picked when it has
    /// any of it, else the scenes selected with it (it alone, when it isn't
    /// selected), when they are next to each other in one video. Nil for
    /// anything else.
    static func creditsTarget(from id: BrowserItemID, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> MediaPiece? {
        guard let entry = snapshot.byID[id], entry.clip.kind == .video else { return nil }
        if rangePart(of: entry, picked: picked, snapshot: snapshot) != nil {
            return rangePiece(picked: picked, snapshot: snapshot)
        }
        let ids = Set(picked.dragged(from: id, in: snapshot.order))
        let scenes = snapshot.entriesByAsset[id.assetID] ?? []
        guard let first = scenes.firstIndex(where: { ids.contains($0.id) }),
              let last = scenes.lastIndex(where: { ids.contains($0.id) }),
              last - first + 1 == ids.count, scenes[first].sceneNumber != nil
        else { return nil }
        return MediaPiece(assetID: id.assetID, start: scenes[first].start, end: CMTimeAdd(scenes[last].start, scenes[last].duration))
    }
}
