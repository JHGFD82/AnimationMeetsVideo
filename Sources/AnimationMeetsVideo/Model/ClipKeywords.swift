import CoreMedia
import Foundation

/// A keyword the person put on an asset: on all of it, or on stretches of
/// its original time (a scene, a range picked in the browser). Saved with
/// the asset, so it outlasts its scenes being found again or merged. See
/// docs/keywords.md.
struct ClipKeyword: Equatable {
    var name: String
    /// The stretches it is on, in order, apart from one another; nil when
    /// it is on the whole asset.
    var ranges: [CMTimeRange]?
}

/// Tidying and comparing keyword names.
enum Keywords {
    /// The longest name kept; longer ones are cut short.
    static let maximumLength = 60

    /// `text` as a keyword: trimmed, inner runs of spaces made one, cut to
    /// `maximumLength`. Nil when nothing is left.
    static func tidy(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return String(words.joined(separator: " ").prefix(maximumLength))
    }

    /// What was typed in the keyword field, split at commas into keywords,
    /// each said once (as `key` compares them).
    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",").compactMap { tidy(String($0)) }.filter { seen.insert(key($0)).inserted }
    }

    /// What two spellings of one keyword share: "Beach" and "beach" are
    /// the same keyword, kept as first spelled.
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// As the Finder sorts names.
    static func sorted(_ names: [String]) -> [String] {
        names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

extension MediaClip {
    /// All of the asset's original time.
    var wholeRange: CMTimeRange { CMTimeRange(start: .zero, duration: duration) }

    /// Half a frame (of a 60 fps clip, for sound): a keyword on less of a
    /// clip than this isn't on it, and a stretch reaching this close to
    /// both ends is the whole clip.
    var keywordSlack: CMTime {
        CMTime(seconds: frameRate > 0 ? 0.5 / frameRate : 0.5 / 60, preferredTimescale: 600_000)
    }

    /// Where `keyword` is, in the asset's original time.
    func ranges(of keyword: ClipKeyword) -> [CMTimeRange] {
        keyword.ranges ?? [wholeRange]
    }

    /// The keyword spelled as `key` spells it, if the asset has it.
    func keyword(named name: String) -> ClipKeyword? {
        let key = Keywords.key(name)
        return keywords.first { Keywords.key($0.name) == key }
    }

    /// The names of the keywords on more than `keywordSlack` of `range`
    /// (anywhere at all with none), in order.
    func keywordNames(in range: CMTimeRange? = nil) -> [String] {
        guard let range else { return keywords.map(\.name) }
        return keywords.filter { keyword in
            ranges(of: keyword).contains { TimeRanges.overlap($0, range) > keywordSlack }
        }.map(\.name)
    }

    /// Puts `name` on `range` of the asset, or on all of it: joined with
    /// where it is already, and spelled as it already is.
    mutating func addKeyword(_ name: String, to range: CMTimeRange? = nil) {
        guard let name = Keywords.tidy(name) else { return }
        let existing = keyword(named: name)
        var updated = existing ?? ClipKeyword(name: name, ranges: [])
        if let range, !covers(range) {
            let clamped = TimeRanges.clamp(range, to: wholeRange)
            guard clamped.duration > keywordSlack else { return }
            let joined = TimeRanges.union(ranges(of: updated) + [clamped])
            updated.ranges = joined.count == 1 && covers(joined[0]) ? nil : joined
        } else {
            updated.ranges = nil
        }
        setKeyword(updated, replacing: existing?.name)
    }

    /// Takes `name` off `range` of the asset, or off all of it; what is
    /// left of it elsewhere stays.
    mutating func removeKeyword(_ name: String, from range: CMTimeRange? = nil) {
        guard let existing = keyword(named: name) else { return }
        guard let range, !covers(range) else {
            keywords.removeAll { $0.name == existing.name }
            return
        }
        let left = TimeRanges.subtract(range, from: ranges(of: existing)).filter { $0.duration > keywordSlack }
        if left.isEmpty {
            keywords.removeAll { $0.name == existing.name }
        } else {
            setKeyword(ClipKeyword(name: existing.name, ranges: left), replacing: existing.name)
        }
    }

    /// Gives keyword `name` the name `newName`, joining it with one the
    /// asset already has by that name.
    mutating func renameKeyword(_ name: String, to newName: String) {
        guard let newName = Keywords.tidy(newName), let old = keyword(named: name) else { return }
        keywords.removeAll { $0.name == old.name }
        let target = keyword(named: newName)
        keywords.removeAll { $0.name == target?.name }
        var renamed = ClipKeyword(name: newName, ranges: old.ranges)
        if let target, let ranges = renamed.ranges {
            let joined = target.ranges.map { TimeRanges.union($0 + ranges) }
            renamed.ranges = joined.flatMap { $0.count == 1 && covers($0[0]) ? nil : $0 }
        }
        setKeyword(renamed, replacing: nil)
    }

    /// Whether `range` reaches within `keywordSlack` of both ends.
    private func covers(_ range: CMTimeRange) -> Bool {
        range.start <= keywordSlack && range.end >= duration - keywordSlack
    }

    /// Puts `keyword` in name order, in place of the one named `replacing`.
    private mutating func setKeyword(_ keyword: ClipKeyword, replacing: String?) {
        keywords.removeAll { $0.name == replacing }
        keywords.append(keyword)
        keywords.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension EditingProject {
    /// Every keyword in the project, each once, sorted: those in its list
    /// and any on a clip (a project saved before the list was kept).
    var keywordNames: [String] {
        var seen = Set<String>()
        let names = (keywordList + clips.flatMap(\.keywords).map(\.name)).filter { seen.insert(Keywords.key($0)).inserted }
        return Keywords.sorted(names)
    }

    /// `name` as the project already spells it, or tidied when new.
    func spelling(ofKeyword name: String) -> String? {
        guard let tidy = Keywords.tidy(name) else { return nil }
        let key = Keywords.key(tidy)
        return keywordNames.first { Keywords.key($0) == key } ?? tidy
    }

    /// Makes keyword `name`, on no clip yet, to be put on clips later.
    /// Returns it as the project spells it; nil for an empty name.
    @discardableResult
    mutating func createKeyword(_ name: String) -> String? {
        guard let name = spelling(ofKeyword: name) else { return nil }
        listKeyword(name)
        return name
    }

    /// Puts `name` on each piece: an asset's whole time, a scene's or a
    /// picked range. Timelines take no keywords. A new name joins the
    /// project's list.
    mutating func addKeyword(_ name: String, to pieces: [MediaPiece]) {
        guard let name = spelling(ofKeyword: name) else { return }
        guard pieces.contains(where: { !$0.isTimeline && mediaClip(id: $0.assetID) != nil }) else { return }
        listKeyword(name)
        editKeywords(of: pieces) { clip, range in clip.addKeyword(name, to: range) }
    }

    /// Takes `name` off each piece, leaving it where the pieces don't reach.
    /// It stays in the project's list.
    mutating func removeKeyword(_ name: String, from pieces: [MediaPiece]) {
        editKeywords(of: pieces) { clip, range in clip.removeKeyword(name, from: range) }
    }

    /// Takes every keyword off each piece.
    mutating func removeAllKeywords(from pieces: [MediaPiece]) {
        editKeywords(of: pieces) { clip, range in
            for keyword in clip.keywords { clip.removeKeyword(keyword.name, from: range) }
        }
    }

    /// Takes keyword `name` off every asset, keeping it in the list.
    mutating func removeKeywordFromAllClips(_ name: String) {
        for index in clips.indices { clips[index].removeKeyword(name) }
    }

    /// Renames keyword `name` on every asset and in the list, joining it
    /// with another already called `newName`.
    mutating func renameKeyword(_ name: String, to newName: String) {
        guard let newName = Keywords.tidy(newName) else { return }
        for index in clips.indices where clips[index].keyword(named: name) != nil {
            clips[index].renameKeyword(name, to: newName)
        }
        let key = Keywords.key(name)
        keywordList.removeAll { Keywords.key($0) == key }
        listKeyword(newName)
    }

    /// Takes keyword `name` out of the project: off every asset, and out
    /// of the list.
    mutating func deleteKeyword(_ name: String) {
        removeKeywordFromAllClips(name)
        let key = Keywords.key(name)
        keywordList.removeAll { Keywords.key($0) == key }
    }

    /// Adds `name` to the list unless a spelling of it is there.
    private mutating func listKeyword(_ name: String) {
        let key = Keywords.key(name)
        guard !keywordList.contains(where: { Keywords.key($0) == key }) else { return }
        keywordList = Keywords.sorted(keywordList + [name])
    }

    private mutating func editKeywords(of pieces: [MediaPiece], _ edit: (inout MediaClip, CMTimeRange) -> Void) {
        for piece in pieces where !piece.isTimeline {
            guard let index = clips.firstIndex(id: piece.assetID) else { continue }
            edit(&clips[index], CMTimeRange(start: piece.start, end: piece.end))
        }
    }
}

/// Sets of stretches of time, as keyword ranges are kept.
enum TimeRanges {
    /// How much of the two overlaps; zero when they don't.
    static func overlap(_ a: CMTimeRange, _ b: CMTimeRange) -> CMTime {
        let start = CMTimeMaximum(a.start, b.start), end = CMTimeMinimum(a.end, b.end)
        return end > start ? end - start : .zero
    }

    /// `range` held inside `bounds`.
    static func clamp(_ range: CMTimeRange, to bounds: CMTimeRange) -> CMTimeRange {
        let start = CMTimeMaximum(range.start, bounds.start), end = CMTimeMinimum(range.end, bounds.end)
        return CMTimeRange(start: start, end: CMTimeMaximum(start, end))
    }

    /// The ranges in order, those that overlap or touch made one.
    static func union(_ ranges: [CMTimeRange]) -> [CMTimeRange] {
        let sorted = ranges.filter { $0.duration > .zero }.sorted { $0.start < $1.start }
        var joined: [CMTimeRange] = []
        for range in sorted {
            if let last = joined.last, range.start <= last.end {
                joined[joined.count - 1] = CMTimeRange(start: last.start, end: CMTimeMaximum(last.end, range.end))
            } else {
                joined.append(range)
            }
        }
        return joined
    }

    /// What of `ranges` lies outside `cut`.
    static func subtract(_ cut: CMTimeRange, from ranges: [CMTimeRange]) -> [CMTimeRange] {
        ranges.flatMap { range -> [CMTimeRange] in
            guard overlap(range, cut) > .zero else { return [range] }
            var left: [CMTimeRange] = []
            if range.start < cut.start { left.append(CMTimeRange(start: range.start, end: cut.start)) }
            if cut.end < range.end { left.append(CMTimeRange(start: cut.end, end: range.end)) }
            return left
        }
    }
}
