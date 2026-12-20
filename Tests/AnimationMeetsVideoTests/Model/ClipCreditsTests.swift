import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ClipCreditsTests {
    private func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    private func range(_ from: Double, _ to: Double) -> CMTimeRange { CMTimeRange(start: s(from), end: s(to)) }

    private func episode(_ number: Int, season: Int = 1, series: String = "Show") -> MediaClip {
        var clip = MediaClip(
            name: "\(number)", kind: .video, url: nil, duration: s(100), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        clip.info = MediaInfo(series: series, season: season, episode: number)
        return clip
    }

    private func project(_ clips: [MediaClip]) -> EditingProject {
        var project = EditingProject.empty
        for clip in clips { project.addMedia(clip) }
        return project
    }

    private func piece(_ clip: MediaClip, _ from: Double, _ to: Double) -> MediaPiece {
        MediaPiece(assetID: clip.id, start: s(from), end: s(to))
    }

    @Test func markingAgainReplacesTheMark() {
        var clip = episode(1)
        let opening = UUID(), ending = UUID()
        clip.markCredits(.ending, sequence: ending, range: range(80, 120))
        clip.markCredits(.opening, sequence: opening, range: range(5, 15))
        // In order, held to the file.
        #expect(clip.credits.map(\.range) == [range(5, 15), range(80, 100)])
        clip.markCredits(.opening, sequence: opening, range: range(40, 50))
        #expect(clip.credits.map(\.range) == [range(40, 50), range(80, 100)])
        // One over another takes its place.
        clip.markCredits(.opening, sequence: UUID(), range: range(45, 60))
        #expect(clip.credits.map(\.range) == [range(45, 60), range(80, 100)])
        clip.markCredits(.opening, sequence: UUID(), range: range(1, 1.01))
        #expect(clip.credits.count == 2)
    }

    @Test func labelsSayWhichEpisodes() throws {
        let clips = (1...6).map { episode($0) }
        var edited = project(clips)
        edited.markCredits(.opening, on: piece(clips[2], 0, 10))
        let id = try #require(edited.clips[2].credits.first?.sequence)
        func label() -> String? { edited.creditsSequences(.opening, forAsset: clips[5].id).first?.label }
        #expect(label() == "OP · E03")
        for index in [0, 1, 4] { edited.markCredits(.opening, on: piece(clips[index], 0, 10), sequence: id) }
        #expect(label() == "OP · E01–E03, E05")
        // The first that has it is first, whichever was marked first.
        #expect(edited.creditsSequences(.opening, forAsset: clips[0].id).first?.members.first == clips[0].id)
        #expect(edited.creditsSequences(.ending, forAsset: clips[0].id).isEmpty)
        edited.markCredits(.opening, on: piece(clips[5], 0, 10))
        #expect(edited.creditsSequences(.opening, forAsset: clips[0].id).map(\.title) == ["OP 1", "OP 2"])

        edited.removeCredits(id, fromAsset: clips[0].id)
        #expect(edited.clips[0].credits.isEmpty)
        #expect(!edited.clips[1].credits.isEmpty)
        edited.removeCredits(id)
        #expect(edited.creditsSequences(.opening, forAsset: clips[0].id).map(\.label) == ["OP · E06"])
    }

    @Test func partsOfSeasonsAreSaidWithTheirEpisodes() {
        let clips = [1, 2].flatMap { season in (1...3).map { episode($0, season: season) } }
        var edited = project(clips)
        let id = UUID()
        for index in 2...4 { edited.markCredits(.ending, on: piece(clips[index], 90, 100), sequence: id) }
        #expect(edited.creditsSequences(.ending, forAsset: clips[0].id).map(\.label) == ["ED · S01 E03–S02 E02"])
    }

    @Test func anotherSeriesCreditsArentOffered() {
        let show = episode(1), other = episode(1, series: "Other")
        var edited = project([show, other])
        edited.markCredits(.opening, on: piece(show, 0, 10))
        #expect(edited.creditsSequences(.opening, forAsset: other.id).isEmpty)
    }

    @Test func undoNamesTheMark() {
        let clips = [episode(1), episode(2)]
        let before = project(clips)
        var one = before
        let id = UUID()
        one.markCredits(.opening, on: piece(clips[0], 0, 10), sequence: id)
        let marked = ProjectChange.step(from: before, to: one)?.name ?? ""
        #expect(marked.hasPrefix("Mark Opening of "))
        var two = one
        two.markCredits(.opening, on: piece(clips[1], 0, 10), sequence: id)
        #expect(ProjectChange.step(from: two, to: before)?.name == "Remove Opening Mark of 2 Files")
    }
}
