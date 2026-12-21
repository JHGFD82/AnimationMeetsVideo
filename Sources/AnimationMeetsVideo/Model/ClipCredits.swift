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
/// Episodes with the same footage have the same `sequence`. A file has one
/// mark of it, or more once scenes in its middle were taken out. See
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
        markCredits(kind, sequence: sequence, ranges: [range])
    }

    /// The same, where the sequence is in several parts.
    mutating func markCredits(_ kind: CreditsKind, sequence: UUID, ranges: [CMTimeRange]) {
        let slack = keywordSlack
        let ranges = ranges.map { TimeRanges.clamp($0, to: CMTimeRange(start: .zero, end: sourceEnd)) }.filter { $0.duration > slack }
        guard !ranges.isEmpty else { return }
        credits.removeAll { mark in
            mark.sequence == sequence || ranges.contains { TimeRanges.overlap(mark.range, $0) > slack }
        }
        credits += ranges.map { CreditsMark(kind: kind, sequence: sequence, range: $0) }
        credits.sort { $0.range.start < $1.range.start }
    }

    /// How near a cut the end of a mark counts as on it. Found in another
    /// episode, credits can be a frame longer or shorter than there, and a
    /// key pressed is seldom on the very frame: either left a frame of the
    /// next scene in them, or one of theirs out.
    var creditsReach: CMTime {
        CMTime(seconds: frameRate > 0 ? 3.25 / frameRate : 3.25 / 60, preferredTimescale: 600_000)
    }

    /// `range` with each end on the nearest of `scenes`' cuts within
    /// `creditsReach`.
    func onCuts(_ range: CMTimeRange, of scenes: [SceneRange]) -> CMTimeRange {
        let reach = creditsReach
        func cut(near time: CMTime) -> CMTime? {
            scenes.flatMap { [$0.start, $0.end] }.map { (cut: $0, away: CMTimeAbsoluteValue(CMTimeSubtract($0, time))) }
                .filter { $0.away <= reach }.min { $0.away < $1.away }?.cut
        }
        let start = cut(near: range.start) ?? range.start, end = cut(near: range.end) ?? range.end
        return end > start ? CMTimeRange(start: start, end: end) : range
    }

    /// From the first frame of `sequence` to its last, with what was taken
    /// out between.
    func creditsSpan(_ sequence: UUID) -> CMTimeRange? {
        let ranges = credits.filter { $0.sequence == sequence }.map(\.range)
        guard let first = ranges.first, let last = ranges.last else { return nil }
        return CMTimeRange(start: first.start, end: last.end)
    }

    /// Whether `range` runs up to or on from `sequence`.
    func creditsTouch(_ sequence: UUID, _ range: CMTimeRange) -> Bool {
        let reach = creditsReach
        return credits.contains { mark in
            mark.sequence == sequence && (CMTimeAbsoluteValue(CMTimeSubtract(mark.range.start, range.end)) <= reach
                || CMTimeAbsoluteValue(CMTimeSubtract(mark.range.end, range.start)) <= reach)
        }
    }
}

/// One credits sequence and the files of a series that show it.
struct CreditsSequence: Equatable, Identifiable {
    var id: UUID
    var kind: CreditsKind
    /// "OP", or "OP 2" where its season has several, or the series
    /// several that more than one season has.
    var title: String
    /// The episodes that have it: "E01–E12", "E01, E03", "S01–S02", and
    /// in a series of several seasons "S01", "S01, S03 E11".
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

    /// Takes `piece` out of `sequence` in every file that has it: it is
    /// listed from one, so in another it would be hidden and listed
    /// nowhere. It is the same stretch of the credits in each, up to their
    /// ends where it is at one.
    mutating func excludeCredits(_ piece: MediaPiece, from sequence: UUID) {
        guard let clip = mediaClip(id: piece.assetID), let span = clip.creditsSpan(sequence) else { return }
        let reach = clip.creditsReach
        let atStart = piece.start <= CMTimeAdd(span.start, reach), atEnd = piece.end >= CMTimeSubtract(span.end, reach)
        let from = CMTimeSubtract(piece.start, span.start), to = CMTimeSubtract(piece.end, span.start)
        for index in clips.indices {
            guard let theirs = clips[index].creditsSpan(sequence), let kind = clips[index].credits.first(where: { $0.sequence == sequence })?.kind
            else { continue }
            let start = atStart ? theirs.start : CMTimeAdd(theirs.start, from), end = atEnd ? theirs.end : CMTimeAdd(theirs.start, to)
            guard end > start else { continue }
            let left = TimeRanges.subtract(
                CMTimeRange(start: start, end: end), from: clips[index].credits.filter { $0.sequence == sequence }.map(\.range)
            ).filter { $0.duration > clips[index].creditsReach }
            clips[index].credits.removeAll { $0.sequence == sequence }
            clips[index].markCredits(kind, sequence: sequence, ranges: left)
        }
    }

