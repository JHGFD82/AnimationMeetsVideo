import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@MainActor
@Suite struct CreditsSearchTests {
    private let sequence = UUID()

    private func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 24) }
    private func range(_ from: Double, _ to: Double) -> CMTimeRange { CMTimeRange(start: s(from), end: s(to)) }

    private func episode(_ number: Int, series: String = "Show", kind: MediaKind = .video) -> MediaClip {
        var clip = MediaClip(
            name: "\(number)", kind: kind, url: nil, duration: s(60), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        clip.info = MediaInfo(series: series, season: 1, episode: number)
        return clip
    }

    /// A minute with `opening` 20 s in, the rest unlike any other's.
    private func track(seed: Int, opening: Bool) -> ChangeScoreTrack {
        func noise(_ index: Int, _ seed: Int) -> UInt8 {
            var value = UInt64(truncatingIfNeeded: index / 5 &* 2_654_435_761 &+ seed &* 40_503)
            value ^= value >> 13
            value = value &* 0x9E37_79B9_7F4A_7C15
            return UInt8(truncatingIfNeeded: value >> 56)
        }
        let scores = (0..<1440).map { noise($0, opening && (480..<960).contains($0) ? 0 : seed) }
        return ChangeScoreTrack(timescale: 24, times: scores.indices.map(Int64.init), scores: scores)
    }

    @Test func onlyTheSeriesOtherVideosAreLookedIn() async throws {
        var project = EditingProject.empty
        let clips = (1...6).map { episode($0) }
        // Listed out of order, with a song and another series beside them.
        for clip in clips.reversed() + [episode(7, kind: .audio), episode(1, series: "Other")] { project.addMedia(clip) }
        project.markCredits(.opening, on: MediaPiece(assetID: clips[1].id, start: s(20), end: s(40)), sequence: sequence)
        project.markCredits(.opening, on: MediaPiece(assetID: clips[2].id, start: s(20), end: s(40)), sequence: sequence)
        // Marked by the person as another.
        project.markCredits(.opening, on: MediaPiece(assetID: clips[4].id, start: s(15), end: s(25)))
        let analysis = AssetAnalysis()
        var tracks: [UUID: ChangeScoreTrack] = [:]
        for (index, clip) in clips.enumerated().dropLast() { tracks[clip.id] = track(seed: index + 1, opening: index != 3) }
        // Scores are kept only with the file they were read from.
        let stamp = FileStamp(byteCount: 1, modified: 1)
        analysis.reset(tracks: tracks, sources: AnalysisSources(scores: tracks.mapValues { _ in stamp }))

        let search = try #require(project.creditsSearch(for: sequence, fromAsset: clips[2].id, analysis: analysis))
        #expect(search.source == clips[1].id)
        #expect(search.candidates.map(\.asset) == [clips[0].id, clips[3].id, clips[4].id, clips[5].id])
        let results = try await search.run().results
        let found = try #require(results[0].match)
        #expect(found.isSameFootage)
        // On a cut of the noise within a few frames, as credits end on one.
        #expect(abs(found.range.start.seconds - 20) < 0.14)
        #expect(abs(found.range.end.seconds - 40) < 0.14)
        #expect(results.dropFirst().map(\.outcome) == [.notFound, .alreadyMarked, .notReady])
        #expect(CreditsFinderSheet.certain(results) == [clips[0].id])
    }

    @Test func onlyTheSameFootageStartsTicked() {
        let outcomes: [CreditsMatch.Agreement] = [.same, .partly(differsAt: 12), .soundOnly, .otherPictures]
        let results = outcomes.map { CreditsSearch.Result(id: UUID(), outcome: .found(CreditsMatch(range: range(0, 20), agreement: $0))) }
        #expect(CreditsFinderSheet.certain(results) == [results[0].id])
        #expect(outcomes.map { CreditsFinderSheet.caution($0) == nil } == [true, false, false, false])
    }

    @Test func manyFilesAreNamedByTheirRuns() {
        func file(_ season: Int?, _ number: Int?, _ name: String = "") -> MediaClip {
            var clip = episode(1)
            clip.name = name
            clip.info = MediaInfo(series: "Show", season: season, episode: number)
            return clip
        }
        let files = [file(1, 6), file(1, 8)] + (2...5).map { file(2, $0) } + [file(2, 7), file(3, 8), file(3, 9), file(nil, nil, "Trailer")]
        #expect(CreditsFinderSheet.episodes(files) == "S01 E06, E08; S02 E02–E05, E07; S03 E08–E09; Trailer")
        #expect(CreditsFinderSheet.episodes([file(nil, 1), file(nil, 2), file(nil, 2)]) == "E01–E02, E02")
        #expect(CreditsFinderSheet.episodes([]).isEmpty)
    }

    @Test func tickingOneOfThoseSelectedTicksThemAll() {
        let ids = (0..<4).map { _ in UUID() }
        let selected: Set = [ids[0], ids[1]]
        #expect(CreditsFinderSheet.ticking(ids[0], true, selected: selected, ticked: [ids[3]]) == [ids[0], ids[1], ids[3]])
        #expect(CreditsFinderSheet.ticking(ids[1], false, selected: selected, ticked: [ids[0], ids[3]]) == [ids[3]])
        // Another's checkbox is its own.
        #expect(CreditsFinderSheet.ticking(ids[2], true, selected: selected, ticked: []) == [ids[2]])
    }

    @Test func thereIsNothingToLookInOnceAllHaveIt() {
        var project = EditingProject.empty
        let clips = [episode(1), episode(2)]
        for clip in clips { project.addMedia(clip) }
        #expect(project.creditsSearch(for: sequence, fromAsset: clips[0].id, analysis: AssetAnalysis()) == nil)
        let before = project
        project.markCredits(.ending, Dictionary(uniqueKeysWithValues: clips.map { ($0.id, [range(20, 40)]) }), sequence: sequence)
        #expect(project.creditsSearch(for: sequence, fromAsset: clips[0].id, analysis: AssetAnalysis()) == nil)
        #expect(ProjectChange.step(from: before, to: project)?.name == "Mark Ending of 2 Files")
    }
}
