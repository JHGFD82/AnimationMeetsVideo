import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct KeywordFilterTests {
    private typealias F = ClipsTabFixtures

    /// Skate.mov split into scenes at 0, 5 and 10 (to 20); Song.wav whole.
    private static func fixture() -> (skate: MediaClip, song: MediaClip, snapshot: ClipsTabModel.Snapshot) {
        var skate = F.clip("Skate.mov")
        var song = F.clip("Song.wav", .audio, seconds: 60, frameRate: 0)
        skate.addKeyword("jump", to: CMTimeRange(start: F.s(5), end: F.s(10)))
        skate.addKeyword("park")
        song.addKeyword("music")
        let snapshot = F.snapshot([skate, song], found: [skate.id: F.coverage(cuts: [0, 5, 10], end: 20)])
        return (skate, song, snapshot)
    }

    private func shown(_ snapshot: ClipsTabModel.Snapshot, _ filter: KeywordFilter) -> [String] {
        ClipsTabModel.filtered(snapshot, by: filter).entries.map { $0.sceneNumber.map { "\($0)" } ?? $0.clip.name }
    }

    @Test func picksKeywordsAllOrAnyAndClipsWithNone() {
        let (_, _, snapshot) = Self.fixture()
        var filter = KeywordFilter()
        #expect(shown(snapshot, filter) == ["1", "2", "3", "Song.wav"])
        filter.toggle("Jump")
        #expect(shown(snapshot, filter) == ["2"])
        filter.toggle("music")
        #expect(shown(snapshot, filter).isEmpty)
        filter.match = .any
        #expect(shown(snapshot, filter) == ["2", "Song.wav"])

        // No keywords drops the keywords picked.
        filter.toggleUntagged()
        #expect(filter.keywordCount == 0)
        #expect(shown(snapshot, filter).isEmpty)
        filter.clear()
        #expect(!filter.isActive)
    }

    @Test func searchesNamesScenesAndKeywords() {
        let (_, _, snapshot) = Self.fixture()
        var filter = KeywordFilter()
        filter.text = "song"
        #expect(shown(snapshot, filter) == ["Song.wav"])
        filter.text = "scene 3"
        #expect(shown(snapshot, filter) == ["3"])
        filter.text = "JUM"
        #expect(shown(snapshot, filter) == ["2"])
    }

    @Test func filteringKeepsWhatEditsReadWhole() {
        let (skate, _, snapshot) = Self.fixture()
        var filter = KeywordFilter()
        filter.toggle("jump")
        let filtered = ClipsTabModel.filtered(snapshot, by: filter)
        #expect(filtered.clips.map(\.id) == [skate.id])
        #expect(filtered.byID.count == snapshot.byID.count)
        #expect(filtered.entriesByAsset[skate.id]?.count == 3)
        #expect(filtered.listed[skate.id]?.count == 1)

        // The one scene shown, picked, isn't all of the video to Remove.
        var picked = BrowserSelection<BrowserItemID>()
        picked.selectAll(in: filtered.order)
        #expect(ClipsTabModel.wholeAssetsPicked(snapshot: filtered, picked: picked).isEmpty)

        // Lines draw only what is listed, the heading kept.
        let lines = ClipsTabModel.lines(snapshot: filtered, used: [:]) { entry in
            FilmstripLayout(duration: entry.seconds, interval: .all, cellSize: CGSize(width: 64, height: 36), width: 300)
        }
        #expect(lines.filter(\.isHeading).count == 1)
        #expect(lines.filter(\.startsEntry).count == 1)
    }

    @Test func countsClipsByKeywordAndThoseWithNone() {
        let (_, _, snapshot) = Self.fixture()
        let counts = ClipsTabModel.keywordCounts(snapshot)
        #expect(counts[Keywords.key("park")] == 3)
        #expect(counts[Keywords.key("jump")] == 1)
        #expect(counts[Keywords.key("music")] == 1)
        #expect(counts[""] == nil)
    }

    @Test func threadsSitWhereTheKeywordIsInTheClip() {
        let (_, _, snapshot) = Self.fixture()
        let first = snapshot.entries[0], second = snapshot.entries[1]
        #expect(first.keywordThreads.map(\.name) == ["park"])
        #expect(second.keywordThreads.map(\.name) == ["jump", "park"])
        #expect(second.keywordThreads[0].spans == [SecondsSpan(start: 0, end: 5)])
    }

    @Test func targetsAreTheRangeOrTheClipsPicked() {
        let (skate, _, snapshot) = Self.fixture()
        var picked = BrowserSelection<BrowserItemID>()
        let scene = snapshot.order[1]
        picked.setRange(of: scene, from: 1, to: 2, duration: 5)
        #expect(ClipsTabModel.keywordTargets(picked: picked, snapshot: snapshot)
            == [MediaPiece(assetID: skate.id, start: F.s(6), end: F.s(7))])
        picked.selectAll(in: snapshot.order)
        #expect(ClipsTabModel.keywordTargets(picked: picked, snapshot: snapshot).count == 4)
    }

    @Test func coverageSaysAllSomeOrNone() {
        let (skate, song, _) = Self.fixture()
        var project = EditingProject.empty
        project.addMedia(skate)
        project.addMedia(song)
        let pieces = [skate, song].map { MediaPiece(assetID: $0.id, start: .zero, end: $0.duration) }
        #expect(KeywordCoverage("park", on: pieces, in: project) == .some)
        #expect(KeywordCoverage("park", on: [pieces[0]], in: project) == .all)
        #expect(KeywordCoverage("drone", on: pieces, in: project) == .none)
    }

    @Test func sortingByKeywordsPutsClipsWithNoneLast() {
        var a = F.clip("A"), b = F.clip("B"), c = F.clip("C")
        b.addKeyword("zoo")
        c.addKeyword("apple")
        #expect(BrowserSort.keywords.ordered([a, b, c]).map(\.name) == ["C", "B", "A"])
        a.addKeyword("apple")
        #expect(BrowserSort.keywords.ordered([a, b, c]).map(\.name) == ["A", "C", "B"])
    }

    @Test func keywordColorsAreStableAndIgnoreCase() {
        #expect(Design.keywordColor("Beach") == Design.keywordColor("beach"))
    }
}
