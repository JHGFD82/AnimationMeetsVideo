import CoreMedia
import Foundation

/// Looking for a marked opening or ending in the other files of its series:
/// where it is marked, and what is known of every file it may be in. Made
/// on the main actor and run off it. See docs/credits.md.
struct CreditsSearch: Sendable {
    struct Candidate: Sendable {
        var asset: UUID
        var trace: CreditsTrace
        /// Where the file has other openings and endings already.
        var taken: [CMTimeRange]
        /// The file, and what finds its scenes: credits end at cuts.
        var clip: MediaClip
        var scenes: @Sendable () -> [SceneRange]
    }

    /// What came of looking.
    struct Findings: Equatable, Sendable {
        /// Where the file it is looked for from has it: as marked, or wider
        /// when the others have the same frames just outside it.
        var range: CMTimeRange
        var results: [Result]
    }

    /// What came of looking in one file.
    struct Result: Equatable, Identifiable, Sendable {
        enum Outcome: Equatable, Sendable {
            case found(CreditsMatch)
            case notFound
            /// Found where the file is marked as another opening or ending,
            /// which is left as the person marked it.
            case alreadyMarked
            /// Its scenes and sound aren't read yet.
            case notReady
        }

        var id: UUID
        var outcome: Outcome

        var match: CreditsMatch? {
            if case .found(let match) = outcome { return match }
            return nil
        }
    }

    var kind: CreditsKind
    var sequence: UUID
    /// The file it is looked for from, and where that has it.
    var source: UUID
    var range: CMTimeRange
    /// The other parts of it there, once scenes were taken out of it.
    var otherParts: [CMTimeRange] = []
    var trace: CreditsTrace
    var candidates: [Candidate]

    var isLongEnough: Bool { range.duration.seconds >= CreditsMatcher.shortest }

    /// Reads no media, only what is in memory; throws when cancelled.
    func run() async throws -> Findings {
        let work = Task.detached(priority: .userInitiated) {
            let matches = try CreditsMatcher.find(range, in: trace, among: candidates.map(\.trace))
            let wider = otherParts.isEmpty
                ? CreditsMatcher.widen(range, in: trace, matches: matches, among: candidates.map(\.trace)) : (range, matches)
            return Findings(range: wider.0, results: zip(candidates, wider.1).map { candidate, match in
                Result(id: candidate.asset, outcome: Self.outcome(of: match, in: candidate))
            })
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// Every part of it in a file that has `range` at `found`.
    func parts(at found: CMTimeRange) -> [CMTimeRange] {
        let moved = CMTimeSubtract(found.start, range.start)
        return [found] + otherParts.map { CMTimeRange(start: CMTimeAdd($0.start, moved), duration: $0.duration) }
    }

    private static func outcome(of match: CreditsMatch?, in candidate: Candidate) -> Result.Outcome {
        guard var match else { return candidate.trace.isEmpty ? .notReady : .notFound }
        match.range = candidate.clip.onCuts(match.range, of: candidate.scenes())
        return candidate.taken.contains { TimeRanges.overlap($0, match.range) > .zero } ? .alreadyMarked : .found(match)
    }
}

extension CreditsTrace {
    var isEmpty: Bool { scores == nil && audio == nil }

    @MainActor
    init(of clip: MediaClip, analysis: AssetAnalysis) {
        self.init(scores: analysis.tracks[clip.id], audio: analysis.references[clip.id]?.audioEnvelope, mapping: clip.timeMapping)
    }
}

extension EditingProject {
    /// A search for `sequence` in the videos of its series that don't have
    /// it, in episode order, from the first that has it and is read. Nil
    /// when nothing has it, or every video does.
    @MainActor
    func creditsSearch(for sequence: UUID, fromAsset asset: UUID, analysis: AssetAnalysis) -> CreditsSearch? {
        guard let clip = mediaClip(id: asset) else { return nil }
        let key = clip.info.series.map(MediaInfo.seriesKey)
        let files = clips.filter { $0.kind == .video && $0.info.series.map(MediaInfo.seriesKey) == key }
            .enumerated().sorted { a, b in MediaInfo.precedes(a.element.info, b.element.info) ?? (a.offset < b.offset) }.map(\.element)
        let having = files.filter { file in file.credits.contains { $0.sequence == sequence } }
        let others = files.filter { file in !file.credits.contains { $0.sequence == sequence } }
        guard !others.isEmpty,
              let source = having.first(where: { analysis.tracks[$0.id] != nil }) ?? having.first,
              // The longest part, the surest to be told by.
              let mark = source.credits.filter({ $0.sequence == sequence }).max(by: { $0.range.duration < $1.range.duration })
        else { return nil }
        let project = self, tracks = analysis.tracks
        return CreditsSearch(
            kind: mark.kind, sequence: sequence, source: source.id, range: mark.range,
            otherParts: source.credits.filter { $0.sequence == sequence && $0 != mark }.map(\.range),
            trace: CreditsTrace(of: source, analysis: analysis),
            candidates: others.map { file in
                CreditsSearch.Candidate(
                    asset: file.id, trace: CreditsTrace(of: file, analysis: analysis), taken: file.credits.map(\.range), clip: file,
                    scenes: { project.scenes(ofAsset: file.id, track: tracks[file.id]) }
                )
            }
        )
    }

    /// Marks a sequence in several files at once, so one undo.
    mutating func markCredits(_ kind: CreditsKind, _ marks: [UUID: [CMTimeRange]], sequence: UUID) {
        for index in clips.indices {
            if let ranges = marks[clips[index].id] { clips[index].markCredits(kind, sequence: sequence, ranges: ranges) }
        }
    }
}
