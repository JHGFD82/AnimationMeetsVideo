import CoreMedia
import Foundation

/// What the Assets tab's filter bar lets through: clips whose name, scene
/// or keywords hold the text searched for, and that have the keywords
/// picked (all of them, or any), or that have none. Lasts while the
/// window is open, not with the project. See docs/keywords.md.
struct KeywordFilter: Equatable {
    enum Match: String, CaseIterable, Identifiable {
        /// Clips with every keyword picked.
        case all
        /// Clips with at least one.
        case any

        var id: Self { self }
        var title: String { self == .all ? "All" : "Any" }
    }

    var text = ""
    /// The keywords picked, as `Keywords.key` has them.
    private(set) var keywords: Set<String> = []
    /// Only clips with no keywords; never with keywords picked.
    private(set) var untagged = false
    var match = Match.all

    var isActive: Bool { !query.isEmpty || !keywords.isEmpty || untagged }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    func isPicked(_ keyword: String) -> Bool { keywords.contains(Keywords.key(keyword)) }

    /// How many keywords are picked.
    var keywordCount: Int { keywords.count }

    var showsUntagged: Bool { untagged }

    mutating func toggle(_ keyword: String) {
        untagged = false
        let key = Keywords.key(keyword)
        if keywords.contains(key) { keywords.remove(key) } else { keywords.insert(key) }
    }

    mutating func toggleUntagged() {
        untagged.toggle()
        if untagged { keywords = [] }
    }

    /// Everything shown again.
    mutating func clear() {
        text = ""
        keywords = []
        untagged = false
    }

    /// Drops picked keywords no clip has any more (removed, or renamed).
    mutating func keep(only names: [String]) {
        keywords.formIntersection(names.map(Keywords.key))
    }

    func matches(_ entry: BrowserEntry) -> Bool {
        let names = entry.keywordNames
        if untagged, !names.isEmpty { return false }
        if !keywords.isEmpty {
            let keys = Set(names.map(Keywords.key))
            switch match {
            case .all: if !keywords.isSubset(of: keys) { return false }
            case .any: if keywords.isDisjoint(with: keys) { return false }
            }
        }
        let query = query
        guard !query.isEmpty else { return true }
        let scene = entry.sceneNumber.map { ["Scene \($0)"] } ?? []
        return ([entry.clip.name] + scene + names).contains { $0.localizedStandardContains(query) }
    }
}

/// Where one keyword is on a clip in the browser, in seconds into the clip,
/// drawn as a thread across the top of its filmstrip.
struct KeywordThread: Equatable {
    var name: String
    var spans: [SecondsSpan]
}

extension BrowserEntry {
    /// The stretch of the asset's original time the clip stands for.
    var timeRange: CMTimeRange { CMTimeRange(start: start, duration: duration) }

    /// The keywords on the clip (any of it), in name order.
    var keywordNames: [String] { clip.keywordNames(in: timeRange) }

    /// Each keyword's stretches inside the clip.
    var keywordThreads: [KeywordThread] {
        clip.keywords.compactMap { keyword in
            let spans = seconds(within: clip.ranges(of: keyword))
                .filter { $0.end - $0.start > clip.keywordSlack.seconds }
            return spans.isEmpty ? nil : KeywordThread(name: keyword.name, spans: spans)
        }
    }
}

extension ClipsTabModel {
    /// `snapshot` with only the clips `filter` lets through listed, drawn
    /// and stepped through. What the list's edits read stays whole
    /// (`byID`, `entriesByAsset`): a video with two of its scenes shown and
    /// picked isn't taken for all of it by Remove from Project, and the
    /// ranges of the scenes hidden are kept for when they show again.
    static func filtered(_ snapshot: Snapshot, by filter: KeywordFilter) -> Snapshot {
        guard filter.isActive else { return snapshot }
        var filtered = snapshot
        func matching(_ blocks: [CreditsBlock]) -> [CreditsBlock]? {
            let kept = blocks.compactMap { block -> CreditsBlock? in
                var block = block
                block.entries = block.entries.filter(filter.matches)
                return block.entries.isEmpty ? nil : block
            }
            return kept.isEmpty ? nil : kept
        }
        filtered.creditsBefore = snapshot.creditsBefore.compactMapValues(matching)
        filtered.creditsAfter = snapshot.creditsAfter.compactMapValues(matching)
        filtered.listed = snapshot.listed.compactMapValues { entries in
            let kept = entries.filter(filter.matches)
            return kept.isEmpty ? nil : kept
        }
        filtered.clips = snapshot.clips.filter {
            filtered.listed[$0.id] != nil || filtered.creditsBefore[$0.id] != nil || filtered.creditsAfter[$0.id] != nil
        }
        filtered.entries = drawnEntries(filtered)
        filtered.order = filtered.entries.map(\.id)
        index(&filtered)
        return filtered
    }

    /// How many clips listed have each keyword, by `Keywords.key`, and how
    /// many have none (under the key "").
    static func keywordCounts(_ snapshot: Snapshot) -> [String: Int] {
        var counts: [String: Int] = [:]
        for entry in snapshot.entries {
            let names = entry.keywordNames
            if names.isEmpty { counts["", default: 0] += 1 }
            for name in names { counts[Keywords.key(name), default: 0] += 1 }
        }
        return counts
    }

    /// What keywords go on from the selection: the range picked, or every
    /// clip picked, whole assets taking their scenes with them.
    static func keywordTargets(picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> [MediaPiece] {
        if let piece = rangePiece(picked: picked, snapshot: snapshot) { return [piece] }
        return dragPieces(for: picked.ordered(in: snapshot.order), snapshot: snapshot)
    }

    /// What a menu's keyword items act on, from the clip under it: its
    /// range, else the selection when it is in it, else it alone.
    static func keywordTargets(from id: BrowserItemID, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> [MediaPiece] {
        piecesToAdd(from: id, snapshot: snapshot, picked: picked)
    }
}

/// Whether a keyword is on all, some or none of what an edit acts on.
enum KeywordCoverage: Equatable {
    case all, some, none

    init(_ name: String, on pieces: [MediaPiece], in project: EditingProject) {
        let key = Keywords.key(name)
        let having = pieces.filter { piece in
            guard let clip = project.mediaClip(id: piece.assetID) else { return false }
            return clip.keywordNames(in: CMTimeRange(start: piece.start, end: piece.end)).contains { Keywords.key($0) == key }
        }.count
        self = having == 0 ? .none : having == pieces.count ? .all : .some
    }
}
