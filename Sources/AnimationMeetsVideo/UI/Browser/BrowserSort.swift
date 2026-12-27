import Foundation

/// The order the browser lists its clips in, and its timelines by name
/// when sorted by name, chosen in its view options. A video's scenes stay
/// in source order under it whatever the order of the clips.
enum BrowserSort: String, CaseIterable, Identifiable {
    /// As they were imported, the newest last.
    case added
    case name
    /// The longest first.
    case duration
    /// Video, then stills, then sound, each by name.
    case kind
    /// Clips with keywords first, by their first keyword, then by name;
    /// those with none after, by name.
    case keywords
    /// By series, then season, episode and place in the order
    /// (`MediaInfo`), then by name; clips with none of them set after, by
    /// name. Whatever the order, the Assets tab brings each series'
    /// files together under its name (`ClipsTabModel.groupedBySeries`);
    /// this one also puts the files in no series by name.
    /// Saved as "episode", its name before series were.
    case episode

    var id: Self { self }

    var title: String {
        switch self {
        case .added: "Date Added"
        case .name: "Name"
        case .duration: "Duration"
        case .kind: "Kind"
        case .keywords: "Keywords"
        case .episode: "Series"
        }
    }

    /// `clips` in this order. Ties keep the order they were imported in.
    func ordered(_ clips: [MediaClip]) -> [MediaClip] {
        let added = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ($0.element.id, $0.offset) })
        func byName(_ a: MediaClip, _ b: MediaClip) -> Bool? {
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? nil : order == .orderedAscending
        }
        func rank(_ kind: MediaKind) -> Int {
            switch kind {
            case .video: 0
            case .image: 1
            case .audio: 2
            }
        }
        // Keywords are kept in name order, so the first is the first.
        func byKeyword(_ a: MediaClip, _ b: MediaClip) -> Bool? {
            switch (a.keywords.first?.name, b.keywords.first?.name) {
            case (nil, nil): return nil
            case (nil, _): return false
            case (_, nil): return true
            case (let x?, let y?):
                let order = x.localizedStandardCompare(y)
                return order == .orderedSame ? nil : order == .orderedAscending
            }
        }
        return clips.sorted { a, b in
            let decided: Bool? = switch self {
            case .added: nil
            case .name: byName(a, b)
            case .duration: a.duration == b.duration ? nil : a.duration > b.duration
            case .kind: rank(a.kind) == rank(b.kind) ? byName(a, b) : rank(a.kind) < rank(b.kind)
            case .keywords: byKeyword(a, b) ?? byName(a, b)
            case .episode: MediaInfo.precedes(a.info, b.info) ?? byName(a, b)
            }
            return decided ?? ((added[a.id] ?? 0) < (added[b.id] ?? 0))
        }
    }

    /// Timelines in this order: by name when sorting by name, else as they
    /// were made (they have no length or kind to sort by).
    func ordered(_ timelineIDs: [UUID], in project: EditingProject) -> [UUID] {
        guard self == .name else { return timelineIDs }
        let names = Dictionary(uniqueKeysWithValues: timelineIDs.map { ($0, project.timeline(id: $0)?.name ?? "") })
        return timelineIDs.enumerated().sorted { a, b in
            let order = (names[a.element] ?? "").localizedStandardCompare(names[b.element] ?? "")
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
    }
}
