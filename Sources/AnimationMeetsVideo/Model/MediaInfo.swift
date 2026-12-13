import Foundation

/// What the person says about a whole file, beyond its name: where it
/// falls in a series (a season and an episode) or among films (a place in
/// the order). Set in the browser's info editor (docs/file-info.md); the
/// Clips tab can sort by it.
struct MediaInfo: Equatable, Hashable {
    var season: Int?
    var episode: Int?
    /// Its place among others with no season or episode, such as films in
    /// a series; also breaks ties between episodes.
    var order: Int?

    var isEmpty: Bool { season == nil && episode == nil && order == nil }

    /// A short label for the browser: "S2 E5", "E5", "S2", "#3", or
    /// "S2 E5 · #3"; nil while nothing is set.
    var label: String? {
        var parts: [String] = []
        let seriesPart = [season.map { "S\($0)" }, episode.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
        if !seriesPart.isEmpty { parts.append(seriesPart) }
        if let order { parts.append("#\(order)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What VoiceOver reads: "season 2, episode 5, number 3".
    var spokenLabel: String? {
        let parts = [season.map { "season \($0)" }, episode.map { "episode \($0)" }, order.map { "number \($0)" }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// A number typed into one of the editor's fields: whole and not
    /// negative, else nothing. "Ep. 7" and "#7" read as 7, so pasting a
    /// label works; an empty field clears it.
    static func number(from text: String) -> Int? {
        let digits = text.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        return Int(digits)
    }

    /// Orders by season, then episode, then place in the order, each
    /// missing one after those that have it; nil when they tie.
    static func precedes(_ a: MediaInfo, _ b: MediaInfo) -> Bool? {
        for (x, y) in [(a.season, b.season), (a.episode, b.episode), (a.order, b.order)] where x != y {
            switch (x, y) {
            case (nil, _): return false
            case (_, nil): return true
            case (let x?, let y?): return x < y
            }
        }
        return nil
    }
}

extension EditingProject {
    /// Renames the asset and sets its info as one edit, so one undo, as
    /// the browser's info editor does. A blank name keeps the old one.
    mutating func setNameAndInfo(ofAsset id: UUID, name: String, info: MediaInfo) {
        guard let index = clips.firstIndex(id: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var clip = clips[index]
        if !trimmed.isEmpty { clip.name = trimmed }
        clip.info = info
        // Only a real change, so closing the editor untouched leaves no
        // step to undo.
        if clip != clips[index] { clips[index] = clip }
    }
}
