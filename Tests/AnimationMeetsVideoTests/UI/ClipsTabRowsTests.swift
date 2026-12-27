import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The arrow keys through the Assets tab's rows, headings included, and
/// the headings that close (`ClipsTabRows.swift`).
@Suite struct ClipsTabRowsTests {
    private typealias F = ClipsTabFixtures
    private typealias Model = ClipsTabModel

    /// Two videos of three scenes each, the first of a season and the
    /// second of the next, then a song in no series.
    private struct Shelf {
        let first: MediaClip
        let second: MediaClip
        let song: MediaClip
        let snapshot: Model.Snapshot
        var collapsed = CollapsedHeadings()
        /// The room across for clips side by side; nil for filmstrips.
        var gridWidth: CGFloat?
        var interaction = ClipsTabInteraction()

        init(inSeries: Bool = false, gridWidth: CGFloat? = nil) {
            var first = F.clip("First"), second = F.clip("Second")
            if inSeries {
                first.info = MediaInfo(series: "Show", season: 1, episode: 1)
                second.info = MediaInfo(series: "Show", season: 2, episode: 1)
            }
            song = F.clip("Song", .audio, frameRate: 0)
            let coverage = F.coverage(cuts: [0, 5, 10], end: 20)
            snapshot = F.snapshot([first, second, song], found: [first.id: coverage, second.id: coverage])
            self.first = first
            self.second = second
            self.gridWidth = gridWidth
        }

        var lines: [Model.Line] {
            Model.lines(snapshot: snapshot, used: [:], collapsed: collapsed, gridWidth: gridWidth) {
                FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
            }
        }

        func scenes(_ clip: MediaClip) -> [BrowserItemID] { snapshot.listed[clip.id]?.map(\.id) ?? [] }

        /// Presses a key and does what comes of it, as the view does.
        @discardableResult
        mutating func press(_ key: KeyEquivalent, _ modifiers: EventModifiers = []) -> ClipsTabInteraction.KeyOutcome {
            let outcome = interaction.handleKey(key, modifiers: modifiers, snapshot: snapshot, rows: Model.stopRows(of: lines), skim: .none)
            if case .handled(let effects) = outcome {
                for case .setOpen(let heading, let open) in effects {
                    collapsed.set(heading, open: open)
                    interaction.picked.keep(only: Model.keptWhenCollapsing(snapshot, collapsed: collapsed, picked: interaction.picked))
                }
            }
            return outcome
        }

        var picked: Set<BrowserItemID> { interaction.picked.items }
    }

    // MARK: - Filmstrips

    @Test func downGoesThroughHeadingsAndScenes() {
        var shelf = Shelf()
        let scenes = shelf.scenes(shelf.first)
        shelf.press(.downArrow)
        // On a video's name: the whole of it, as a click there picks.
        #expect(shelf.picked == Set(scenes))
        #expect(shelf.interaction.heading == .heading(shelf.first.id))
        shelf.press(.downArrow)
        #expect(shelf.picked == [scenes[0]] && shelf.interaction.heading == nil)
        shelf.press(.downArrow)
        shelf.press(.downArrow)
        #expect(shelf.picked == [scenes[2]])
        shelf.press(.downArrow)
        #expect(shelf.picked == Set(shelf.scenes(shelf.second)))
        shelf.press(.upArrow)
        #expect(shelf.picked == [scenes[2]])
    }

