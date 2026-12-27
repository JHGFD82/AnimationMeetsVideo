import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct CreditsBlocksTests {
    private typealias F = ClipsTabFixtures

    private let op = UUID(), op2 = UUID(), ed = UUID()

    private func range(_ from: Double, _ to: Double) -> CMTimeRange { CMTimeRange(start: F.s(from), end: F.s(to)) }

    /// A 20 s episode.
    private func episode(_ number: Int, season: Int = 1, _ marks: [(CreditsKind, UUID, Double, Double)] = []) -> MediaClip {
        var clip = F.clip("S\(season)E\(number)")
        clip.info = MediaInfo(series: "Show", season: season, episode: number)
        for (kind, sequence, from, to) in marks { clip.markCredits(kind, sequence: sequence, range: range(from, to)) }
        return clip
    }

    /// Each with scenes starting at 0, 5, 10 and 15 s.
    private func snapshot(_ clips: [MediaClip], showing: Set<UUID> = []) -> ClipsTabModel.Snapshot {
        let found = F.coverage(cuts: [0, 5, 10, 15], end: 20)
        return ClipsTabModel.makeSnapshot(
            clips: clips, sort: .added, tracks: Dictionary(uniqueKeysWithValues: clips.map { ($0.id, F.track) }), showingCredits: showing
        ) { _, _ in found }
    }

    /// The list as text: headings by title, scenes by episode and start.
    private func listing(_ snapshot: ClipsTabModel.Snapshot, collapsed: CollapsedHeadings = []) -> [String] {
        ClipsTabModel.lines(snapshot: snapshot, used: [:], collapsed: collapsed) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 400)
        }.map { line in
            switch line {
            case .group(let group): group.title
            case .heading(let clip, _): "[\(clip.name)]"
            case .credits(let block): block.sequence.label
            case .strip(let entry, _, _, _): "\(entry.clip.name) \(Int(entry.start.seconds))"
            case .title, .grid, .note: "?"
            }
        }
    }

    // MARK: - Listing

    @Test func creditsAreListedOnceFromTheFirstEpisodeThatHasThem() {
        // Marked in the second first, and at another time in each.
        let second = episode(2, [(.opening, op, 5, 10), (.ending, ed, 15, 20)])
        let first = episode(1, [(.opening, op, 0, 5), (.ending, ed, 15, 20)])
        let shown = snapshot([second, first])
        #expect(listing(shown) == [
            "Show", "Openings", "OP · E01–E02", "S1E1 0", "S01", "[S1E1]", "S1E1 5", "S1E1 10", "[S1E2]", "S1E2 0", "S1E2 10",
            "Endings", "ED · E01–E02", "S1E1 15",
        ])
        // What is listed is what the arrows and Shift-click go through.
        #expect(shown.order.count == 6)
        #expect(ClipsTabModel.hiddenCredits(of: second, snapshot: shown) == [.opening, .ending])
        // Dragged from the heading, it is the first episode's.
        #expect(shown.creditsBefore[first.id]?.first?.pieces == [MediaPiece(assetID: first.id, start: F.s(0), end: F.s(5))])
    }

    /// A series' openings are together over its seasons, in the order of
    /// the episodes they are first in, and its endings under them.
    @Test func openingsAndEndingsStandApartFromTheSeasons() {
        let clips = (1...4).map { episode($0, [(.opening, $0 < 3 ? op : op2, 0, 5), (.ending, ed, 15, 20)]) }
        #expect(listing(snapshot(clips)).filter { !$0.hasPrefix("S1E") } == [
            "Show", "Openings", "OP 1 · E01–E02", "OP 2 · E03–E04", "S01", "[S1E1]", "[S1E2]", "[S1E3]", "[S1E4]",
            "Endings", "ED · E01–E04",
        ])
    }

    /// Those of several seasons come first, then each season's own; none
    /// is in with a season's episodes.
    @Test func creditsOfEverySeasonAreListedTogether() {
        let clips = [1, 2].flatMap { season in
            (1...2).map { episode($0, season: season, [(.opening, season == 1 ? op : op2, 0, 5), (.ending, ed, 15, 20)]) }
        }
        let headings = listing(snapshot(clips)).filter { !$0.hasPrefix("S1E") && !$0.hasPrefix("S2E") }
        #expect(headings == [
            "Show", "Openings", "OP · S01", "OP · S02", "S01", "[S1E1]", "[S1E2]", "S02", "[S2E1]", "[S2E2]", "Endings", "ED · S01–S02",
        ])
    }

    /// Each heading is set in under the one it belongs to.
    @Test func headingsAreSetInByWhatTheyAreUnder() {
        var single = F.clip("Single")
        single.info = MediaInfo(series: "Show")
        let shown = snapshot([episode(1, [(.opening, op, 0, 5)]), single, F.clip("Loose")])
        let lines = ClipsTabModel.lines(snapshot: shown, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 400)
        }
        let depths = lines.compactMap { line -> String? in
            let depth = ClipsTabModel.depth(of: line, snapshot: shown)
            return switch line {
            case .group(let group): "\(depth) \(group.title)"
            case .heading(let clip, _): "\(depth) \(clip.name)"
            case .credits(let block): "\(depth) \(block.sequence.title)"
            default: depth == 0 ? nil : "a picture set in"
            }
        }
        #expect(depths == [
            "0 Show", "1 Openings", "2 OP", "1 S01", "2 S1E1", "1 Single", "0 Not in a Series", "1 Loose",
        ])
    }

    /// Pictures line up with the name of the video, opening or season they
    /// are under, and rows are cut to the room that leaves.
    @Test(arguments: [CGFloat?.none, 400]) func picturesLineUpWithTheNameOverThem(_ gridWidth: CGFloat?) {
        let shown = snapshot([episode(1, [(.opening, op, 0, 5)]), F.clip("Loose")])
        let lines = ClipsTabModel.lines(snapshot: shown, used: [:], gridWidth: gridWidth) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 400)
        }
        let level = ClipsTabModel.levelIndent, name = ClipsTabModel.nameIndent
        var over: CGFloat = 0
        var checked = 0
        for line in lines {
            let indent = ClipsTabModel.indent(of: line, snapshot: shown)
            switch line {
            case .heading, .credits, .group: over = indent + name
            case .title: over = indent
            case .strip: #expect(indent == over)
            case .grid(let cells):
                #expect(indent == over)
                let width = cells.map(\.columnWidth).reduce(0, +) + CGFloat(cells.count - 1) * ClipsTabModel.gridSpacing
                #expect(indent + width <= 400.5)
            case .note: break
            }
            if case .strip = line { checked += 1 }
            if case .grid = line { checked += 1 }
        }
        #expect(checked >= 3)
        // The last is a video under "Not in a Series".
        #expect(over == level + name)
    }

    /// Openings and Endings close as a season does, and a rule parts them
    /// from the seasons even then.
    @Test func openingsClose() {
        let clip = episode(1, [(.opening, op, 0, 5), (.ending, ed, 15, 20)])
        let shown = snapshot([clip])
        let series = ClipsTabModel.groupKeys(of: clip).series
        let openings = ClipsTabModel.creditsKey(.opening, series: series), endings = ClipsTabModel.creditsKey(.ending, series: series)
        let collapsed = CollapsedHeadings(groups: [openings, endings])
        #expect(listing(shown, collapsed: collapsed) == ["Show", "Openings", "S01", "[S1E1]", "S1E1 5", "S1E1 10", "Endings"])
        #expect(ClipsTabModel.isHidden(shown.entries[0].id, snapshot: shown, collapsed: collapsed))
        #expect(ClipsTabModel.allGroupKeys(of: clip).contains(openings))
        // One level with the seasons, for closing them all.
        #expect(ClipsTabModel.headings(like: .group(openings), snapshot: shown).count == 3)
        let all = CollapsedHeadings(groups: Set([openings, endings] + [ClipsTabModel.groupKeys(of: clip).season].compactMap { $0 }))
        let lines = ClipsTabModel.lines(snapshot: shown, used: [:], collapsed: all) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 400)
        }
        let rules = ClipsTabModel.rules(of: lines)
        #expect(lines.map { rules[$0.id] == .above } == [false, false, true, true])
    }

    /// Found in another episode, an opening can end a frame past the cut
    /// there, or short of it; that frame isn't a scene of its own.
    @Test func aFrameOffACutIsOnIt() {
        let frame = 1.0 / 24
        for (from, to) in [(5.0, 10 + frame), (5 + frame, 10 - frame), (5 - 3 * frame, 10 + 3 * frame)] {
            let shown = snapshot([episode(1, [(.opening, op, from, to)])])
            #expect(listing(shown) == ["Show", "Openings", "OP · E01", "S1E1 5", "S01", "[S1E1]", "S1E1 0", "S1E1 10", "S1E1 15"])
            #expect(shown.creditsBefore.values.first?.first?.pieces == [MediaPiece(assetID: shown.clips[0].id, start: F.s(5), end: F.s(10))])
        }
    }

    /// Ends off a cut part the scenes there; what is outside stays listed.
    @Test func aMarkOffTheCutsPartsItsScenes() {
        let clips = [episode(1, [(.opening, op, 2, 7)])]
        let shown = snapshot(clips)
        #expect(listing(shown) == ["Show", "Openings", "OP · E01", "S1E1 2", "S1E1 5", "S01", "[S1E1]", "S1E1 0", "S1E1 7", "S1E1 10", "S1E1 15"])
        #expect(Set(shown.entries.map(\.id)).count == shown.entries.count)
        let parts = shown.entries.reduce(0) { $0 + $1.seconds }
        #expect(abs(parts - 20) < 1e-6)
    }

    @Test func theyCanBeShownInAnEpisodeAgain() {
        let clips = [episode(1, [(.opening, op, 0, 5)]), episode(2, [(.opening, op, 0, 5)])]
        let shown = snapshot(clips, showing: Set(clips.map(\.id)))
        // Still only under OP for the episode it is listed from.
        #expect(listing(shown).suffix(6) == ["S1E1 15", "[S1E2]", "S1E2 0", "S1E2 5", "S1E2 10", "S1E2 15"])
        #expect(Set(shown.order).count == shown.order.count)
        #expect(ClipsTabModel.hiddenCredits(of: clips[1], snapshot: shown).isEmpty)
    }

    /// A video listed whole has no scenes to leave out, but gives its own.
    @Test func aVideoShownWholeStillGivesItsOpening() {
        let clip = episode(1, [(.opening, op, 2, 7)])
        let shown = ClipsTabModel.makeSnapshot(clips: [clip], sort: .added, tracks: [:]) { _, _ in nil }
        #expect(shown.order.count == 2)
        #expect(shown.creditsBefore[clip.id]?.first?.pieces == [MediaPiece(assetID: clip.id, start: F.s(2), end: F.s(7))])
        #expect(shown.order.last == .asset(clip.id))
    }

    // MARK: - Picks

    @Test func aFileIsWhollyPickedWithoutItsCredits() {
        let clips = [episode(1, [(.opening, op, 0, 5)]), episode(2, [(.opening, op, 0, 5)])]
        let shown = snapshot(clips)
        var picked = BrowserSelection<BrowserItemID>()
        picked.clickAll(shown.listed[clips[1].id]!.map(\.id), adding: false, extending: false, in: shown.order)
        #expect(ClipsTabModel.wholeAssetsPicked(snapshot: shown, picked: picked) == [clips[1].id])
    }

    @Test func collapsingHidesOnlyThatHeadingsScenes() {
        let clips = [episode(1, [(.opening, op, 0, 5)])]
        let shown = snapshot(clips)
        #expect(listing(shown, collapsed: [op]) == ["Show", "Openings", "OP · E01", "S01", "[S1E1]", "S1E1 5", "S1E1 10", "S1E1 15"])
        #expect(listing(shown, collapsed: [clips[0].id]) == ["Show", "Openings", "OP · E01", "S1E1 0", "S01", "[S1E1]"])
        let opening = shown.entries[0].id
        #expect(ClipsTabModel.isHidden(opening, snapshot: shown, collapsed: [op]))
        #expect(!ClipsTabModel.isHidden(opening, snapshot: shown, collapsed: [clips[0].id]))
    }

    /// Play stays within the opening it starts in.
    @Test func playingAnOpeningStopsAtItsEnd() {
        let shown = snapshot([episode(1, [(.opening, op, 0, 10)])])
        #expect(ClipsTabModel.entries(after: shown.entries[0].id, snapshot: shown).map(\.start.seconds) == [5])
        #expect(ClipsTabModel.entries(after: shown.entries[1].id, snapshot: shown).isEmpty)
    }

    @Test func whatCanBeMarkedIsARangeOrScenesNextToEachOther() {
        let clip = episode(1), shown = snapshot([clip])
        let scenes = shown.entries
        var picked = BrowserSelection<BrowserItemID>()
        picked.click(scenes[1].id)
        picked.commandClick(scenes[2].id)
        func target() -> MediaPiece? { ClipsTabModel.creditsTarget(from: scenes[1].id, picked: picked, snapshot: shown) }
        #expect(target() == MediaPiece(assetID: clip.id, start: F.s(5), end: F.s(15)))
        picked.commandClick(scenes[2].id)
        picked.commandClick(scenes[3].id)
        #expect(target() == nil)
        ClipsTabModel.pickRange(in: &picked, from: 1, to: 7, of: scenes[1], snapshot: shown)
        #expect(target() == MediaPiece(assetID: clip.id, start: F.s(6), end: F.s(12)))
    }

    // MARK: - Filtering

    /// A filter that hides the episodes still lists an opening it matches.
    @Test func theFilterReachesCredits() {
        var first = episode(1, [(.opening, op, 0, 5)])
        first.addKeyword("sky", to: range(0, 5))
        let shown = snapshot([first, episode(2, [(.opening, op, 0, 5)])])
        var filter = KeywordFilter()
        filter.toggle("sky")
        let filtered = ClipsTabModel.filtered(shown, by: filter)
        #expect(listing(filtered) == ["Show", "Openings", "OP · E01–E02", "S1E1 0"])
        #expect(filtered.order.count == 1)
    }
}