    /// Adds `piece`, which touches `sequence` in its file, to it there, and
    /// in every other file with a cut just as far from its own end of it,
    /// where the same footage is then.
    mutating func extendCredits(_ sequence: UUID, with piece: MediaPiece, scenes: (UUID) -> [SceneRange]) {
        guard let clip = mediaClip(id: piece.assetID), let span = clip.creditsSpan(sequence) else { return }
        let lead = CMTimeSubtract(span.start, piece.start), tail = CMTimeSubtract(piece.end, span.end)
        for index in clips.indices {
            let file = clips[index]
            guard var theirs = file.creditsSpan(sequence), let kind = file.credits.first(where: { $0.sequence == sequence })?.kind else { continue }
            var ranges = file.credits.filter { $0.sequence == sequence }.map(\.range)
            if file.id == clip.id {
                ranges = TimeRanges.union(ranges + [file.onCuts(CMTimeRange(start: piece.start, end: piece.end), of: scenes(file.id))])
            } else {
                let cuts = scenes(file.id).flatMap { [$0.start, $0.end] }
                func cut(near time: CMTime) -> CMTime? {
                    cuts.first { CMTimeAbsoluteValue(CMTimeSubtract($0, time)) <= file.creditsReach }
                }
                if lead > file.creditsReach, let start = cut(near: CMTimeSubtract(theirs.start, lead)) {
                    ranges.append(CMTimeRange(start: start, end: theirs.start))
                    theirs.start = start
                }
                if tail > file.creditsReach, let end = cut(near: CMTimeAdd(theirs.end, tail)) {
                    ranges.append(CMTimeRange(start: theirs.end, end: end))
                }
            }
            // A frame or so between the two is neither's.
            let joined = TimeRanges.union(ranges).reduce(into: [CMTimeRange]()) { joined, next in
                if let last = joined.last, CMTimeSubtract(next.start, last.end) <= file.creditsReach {
                    joined[joined.count - 1] = CMTimeRange(start: last.start, end: next.end)
                } else {
                    joined.append(next)
                }
            }
            clips[index].markCredits(kind, sequence: sequence, ranges: joined)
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

/// One of a series' sequences, as offered for marking a stretch of a file:
/// what marking it as that would do. See docs/credits.md, "Marking".
struct CreditsChoice: Equatable, Identifiable {
    enum Effect: Equatable {
        /// The stretch runs up to or on from it in its own file, so it is
        /// added to it there and where the others have it.
        case adds
        /// The file has it elsewhere: marking moves its mark here.
        case moves
        /// The file hasn't it: it is marked as having it here.
        case joins
    }

    var sequence: CreditsSequence
    var effect: Effect
    /// Whether files of the file's own season have it, so it is offered
    /// before those of other seasons.
    var isNearby: Bool

    var id: UUID { sequence.id }
}

extension EditingProject {
    /// The sequences of `kind` that `range` of `asset` could be marked as,
    /// each with what it would do: those it adds to first, then those of
    /// its own season, then the rest, each in the order they begin.
    func creditsChoices(_ kind: CreditsKind, forAsset asset: UUID, range: CMTimeRange?) -> [CreditsChoice] {
        guard let clip = mediaClip(id: asset) else { return [] }
        let season = Dictionary(clips.map { ($0.id, $0.info.season) }, uniquingKeysWith: { first, _ in first })
        let choices = creditsSequences(kind, forAsset: asset).map { sequence in
            let effect: CreditsChoice.Effect =
                if let range, clip.creditsTouch(sequence.id, range) { .adds }
                else if sequence.members.contains(asset) { .moves }
                else { .joins }
            let isNearby = sequence.members.contains { season[$0].flatMap { $0 } == clip.info.season }
            return CreditsChoice(sequence: sequence, effect: effect, isNearby: isNearby)
        }
        func rank(_ choice: CreditsChoice) -> Int { choice.effect == .adds ? 0 : choice.isNearby ? 1 : 2 }
        // Stable: within each, the order they begin.
        return choices.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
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
                if members[key]?.last?.id != clip.id { members[key, default: []].append(clip) }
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
        // Numbered only where a season has several, or the series several
        // of its seasons have: the episodes each says it is in tell the
        // others apart.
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
    /// of files next to each other: "E01–E12, E14". Where the series has
    /// several seasons each run says its season, once for runs in the
    /// same one, and a whole season is said by its number: "S01, S03 E11",
    /// "S01 E01–E06, E08", "S01–S02".
    private static func span(of members: [MediaClip], among files: [MediaClip]) -> String {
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
        guard !runs.isEmpty else { return "" }
        // More would say little in the room there is.
        guard runs.count <= 3 else { return "\(members.count) files" }
        let hasSeasons = Set(files.map(\.info.season)).count > 1
        func startsSeason(_ clip: MediaClip) -> Bool { files.first { $0.info.season == clip.info.season }?.id == clip.id }
        func endsSeason(_ clip: MediaClip) -> Bool { files.last { $0.info.season == clip.info.season }?.id == clip.id }
        var season: Int??
        return runs.map { run -> String in
            defer { season = run.last.info.season }
            let isWhole = startsSeason(run.first) && endsSeason(run.last)
            if run.first.info.season != run.last.info.season {
                return "\(name(run.first, season: true, episode: !isWhole))–\(name(run.last, season: true, episode: !isWhole))"
            }
            if hasSeasons, isWhole, run.first.info.season != nil { return name(run.first, season: true, episode: false) }
            let from = name(run.first, season: hasSeasons && season != run.first.info.season, episode: true)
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