    /// Left goes out to the heading, then closes it; Right opens it, then
    /// goes in. A closed video is a row like any other.
    @Test func leftAndRightCloseAndOpenAVideo() {
        var shelf = Shelf()
        let scenes = shelf.scenes(shelf.first)
        shelf.interaction.click(scenes[1], flags: [], snapshot: shelf.snapshot)
        shelf.press(.leftArrow)
        #expect(shelf.picked == Set(scenes) && shelf.collapsed.isEmpty)
        shelf.press(.leftArrow)
        #expect(shelf.collapsed == [shelf.first.id])
        // Still picked, under its name.
        #expect(shelf.picked == Set(scenes))
        shelf.press(.downArrow)
        #expect(shelf.picked == Set(shelf.scenes(shelf.second)))
        shelf.press(.upArrow)
        #expect(shelf.picked == Set(scenes))
        shelf.press(.rightArrow)
        #expect(shelf.collapsed.isEmpty && shelf.picked == Set(scenes))
        shelf.press(.rightArrow)
        #expect(shelf.picked == [scenes[0]])
        // A filmstrip has nothing to its right.
        #expect(shelf.press(.rightArrow) == .unhandled)
    }

    /// Its scene hidden by the triangle, the keys go on from the heading
    /// over it rather than from the top.
    @Test func theKeysGoOnFromWhereAClosedHeadingHidThem() {
        var shelf = Shelf()
        shelf.interaction.click(shelf.scenes(shelf.second)[1], flags: [], snapshot: shelf.snapshot)
        shelf.collapsed = [shelf.second.id]
        shelf.press(.downArrow)
        #expect(shelf.picked == [.asset(shelf.song.id)])
    }

    /// Shift takes clips one by one past open headings, and all of a
    /// closed one.
    @Test func shiftExtendsPastOpenHeadingsAndOverClosedOnes() {
        var shelf = Shelf()
        let first = shelf.scenes(shelf.first), second = shelf.scenes(shelf.second)
        shelf.interaction.click(first[2], flags: [], snapshot: shelf.snapshot)
        shelf.press(.downArrow, .shift)
        #expect(shelf.picked == [first[2], second[0]])
        shelf.press(.upArrow, .shift)
        #expect(shelf.picked == [first[2]])
        shelf.collapsed = [shelf.second.id]
        shelf.press(.downArrow, .shift)
        #expect(shelf.picked == Set(first[2...] + second))
        shelf.press(.downArrow, .shift)
        #expect(shelf.picked == Set(first[2...] + second + [.asset(shelf.song.id)]))

        // From a whole video, the next clip after it joins.
        shelf.collapsed = []
        shelf.interaction.pick(.heading(shelf.first.id), flags: [], snapshot: shelf.snapshot)
        shelf.press(.downArrow, .shift)
        #expect(shelf.picked == Set(first + [second[0]]))
    }

    // MARK: - Clips side by side

    /// Two of the three scenes fit across, so the third is under the first.
    @Test func sideBySideDownGoesToTheRowBelowAndRightAlongIt() {
        var shelf = Shelf(gridWidth: 210 + Model.nameIndent)
        let first = shelf.scenes(shelf.first), second = shelf.scenes(shelf.second)
        shelf.interaction.click(first[1], flags: [], snapshot: shelf.snapshot)
        shelf.press(.downArrow)
        #expect(shelf.picked == [first[2]])
        // Past the heading, back across to where it left.
        shelf.press(.downArrow)
        #expect(shelf.picked == Set(second))
        shelf.press(.downArrow)
        #expect(shelf.picked == [second[1]])
        shelf.press(.leftArrow)
        #expect(shelf.picked == [second[0]])
        shelf.press(.rightArrow)
        shelf.press(.rightArrow)
        #expect(shelf.picked == [second[2]])
        shelf.press(.leftArrow, .shift)
        #expect(shelf.picked == [second[1], second[2]])
        shelf.interaction.click(second[0], flags: [], snapshot: shelf.snapshot)
        shelf.press(.leftArrow)
        #expect(shelf.interaction.heading == .heading(shelf.second.id))
    }

    // MARK: - Series and seasons

    private func headings(_ shelf: Shelf) -> [String] {
        shelf.lines.compactMap { line in
            switch line {
            case .group(let group): group.title
            case .heading(let clip, _): clip.name
            default: nil
            }
        }
    }

