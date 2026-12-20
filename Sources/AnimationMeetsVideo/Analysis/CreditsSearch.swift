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
    var trace: CreditsTrace
    var candidates: [Candidate]

    var isLongEnough: Bool { range.duration.seconds >= CreditsMatcher.shortest }

    /// Reads no media, only what is in memory; throws when cancelled.
    func run() async throws -> [Result] {
        let work = Task.detached(priority: .userInitiated) {
            let matches = try CreditsMatcher.find(range, in: trace, among: candidates.map(\.trace))
            return zip(candidates, matches).map { candidate, match in
                Result(id: candidate.asset, outcome: Self.outcome(of: match, in: candidate))
            }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func outcome(of match: CreditsMatch?, in candidate: Candidate) -> Result.Outcome {
        guard let match else { return candidate.trace.isEmpty ? .notReady : .notFound }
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
              let mark = source.credits.first(where: { $0.sequence == sequence })
        else { return nil }
        return CreditsSearch(
            kind: mark.kind, sequence: sequence, source: source.id, range: mark.range,
            trace: CreditsTrace(of: source, analysis: analysis),
            candidates: others.map {
                CreditsSearch.Candidate(asset: $0.id, trace: CreditsTrace(of: $0, analysis: analysis), taken: $0.credits.map(\.range))
            }
        )
    }

    /// Marks a sequence in several files at once, so one undo.
    mutating func markCredits(_ kind: CreditsKind, on pieces: [MediaPiece], sequence: UUID) {
        for piece in pieces { markCredits(kind, on: piece, sequence: sequence) }
    }
}
