import Foundation

/// What the person says about a whole file, beyond its name: the series
/// it belongs to, where it falls in it (a season and an episode) or among
/// films (a place in the order), and a short description of the episode.
/// Set in the browser's info editors (docs/file-info.md); the Assets tab
/// can sort and group by it.
struct MediaInfo: Equatable, Hashable {
    /// The series' name, as typed; nil for none.
    var series: String?
    var season: Int?
    var episode: Int?
    /// Its place among others with no season or episode, such as films in
    /// a series; also breaks ties between episodes.
    var order: Int?
    /// What happens in the episode, shown after its number, cut short with
    /// an ellipsis where there's no room. Saved as "description".
    var summary: String?

    init(series: String? = nil, season: Int? = nil, episode: Int? = nil, order: Int? = nil, summary: String? = nil) {
        self.series = Self.text(series)
        self.season = season
        self.episode = episode
        self.order = order
        self.summary = Self.text(summary)
    }

    var isEmpty: Bool { series == nil && season == nil && episode == nil && order == nil && summary == nil }

    /// A short label for the browser: "S02 E05", "E05", "S02", "#3", or
    /// "S02 E05 · #3"; nil while no number is set. The series shows in
    /// its group's heading, and the description beside this.
    var label: String? { label() }

    /// `label`, leaving out the season where a heading already shows it
    /// (the Assets tab grouped by series), or the episode where the name
    /// already says it ("Episode 5", standing in for none).
    func label(showingSeason: Bool = true, showingEpisode: Bool = true) -> String? {
        var parts: [String] = []
        let seriesPart = [
            showingSeason ? season.map(Self.seasonLabel) : nil, showingEpisode ? episode.map(Self.episodeLabel) : nil,
        ].compactMap { $0 }.joined(separator: " ")
        if !seriesPart.isEmpty { parts.append(seriesPart) }
        if let order { parts.append("#\(order)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "S01", at least two digits.
    static func seasonLabel(_ season: Int) -> String { "S" + twoDigits(season) }
    /// "E05", at least two digits.
    static func episodeLabel(_ episode: Int) -> String { "E" + twoDigits(episode) }

    private static func twoDigits(_ number: Int) -> String {
        number < 10 ? "0\(number)" : "\(number)"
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

    /// Text typed into a field, trimmed, with runs of spaces and line
    /// breaks made one space; nil when nothing is left.
    static func text(_ typed: String?) -> String? {
        guard let typed else { return nil }
        let words = typed.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// What series names are grouped and matched by: case and accents
    /// aside, so "the office" joins "The Office".
    static func seriesKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Orders by series (by name), then season, then episode, then place
    /// in the order, each missing one after those that have it; nil when
    /// they tie.
    static func precedes(_ a: MediaInfo, _ b: MediaInfo) -> Bool? {
        switch (a.series.map(seriesKey), b.series.map(seriesKey)) {
        case (nil, nil): break
        case (nil, _): return false
        case (_, nil): return true
        case (let x?, let y?) where x != y: return x.localizedStandardCompare(y) == .orderedAscending
        default: break
        }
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

// MARK: - Reading names

extension MediaInfo {
    /// What a file's name says of its series, season and episode, as most
    /// shows are named: "Show.Name.S01E02.mkv", "Show Name - s1e2",
    /// "Show Name 1x02", "Show Name Season 1 Episode 2". The series is
    /// what comes before the numbers, dots and underscores read as spaces;
    /// nil when nothing does. Nil when the name has no season and episode.
    static func detected(fromName name: String) -> MediaInfo? {
        let stem = (name as NSString).pathExtension.isEmpty || (name as NSString).pathExtension.count > 4
            ? name : (name as NSString).deletingPathExtension
        let whole = NSRange(stem.startIndex..., in: stem)
        for pattern in episodePatterns {
            guard let match = pattern.firstMatch(in: stem, range: whole),
                  let seasonRange = Range(match.range(at: 1), in: stem),
                  let episodeRange = Range(match.range(at: 2), in: stem),
                  let season = Int(stem[seasonRange]), let episode = Int(stem[episodeRange]),
                  let matched = Range(match.range, in: stem)
            else { continue }
            return MediaInfo(series: seriesName(from: String(stem[..<matched.lowerBound])), season: season, episode: episode)
        }
        return nil
    }

    /// Tried in turn; each takes the season, then the episode. None
    /// starts or ends inside a word or number, so "1920x1080" isn't
    /// season 1920.
    private static let episodePatterns: [NSRegularExpression] = [
        #"(?<![A-Za-z0-9])S(\d{1,3})[ ._-]?E(\d{1,4})(?![0-9])"#,
        #"(?<![A-Za-z0-9])(\d{1,2})x(\d{1,3})(?![0-9])"#,
        #"(?<![A-Za-z])Season[ ._-]*(\d{1,3})[ ._,-]*Episode[ ._-]*(\d{1,4})(?![0-9])"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    /// "Show.Name." or "Show_Name - " made "Show Name".
    private static func seriesName(from prefix: String) -> String? {
        let spaced = prefix.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        let trimmed = spaced.trimmingCharacters(in: CharacterSet(charactersIn: " -–—[(").union(.whitespaces))
        return text(trimmed)
    }
}

// MARK: - Editing

/// What the info editor for several files changes: each field either left
/// as each file has it or set the same on all of them (nil clears it).
struct MediaInfoBulkEdit: Equatable, Sendable {
    enum Field<Value: Equatable & Sendable>: Equatable, Sendable {
        case keep
        case set(Value?)
    }

    /// What a field of several files' info shows while they differ, set
    /// in a lighter tone; left as it is, each file keeps its own value.
    static let mixedMark = "-"

    /// A new name for every file; none clears it, and the file is then
    /// called by its episode, or "Untitled" (`MediaClip.name`).
    var name: Field<String> = .keep
    var series: Field<String> = .keep
    var season: Field<Int> = .keep
    var episode: Field<Int> = .keep
    var order: Field<Int> = .keep
    var summary: Field<String> = .keep
    /// Numbers their episodes from this, in the order given, one apart,
    /// in place of `episode`.
    var episodesFrom: Int?

    var changesNothing: Bool {
        name == .keep && series == .keep && season == .keep && episode == .keep && order == .keep && summary == .keep
            && episodesFrom == nil
    }

    /// What a field's text, opened as `shared`, asks for: nothing while
    /// it is as it opened (the mixed mark among them), none once emptied,
    /// else the text.
    static func textField(_ typed: String, shared: String) -> Field<String> {
        typed == shared ? .keep : .set(MediaInfo.text(typed))
    }

    /// As `textField`, for a whole number: anything but one is none.
    static func numberField(_ typed: String, shared: String) -> Field<Int> {
        typed == shared ? .keep : .set(MediaInfo.number(from: typed))
    }

    /// What a field of `values` opens showing: theirs while they agree
    /// (empty for none), else the mixed mark.
    static func shared<Value: Equatable>(_ values: [Value?], text: (Value) -> String) -> String {
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return mixedMark }
        return first.map(text) ?? ""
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

    /// Applies `edit` to the assets `ids`, in that order (which numbering
    /// episodes follows), as one edit, the name included: the info
    /// editor's one path, for a file alone or several. Only real changes are made, so an
    /// edit that changes nothing leaves no step to undo.
    mutating func editInfo(ofAssets ids: [UUID], _ edit: MediaInfoBulkEdit) {
        for (position, id) in ids.enumerated() {
            guard let index = clips.firstIndex(id: id) else { continue }
            var info = clips[index].info
            var clip = clips[index]
            if case .set(let name) = edit.name { clip.givenName = MediaInfo.text(name) ?? "" }
            if case .set(let series) = edit.series { info.series = MediaInfo.text(series) }
            if case .set(let season) = edit.season { info.season = season }
            if case .set(let episode) = edit.episode { info.episode = episode }
            if let first = edit.episodesFrom { info.episode = first + position }
            if case .set(let order) = edit.order { info.order = order }
            if case .set(let summary) = edit.summary { info.summary = MediaInfo.text(summary) }
            clip.info = info
            if clip != clips[index] { clips[index] = clip }
        }
    }

    /// Reads the season and episode, and the series where the file has
    /// none, out of each of the assets' names (`MediaInfo.detected`),
    /// as one edit. Returns how many names had them.
    @discardableResult
    mutating func detectEpisodes(inAssets ids: [UUID]) -> Int {
        var found = 0
        for id in ids {
            guard let index = clips.firstIndex(id: id), let detected = MediaInfo.detected(fromName: clips[index].name) else { continue }
            found += 1
            var info = clips[index].info
            info.season = detected.season
            info.episode = detected.episode
            if info.series == nil { info.series = detected.series }
            if info != clips[index].info { clips[index].info = info }
        }
        return found
    }

    /// Every series named in the project, each once (as first spelled),
    /// by name: what the info editors offer to pick from.
    var seriesNames: [String] {
        var seen: [String: String] = [:]
        for clip in clips {
            guard let series = clip.info.series else { continue }
            let key = MediaInfo.seriesKey(series)
            if seen[key] == nil { seen[key] = series }
        }
        return seen.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// The info editor's fields as text, for one file or several edited
/// together: each the files' shared value, or `MediaInfoBulkEdit.mixedMark`
/// where they differ.
struct MediaInfoTexts: Equatable, Sendable {
    var name = ""
    var series = ""
    var season = ""
    var episode = ""
    var order = ""
    var summary = ""

    /// What the fields open showing for `clips`.
    init(sharedBy clips: [MediaClip]) {
        typealias Edit = MediaInfoBulkEdit
        // The names given: one stood in for (an episode's) opens empty.
        name = Edit.shared(clips.map(\.givenName)) { $0 }
        series = Edit.shared(clips.map(\.info.series)) { $0 }
        season = Edit.shared(clips.map(\.info.season)) { String($0) }
        episode = Edit.shared(clips.map(\.info.episode)) { String($0) }
        order = Edit.shared(clips.map(\.info.order)) { String($0) }
        summary = Edit.shared(clips.map(\.info.summary)) { $0 }
    }

    init(name: String = "", series: String = "", season: String = "", episode: String = "", order: String = "", summary: String = "") {
        self.name = name
        self.series = series
        self.season = season
        self.episode = episode
        self.order = order
        self.summary = summary
    }

    /// The edit these fields make of files that opened as `shared`: a
    /// field as it opened changes nothing, one emptied clears it for
    /// every file (a name cleared is stood in for by the episode), and
    /// one typed in sets it for every file.
    func edit(from shared: MediaInfoTexts) -> MediaInfoBulkEdit {
        var edit = MediaInfoBulkEdit()
        edit.name = MediaInfoBulkEdit.textField(name, shared: shared.name)
        edit.series = MediaInfoBulkEdit.textField(series, shared: shared.series)
        edit.season = MediaInfoBulkEdit.numberField(season, shared: shared.season)
        edit.episode = MediaInfoBulkEdit.numberField(episode, shared: shared.episode)
        edit.order = MediaInfoBulkEdit.numberField(order, shared: shared.order)
        edit.summary = MediaInfoBulkEdit.textField(summary, shared: shared.summary)
        return edit
    }
}
