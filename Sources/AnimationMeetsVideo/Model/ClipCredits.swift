import CoreMedia
import Foundation

/// The two stretches of credits an episode repeats from the one before.
enum CreditsKind: String, CaseIterable, Sendable {
    case opening, ending

    /// "OP" or "ED", as a series' openings and endings are called.
    var shortName: String { self == .opening ? "OP" : "ED" }
    /// "Opening" or "Ending".
    var name: String { self == .opening ? "Opening" : "Ending" }
}

/// Where an episode shows a credits sequence, in its original time, so the
/// mark outlasts its scenes being found again or merged, as a keyword does.
/// Episodes with the same footage have the same `sequence`. See
/// docs/credits.md.
struct CreditsMark: Equatable, Sendable {
    var kind: CreditsKind
    var sequence: UUID
    var range: CMTimeRange
}

extension MediaClip {
    /// Marks `range` as a credits sequence, in place of where the file had
    /// that sequence and of any mark it overlaps. Less than a frame of the
    /// file marks nothing.
    mutating func markCredits(_ kind: CreditsKind, sequence: UUID, range: CMTimeRange) {
        let range = TimeRanges.clamp(range, to: CMTimeRange(start: .zero, end: sourceEnd))
        let slack = keywordSlack
        guard range.duration > slack else { return }
        credits.removeAll { $0.sequence == sequence || TimeRanges.overlap($0.range, range) > slack }
        credits.append(CreditsMark(kind: kind, sequence: sequence, range: range))
        credits.sort { $0.range.start < $1.range.start }
    }
}

/// One credits sequence and the files of a series that show it.
struct CreditsSequence: Equatable, Identifiable {
    var id: UUID
    var kind: CreditsKind
    /// "OP", or "OP 2" where its season has several.
    var title: String
    /// The episodes that have it: "E01–E12", "E01, E03", "S01–S02".
    var span: String
    /// The files that have it, the first first: the one its footage is
    /// taken from.
    var members: [UUID]
    /// Whether files of more than one season have it, so it belongs to
    /// none of them.
    var spansSeasons: Bool

    var label: String { span.isEmpty ? title : "\(title) · \(span)" }
}

extension EditingProject {
    /// Marks `piece` as an opening or ending: one the series has already
    /// (`sequence`), or a new one.
    mutating func markCredits(_ kind: CreditsKind, on piece: MediaPiece, sequence: UUID? = nil) {
        guard !piece.isTimeline, let index = clips.firstIndex(id: piece.assetID) else { return }
        clips[index].markCredits(kind, sequence: sequence ?? UUID(), range: CMTimeRange(start: piece.start, end: piece.end))
    }

    /// Takes a sequence's mark off one file, or off every file that has it.
    mutating func removeCredits(_ sequence: UUID, fromAsset asset: UUID? = nil) {
        for index in clips.indices where asset == nil || clips[index].id == asset {
            clips[index].credits.removeAll { $0.sequence == sequence }
        }
    }

    /// The sequences of `kind` that the series of `asset` has, which a
    /// stretch of it can be marked as.
    func creditsSequences(_ kind: CreditsKind, forAsset asset: UUID) -> [CreditsSequence] {
        guard let clip = mediaClip(id: asset) else { return [] }
        let key = clip.info.series.map(MediaInfo.seriesKey)
        return CreditsSequence.all(in: clips.filter { $0.info.series.map(MediaInfo.seriesKey) == key }).filter { $0.kind == kind }
    }
}

extension CreditsSequence {
    private struct Key: Hashable {
        var sequence: UUID
        var series: String?
    }

    /// Every sequence marked in `clips`, in the order they begin. A
    /// sequence belongs to one series: files with its mark moved to
    /// another have one of their own there.
    static func all(in clips: [MediaClip]) -> [CreditsSequence] {
        guard clips.contains(where: { !$0.credits.isEmpty }) else { return [] }
        // Ties (files with no info) stay in the order given.
        let ordered = clips.enumerated().sorted { a, b in
            MediaInfo.precedes(a.element.info, b.element.info) ?? (a.offset < b.offset)
        }.map(\.element)
        func series(_ clip: MediaClip) -> String? { clip.info.series.map(MediaInfo.seriesKey) }

        var keys: [Key] = []
        var kinds: [Key: CreditsKind] = [:]
        var members: [Key: [MediaClip]] = [:]
        for clip in ordered {
            for mark in clip.credits {
                let key = Key(sequence: mark.sequence, series: series(clip))
                if members[key] == nil {
                    keys.append(key)
                    kinds[key] = mark.kind
                }
                members[key, default: []].append(clip)
            }
        }
        var sequences = keys.map { key in
            let having = members[key] ?? []
            return CreditsSequence(
                id: key.sequence, kind: kinds[key] ?? .opening, title: "",
                span: span(of: having, among: ordered.filter { series($0) == key.series }),
                members: having.map(\.id), spansSeasons: Set(having.map(\.info.season)).count > 1
            )
        }
        // Numbered where a season has several; those of several seasons
        // are counted apart.
        struct Place: Hashable {
            var kind: CreditsKind
            var series: String?
            var spansSeasons: Bool
            var season: Int?
        }
        let places = zip(keys, sequences).map { key, sequence in
            Place(
                kind: sequence.kind, series: key.series, spansSeasons: sequence.spansSeasons,
                season: sequence.spansSeasons ? nil : members[key]?.first?.info.season
            )
        }
        let totals = Dictionary(places.map { ($0, 1) }, uniquingKeysWith: +)
        var counted: [Place: Int] = [:]
        for (index, place) in places.enumerated() {
            counted[place, default: 0] += 1
            let name = place.kind.shortName
            sequences[index].title = totals[place] == 1 ? name : "\(name) \(counted[place] ?? 1)"
        }
        return sequences
    }

    /// Which of a series' files (`files`, in order) `members` are, in runs
    /// of files next to each other: "E01–E12, E14". Over several seasons,
    /// from the first to the last: "S01–S02", with the episodes where it
    /// starts or ends partway through one.
    private static func span(of members: [MediaClip], among files: [MediaClip]) -> String {
        guard let first = members.first, let last = members.last else { return "" }
        if first.info.season != last.info.season {
            let startsSeason = files.first { $0.info.season == first.info.season }?.id == first.id
            let endsSeason = files.last { $0.info.season == last.info.season }?.id == last.id
            let isWhole = startsSeason && endsSeason
            return "\(name(first, season: true, episode: !isWhole))–\(name(last, season: true, episode: !isWhole))"
        }
        let having = Set(members.map(\.id))
        var runs: [(first: MediaClip, last: MediaClip)] = []
        var isOpen = false
        for file in files {
            guard having.contains(file.id) else {
                isOpen = false
                continue
            }
            if isOpen { runs[runs.count - 1].last = file } else { runs.append((file, file)) }
            isOpen = true
        }
        // More would say little in the room there is.
        guard runs.count <= 3 else { return "\(members.count) files" }
        return runs.map { run in
            let from = name(run.first, season: false, episode: true)
            return run.first.id == run.last.id ? from : "\(from)–\(name(run.last, season: false, episode: true))"
        }.joined(separator: ", ")
    }

    /// "S01 E05", or as much of it as is asked for and known, else the
    /// file's name.
    private static func name(_ clip: MediaClip, season: Bool, episode: Bool) -> String {
        let parts = [
            season ? clip.info.season.map(MediaInfo.seasonLabel) : nil, episode ? clip.info.episode.map(MediaInfo.episodeLabel) : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? clip.name : parts.joined(separator: " ")
    }
}