    @Test func seriesAndSeasonsClose() throws {
        var shelf = Shelf(inSeries: true)
        #expect(headings(shelf) == ["Show", "S01", "First", "S02", "Second", "Not in a Series"])
        let keys = Model.groupKeys(of: shelf.first)
        let season = try #require(keys.season)
        shelf.collapsed = CollapsedHeadings(groups: [season])
        #expect(headings(shelf) == ["Show", "S01", "S02", "Second", "Not in a Series"])
        #expect(Model.isHidden(shelf.scenes(shelf.first)[0], snapshot: shelf.snapshot, collapsed: shelf.collapsed))
        #expect(!Model.isHidden(shelf.scenes(shelf.second)[0], snapshot: shelf.snapshot, collapsed: shelf.collapsed))
        shelf.collapsed = CollapsedHeadings(groups: [keys.series])
        #expect(headings(shelf) == ["Show", "Not in a Series"])
        #expect(Model.shownOrder(shelf.snapshot, collapsed: shelf.collapsed) == [.asset(shelf.song.id)])
        #expect(Model.headings(like: .group(season), snapshot: shelf.snapshot).count == 2)
        #expect(Model.headings(like: .group(keys.series), snapshot: shelf.snapshot).count == 2)
    }

    /// Left walks out from a scene to its series, closing each on the way.
    @Test func leftWalksOutToTheSeries() {
        var shelf = Shelf(inSeries: true)
        let keys = Model.groupKeys(of: shelf.first)
        shelf.interaction.click(shelf.scenes(shelf.first)[0], flags: [], snapshot: shelf.snapshot)
        for _ in 0..<6 { shelf.press(.leftArrow) }
        #expect(shelf.interaction.heading == .group(keys.series))
        #expect(shelf.collapsed == CollapsedHeadings(ids: [shelf.first.id], groups: Set([keys.series, keys.season].compactMap { $0 })))
        #expect(shelf.picked == Set(shelf.scenes(shelf.first) + shelf.scenes(shelf.second)))
        // Nothing further out.
        #expect(shelf.press(.leftArrow) == .unhandled)
        shelf.press(.rightArrow)
        shelf.press(.rightArrow)
        #expect(shelf.interaction.heading == keys.season.map { .group($0) })
    }

    /// All of a series picked stays so as it closes; a part of it is let go.
    @Test func aWholeSeriesStaysPickedWhenClosed() {
        let shelf = Shelf(inSeries: true)
        let series = CollapsedHeadings(groups: [Model.groupKeys(of: shelf.first).series])
        let all = shelf.scenes(shelf.first) + shelf.scenes(shelf.second)
        var picked = BrowserSelection<BrowserItemID>()
        picked.clickAll(all, adding: false, extending: false, in: shelf.snapshot.order)
        picked.keep(only: Model.keptWhenCollapsing(shelf.snapshot, collapsed: series, picked: picked))
        #expect(picked.items == Set(all))
        picked.clickAll(shelf.scenes(shelf.first), adding: false, extending: false, in: shelf.snapshot.order)
        picked.keep(only: Model.keptWhenCollapsing(shelf.snapshot, collapsed: series, picked: picked))
        #expect(picked.items.isEmpty)
    }

    // MARK: - Scrolling

    @Test func goingDownShowsAClipsLastRowUnlessItIsTooTall() {
        let clip = F.clip("Long", seconds: 60)
        let snapshot = F.snapshot([clip])
        let lines = Model.lines(snapshot: snapshot, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .fiveSeconds, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let stop = Model.Stop.item(.asset(clip.id))
        let rows = lines.count - 1
        #expect(rows > 1)
        #expect(Model.lineID(of: stop, goingDown: true, room: 2000, in: lines) == lines.last?.id)
        #expect(Model.lineID(of: stop, goingDown: true, room: 100, in: lines) == lines.first?.id)
        #expect(Model.lineID(of: stop, goingDown: false, room: 2000, in: lines) == lines.first?.id)
    }
}
