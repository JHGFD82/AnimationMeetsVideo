import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ClipCreditsTests {
    private func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    private func range(_ from: Double, _ to: Double) -> CMTimeRange { CMTimeRange(start: s(from), end: s(to)) }

    private func episode(_ number: Int, season: Int = 1, series: String = "Show") -> MediaClip {
        var clip = MediaClip(
            name: "\(number)", kind: .video, url: nil, duration: s(100), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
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

    /// As one anime project had them: three seasons of four, a short
    /// bumper in the first and once in the third, an opening a season,
    /// and the first season's ending in all but its third episode.
    private func threeSeasons() -> (EditingProject, clips: [MediaClip]) {
        var clips = [1, 2, 3].flatMap { season in (1...4).map { episode($0, season: season) } }
        let bumper = UUID(), openings = [UUID(), UUID(), UUID()], ending = UUID()
        for (index, clip) in clips.enumerated() {
            let season = (clip.info.season ?? 1) - 1
            if season == 0 || index == 10 { clips[index].markCredits(.opening, sequence: bumper, range: range(0, 12)) }
            clips[index].markCredits(.opening, sequence: openings[season], range: range(12, 30))
            if season == 0, index != 2 { clips[index].markCredits(.ending, sequence: ending, range: range(80, 95)) }
        }
        return (project(clips), clips)
    }

    @Test func sequencesSayTheirSeasonsAndAreNumberedOnlyAmongTheirOwn() {
        let (edited, clips) = threeSeasons()
        let openings = edited.creditsSequences(.opening, forAsset: clips[0].id)
        // One of several seasons and one a season: the seasons tell them
        // apart, not numbers.
        #expect(openings.map(\.label) == ["OP · S01, S03 E03", "OP · S01", "OP · S02", "OP · S03"])
        #expect(edited.creditsSequences(.ending, forAsset: clips[0].id).map(\.label) == ["ED · S01 E01–E02, E04"])
    }

    @Test func choicesOfferWhatIsAddedToThenTheSeasonsOwn() {
        let (edited, clips) = threeSeasons()
        let choices = { (clip: MediaClip, from: Double, to: Double) in
            edited.creditsChoices(.opening, forAsset: clip.id, range: self.range(from, to)).map { ($0.sequence.label, $0.effect, $0.isNearby) }
        }
        // Just after the third season's opening: added to, then the
        // season's, then the rest.
        let after = choices(clips[8], 30, 40)
        #expect(after.map(\.0) == ["OP · S03", "OP · S01, S03 E03", "OP · S01", "OP · S02"])
        #expect(after.map(\.1) == [.adds, .joins, .joins, .joins])
        #expect(after.map(\.2) == [true, true, false, false])
        // Away from it, it would move the episode's mark.
        let away = choices(clips[8], 50, 60)
        #expect(away.map(\.0) == ["OP · S01, S03 E03", "OP · S03", "OP · S01", "OP · S02"])
        #expect(away.map(\.1) == [.joins, .moves, .joins, .joins])
    }

    @Test func anotherSeriesCreditsArentOffered() {
        let show = episode(1), other = episode(1, series: "Other")
        var edited = project([show, other])
        edited.markCredits(.opening, on: piece(show, 0, 10))
        #expect(edited.creditsSequences(.opening, forAsset: other.id).isEmpty)
    }

    /// Listed from one episode, a scene that isn't part of it must not stay
    /// hidden in the others.
    @Test func aSceneTakenOutIsTakenOutEverywhere() {
        let clips = [episode(1), episode(2)]
        var edited = project(clips)
        let id = UUID()
        edited.markCredits(.opening, on: piece(clips[0], 10, 40), sequence: id)
        // A frame longer there.
        edited.markCredits(.opening, on: piece(clips[1], 50, 80.04), sequence: id)

        var end = edited
        end.excludeCredits(piece(clips[0], 35, 40), from: id)
        #expect(end.clips[0].credits.map(\.range) == [range(10, 35)])
        #expect(end.clips[1].credits.map(\.range) == [range(50, 75)])

        var middle = edited
        middle.excludeCredits(piece(clips[0], 20, 25), from: id)
        #expect(middle.clips[0].credits.map(\.range) == [range(10, 20), range(25, 40)])
        #expect(middle.clips[1].credits.map(\.range) == [range(50, 60), range(65, 80.04)])
        let sequences = CreditsSequence.all(in: middle.clips)
        #expect(sequences.map(\.members) == [clips.map(\.id)])
        #expect(sequences.map(\.label) == ["OP · E01–E02"])
        #expect(ProjectChange.step(from: edited, to: middle)?.name == "Change Opening of 2 Files")

        edited.excludeCredits(piece(clips[1], 50, 80), from: id)
        #expect(edited.clips.allSatisfy { $0.credits.isEmpty })
    }

    /// Quick frames left before an opening, added to it in one episode, are
    /// added where the others have a cut just as far before it.
    @Test func whatIsAddedIsAddedWhereTheOthersHaveIt() {
        let clips = [episode(1), episode(2), episode(3)]
        var edited = project(clips)
        let id = UUID()
        for clip in clips { edited.markCredits(.opening, on: piece(clip, 10, 40), sequence: id) }
        func scenes(_ cuts: [Double]) -> [SceneRange] {
            zip(cuts, cuts.dropFirst()).map { SceneRange(start: s($0), end: s($1), origin: .auto) }
        }
        let cuts = [clips[0].id: scenes([0, 9.5, 10, 40, 100]), clips[1].id: scenes([0, 9.54, 10, 40, 100]), clips[2].id: scenes([0, 8, 10, 40, 100])]
        edited.extendCredits(id, with: piece(clips[0], 9.5, 10), scenes: { cuts[$0] ?? [] })
        #expect(edited.clips.map { $0.credits.map(\.range) } == [[range(9.5, 40)], [range(9.54, 40)], [range(10, 40)]])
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
