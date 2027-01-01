import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Fixtures for the Assets tab's model and interaction tests: assets, the
/// scenes found in them, and the snapshot made of them.
enum ClipsTabFixtures {
    static func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    static func clip(_ name: String, _ kind: MediaKind = .video, seconds: Double = 20, frameRate: Double = 24) -> MediaClip {
        MediaClip(name: name, kind: kind, url: nil, duration: s(seconds), frameRate: frameRate, colorSpace: .rec709, codecName: "T")
    }

    static let track = ChangeScoreTrack(timescale: 600, times: [0, 1], scores: [0, 0])

    /// Scenes starting at each of `cuts` (the first at 0) and running to
    /// the next, or to `end`; the ones in `manual` set by hand.
    static func coverage(cuts: [Double], end: Double, manual: Set<Double> = [], uncovered: [CMTimeRange] = []) -> SceneCoverage {
        let scenes = zip(cuts, cuts.dropFirst() + [end]).map { start, end in
            SceneRange(start: s(start), end: s(end), origin: manual.contains(start) ? .manual : .auto)
        }
        return SceneCoverage(scenes: scenes, usable: [CMTimeRange(start: .zero, end: s(end))], uncovered: uncovered)
    }

    /// A snapshot of `clips`, in that order, with the scenes in `found` for
    /// the videos that have scores (`scored`).
    static func snapshot(
        _ clips: [MediaClip], scored: Set<UUID>? = nil, found: [UUID: SceneCoverage] = [:]
    ) -> ClipsTabModel.Snapshot {
        let scored = scored ?? Set(found.keys)
        let tracks = Dictionary(uniqueKeysWithValues: scored.map { ($0, track) })
        return ClipsTabModel.makeSnapshot(clips: clips, sort: .added, tracks: tracks) { clip, _ in found[clip.id] }
    }
}

@Suite struct ClipsTabModelTests {
    private typealias F = ClipsTabFixtures

    // MARK: - Snapshot

    @Test func soundUndetectedAndUnscoredVideosAreOneClipEach() {
        let song = F.clip("Song", .audio, frameRate: 0)
        var skipped = F.clip("Skipped")
        skipped.skipsSceneDetection = true
        let unscored = F.clip("Unscored")
        let coverage = F.coverage(cuts: [0, 10], end: 20)
        let snapshot = F.snapshot(
            [song, skipped, unscored], scored: [song.id, skipped.id], found: [song.id: coverage, skipped.id: coverage]
        )
        #expect(snapshot.order == [.asset(song.id), .asset(skipped.id), .asset(unscored.id)])
        #expect(snapshot.coverage.isEmpty)
        #expect(snapshot.entries.allSatisfy { $0.sceneNumber == nil && $0.duration == $0.clip.duration })
    }

    @Test func aVideoWithScenesFoundIsItsNumberedScenes() {
        let video = F.clip("Video")
        let snapshot = F.snapshot([video], found: [video.id: F.coverage(cuts: [0, 5, 12], end: 20, manual: [5])])
        #expect(snapshot.entries.map(\.sceneNumber) == [1, 2, 3])
        #expect(snapshot.entries.map(\.setByHand) == [false, true, false])
        #expect(snapshot.entries.map(\.start.seconds) == [0, 5, 12])
        #expect(snapshot.entries.map(\.seconds) == [5, 7, 8])
        #expect(snapshot.entriesByAsset[video.id]?.map(\.id) == snapshot.order)
        #expect(snapshot.scenes(of: video.id).count == 3)
    }

    // MARK: - Lines

    @Test func linesHeadOnlyVideosSplitIntoScenesAndGiveEachRowOfAStripALine() throws {
        let video = F.clip("Video", seconds: 20)
        let song = F.clip("Song", .audio, seconds: 20, frameRate: 0)
        let snapshot = F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        let cell = CGSize(width: 96, height: 54)
        // Ten one-second thumbnails, three to a row: four rows a clip.
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .oneSecond, cellSize: cell, width: 300)
        }
        let kinds = lines.map { line -> String in
            switch line {
            case .group: "group"
            case .heading: "heading"
            case .credits: "credits"
            case .title: "title"
            case .strip: "strip"
            case .grid: "grid"
            case .note: "note"
            }
        }
        // A scene's number sits on its strip, so it has no title line.
        let scene = ["strip", "strip", "strip", "strip"]
        let songClip = ["title"] + Array(repeating: "strip", count: 7)
        #expect(kinds == ["heading"] + scene + scene + songClip)
        #expect(Set(lines.map(\.id)).count == lines.count)
        // Show in Assets goes to a scene's first strip row.
        let firstScene = try #require(snapshot.order.first)
        #expect(ClipsTabModel.lineID(of: firstScene, in: lines) == lines[1].id)
        #expect(lines[1].startsEntry)
        #expect(!lines[2].startsEntry)
    }

    /// Sorted by series, each series' name heads its files, and each of its
    /// seasons heads its own; files in no series come last under a heading
    /// of their own. A rule sits over each series, not between it and its
    /// first season.
    @Test func sortedBySeriesClipsSitUnderSeriesAndSeasonHeadings() throws {
        func info(_ clip: MediaClip, _ info: MediaInfo) -> MediaClip {
            var clip = clip
            clip.info = info
            return clip
        }
        let s1e1 = info(F.clip("a", .audio, frameRate: 0), MediaInfo(series: "Show", season: 1, episode: 1))
        let s1e2 = info(F.clip("b", .audio, frameRate: 0), MediaInfo(series: "show", season: 1, episode: 2))
        let s2e1 = info(F.clip("c", .audio, frameRate: 0), MediaInfo(series: "Show", season: 2, episode: 1))
        let other = info(F.clip("d", .audio, frameRate: 0), MediaInfo(series: "Other"))
        let loose = F.clip("e", .audio, frameRate: 0)
        let snapshot = ClipsTabModel.makeSnapshot(clips: [loose, s2e1, other, s1e2, s1e1], sort: .episode, tracks: [:]) { _, _ in nil }
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let groups = lines.compactMap { line -> ClipsTabModel.GroupHeading? in
            if case .group(let group) = line { return group }
            return nil
        }
        #expect(groups.map(\.title) == ["Other", "Show", "S01", "S02", "Not in a Series"])
        #expect(groups[1].assetIDs == [s1e1.id, s1e2.id, s2e1.id])
        #expect(groups[2].assetIDs == [s1e1.id, s1e2.id])
        #expect(groups[4].assetIDs == [loose.id])
        let rules = ClipsTabModel.rules(of: lines)
        #expect(rules[.group(groups[1].key)] == .above)
        #expect(rules[.group(groups[2].key)] == nil)
        // A heading's click picks its files.
        let picked = snapshot.itemsUnder[.group(groups[2].key)]
        #expect(picked == [.asset(s1e1.id), .asset(s1e2.id)])

        // With no series anywhere, nothing is grouped.
        let plain = ClipsTabModel.makeSnapshot(clips: [loose], sort: .episode, tracks: [:]) { _, _ in nil }
        let plainLines = ClipsTabModel.lines(snapshot: plain, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        #expect(!plainLines.contains { $0.isGroup })
    }

    /// Whatever the order chosen, the files of a series come together
    /// under its name at the top, in episode order however they were
    /// added; the rest follow in the order chosen, under a heading.
    @Test func seriesGatherUnderTheirNameInEveryOrder() {
        func info(_ clip: MediaClip, _ info: MediaInfo) -> MediaClip {
            var clip = clip
            clip.info = info
            return clip
        }
        let loose = F.clip("a", .audio, frameRate: 0)
        let e2 = info(F.clip("b", .audio, frameRate: 0), MediaInfo(series: "Show", season: 1, episode: 2))
        let other = F.clip("c", .audio, frameRate: 0)
        let e1 = info(F.clip("d", .audio, frameRate: 0), MediaInfo(series: "Show", season: 1, episode: 1))
        for sort in [BrowserSort.added, .name, .duration, .kind] {
            let snapshot = ClipsTabModel.makeSnapshot(clips: [loose, e2, other, e1], sort: sort, tracks: [:]) { _, _ in nil }
            #expect(snapshot.groupsBySeries)
            #expect(snapshot.clips.map(\.id) == [e1.id, e2.id, loose.id, other.id], "\(sort)")
            let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
                FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
            }
            let titles = lines.compactMap { line -> String? in
                if case .group(let group) = line { return group.title }
                return nil
            }
            #expect(titles == ["Show", "S01", "Not in a Series"])
        }
        let none = ClipsTabModel.makeSnapshot(clips: [other, loose], sort: .added, tracks: [:]) { _, _ in nil }
        #expect(!none.groupsBySeries)
        #expect(none.clips.map(\.id) == [other.id, loose.id])
    }

    /// Freeze frames are listed after everything else under a heading of
    /// their own, whether or not the files are in series, and closing it
    /// puts them away.
    @Test func freezeFramesAreListedByThemselves() {
        var freeze = F.clip("b Freeze", .image, frameRate: 0)
        freeze.isFreezeFrame = true
        // Given its video's series in the info editor, it stays there.
        freeze.info = MediaInfo(series: "Show", season: 1, episode: 1)
        let loose = F.clip("z", .audio, frameRate: 0)
        var episode = F.clip("d", .audio, frameRate: 0)
        episode.info = MediaInfo(series: "Show", season: 1, episode: 1)
        func titles(_ snapshot: ClipsTabModel.Snapshot) -> [String] {
            ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
                FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
            }.compactMap { line in
                switch line {
                case .group(let group): group.title
                case .strip(let entry, _, _, _), .title(let entry, _): entry.clip.name
                case .grid(let cells): cells.first?.entry.clip.name
                default: nil
                }
            }
        }
        let plain = ClipsTabModel.makeSnapshot(clips: [freeze, loose], sort: .name, tracks: [:]) { _, _ in nil }
        #expect(!plain.groupsBySeries)
        #expect(plain.clips.map(\.id) == [loose.id, freeze.id])
        #expect(titles(plain).filter { $0 == "Freeze Frames" }.count == 1)
        #expect(titles(plain).last == "b Freeze")
        let line = ClipsTabModel.LineID.group(ClipsTabModel.freezeFramesKey)
        #expect(plain.itemsUnder[line]?.map(\.assetID) == [freeze.id])

        let mixed = ClipsTabModel.makeSnapshot(clips: [freeze, loose, episode], sort: .added, tracks: [:]) { _, _ in nil }
        #expect(mixed.clips.map(\.id) == [episode.id, loose.id, freeze.id])
        #expect(titles(mixed).filter { ["Show", "S01", "Not in a Series", "Freeze Frames"].contains($0) }
            == ["Show", "S01", "Not in a Series", "Freeze Frames"])
    }

    /// A file's info button opens the editor on every file selected when
    /// the file is one of them, a video counting by any scene of it, and
    /// on the file alone when it isn't.
    @Test func anInfoButtonOpensOnTheSelectionItIsIn() {
        let video = F.clip("Video", seconds: 20)
        let song = F.clip("Song", .audio, seconds: 20, frameRate: 0)
        let other = F.clip("Other", .audio, seconds: 20, frameRate: 0)
        let snapshot = F.snapshot([video, song, other], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        var picked = BrowserSelection<BrowserItemID>()
        picked.click(.asset(song.id))
        picked.commandClick(snapshot.listed[video.id]?.last?.id ?? .asset(video.id))
        #expect(ClipsTabModel.assetsForInfo(ofAsset: video.id, picked: picked, snapshot: snapshot) == [video.id, song.id])
        #expect(ClipsTabModel.assetsForInfo(ofAsset: song.id, picked: picked, snapshot: snapshot) == [video.id, song.id])
        #expect(ClipsTabModel.assetsForInfo(ofAsset: other.id, picked: picked, snapshot: snapshot) == [other.id])
    }

    /// A video picked whole stays picked as its scenes are collapsed under
    /// its name, which shows it picked; a part of one, hidden, is let go.
    @Test func aWholeVideoStaysPickedWhenCollapsed() {
        let whole = F.clip("Whole", seconds: 20)
        let part = F.clip("Part", seconds: 20)
        let snapshot = F.snapshot([whole, part], found: [
            whole.id: F.coverage(cuts: [0, 10], end: 20), part.id: F.coverage(cuts: [0, 10], end: 20),
        ])
        let wholeScenes = snapshot.listed[whole.id]?.map(\.id) ?? []
        let partScenes = snapshot.listed[part.id]?.map(\.id) ?? []
        #expect(wholeScenes.count == 2)
        var picked = BrowserSelection<BrowserItemID>()
        picked.clickAll(wholeScenes, adding: false, extending: false, in: snapshot.order)
        picked.commandClick(partScenes[0])
        #expect(ClipsTabModel.isWhollyPicked(whole.id, snapshot: snapshot, picked: picked))
        #expect(!ClipsTabModel.isWhollyPicked(part.id, snapshot: snapshot, picked: picked))

        picked.keep(only: ClipsTabModel.keptWhenCollapsing(snapshot, collapsed: [whole.id, part.id], picked: picked))
        #expect(picked.items == Set(wholeScenes))
        #expect(ClipsTabModel.isWhollyPicked(whole.id, snapshot: snapshot, picked: picked))
    }

    /// In filmstrips a rule parts each clip from the one before, but never
    /// a video's name from its first scene, nor tops the list.
    @Test func filmstripRulesPartClipsButNotAHeadingFromItsScenes() {
        let video = F.clip("Video", seconds: 20)
        let song = F.clip("Song", .audio, seconds: 20, frameRate: 0)
        let snapshot = F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .oneSecond, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let rules = ClipsTabModel.rules(of: lines)
        // The two scenes' first strip rows and the song's title.
        let starts = lines.filter(\.startsEntry).map(\.id)
        #expect(starts.count == 3)
        #expect(rules[lines[0].id] == nil)
        #expect(rules[starts[0]] == nil)
        #expect(rules[starts[1]] == .above)
        #expect(rules[starts[2]] == .above)
        #expect(rules.count == 2)
    }

    /// Side by side, each row of clips sits on a shelf, except where the
    /// next video's name brings a rule of its own.
    @Test func gridRowsSitOnShelvesAndHeadingsAreRuledOff() {
        let first = F.clip("First", seconds: 20)
        let second = F.clip("Second", seconds: 20)
        let snapshot = F.snapshot([first, second], found: [
            first.id: F.coverage(cuts: [0, 10], end: 20), second.id: F.coverage(cuts: [0, 10], end: 20),
        ])
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: 300) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let byLine = ClipsTabModel.rules(of: lines)
        let rules: [ClipsTabModel.Rule?] = lines.map { byLine[$0.id] }
        // Heading, row, heading, row.
        let expected: [ClipsTabModel.Rule?] = [nil, nil, .above, .below]
        #expect(lines.count == 4)
        #expect(rules == expected)
    }

    /// Each scene's red line is the part of the uses in it, whatever order
    /// the uses come in and however they overlap: as looking through them
    /// all for each scene finds it.
    @Test func scenesFindTheirUsesAmongMany() {
        let video = F.clip("Video", seconds: 60)
        let snapshot = F.snapshot([video], found: [video.id: F.coverage(cuts: [0, 7, 7.5, 20, 33, 58], end: 60)])
        let uses = [(40.0, 41.0), (5, 8), (19, 21), (6, 7.25), (20, 20), (33, 58), (0, 1), (21, 22), (30, 33)].map {
            CMTimeRange(start: F.s($0.0), end: F.s($0.1))
        }
        for gridWidth in [CGFloat(300), nil] {
            let lines = ClipsTabModel.lines(snapshot: snapshot, used: [video.id: uses], gridWidth: gridWidth) {
                FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
            }
            let drawn = lines.flatMap { line -> [(BrowserEntry, [SecondsSpan])] in
                switch line {
                case .grid(let cells): cells.map { ($0.entry, $0.used) }
                case .strip(let entry, _, _, let used): [(entry, used)]
                default: []
                }
            }
            #expect(drawn.count == 6)
            for (entry, used) in drawn {
                let expected = entry.seconds(within: uses)
                #expect(used.count == expected.count, "scene \(entry.sceneNumber ?? 0)")
                for (a, b) in zip(used, expected) {
                    #expect(abs(a.start - b.start) < 1e-6 && abs(a.end - b.end) < 1e-6, "scene \(entry.sceneNumber ?? 0)")
                }
            }
        }
    }

    /// A row of clips side by side is drawn again for a change to a red
    /// line of its own or to the selection, which its menus follow, and not
    /// for a use elsewhere.
    @Test func aRowIsDrawnAgainOnlyForWhatItShows() {
        let video = F.clip("Video", seconds: 60)
        let snapshot = F.snapshot([video], found: [video.id: F.coverage(cuts: [0, 10, 20, 30, 40, 50], end: 60)])
        func rows(used: Double, picked: BrowserSelection<BrowserItemID> = .init()) -> [ClipsTabModel.GridRowInputs] {
            let uses = [video.id: [CMTimeRange(start: F.s(1), end: F.s(used))]]
            return ClipsTabModel.lines(snapshot: snapshot, used: uses, gridWidth: 320 + ClipsTabModel.nameIndent) {
                FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 320)
            }.compactMap { line in
                guard case .grid(let cells) = line else { return nil }
                return ClipsTabModel.GridRowInputs(cells: cells, picked: picked, listRevision: 1, keywords: [], activeTimelineID: video.id)
            }
        }
        let before = rows(used: 5), after = rows(used: 6)
        #expect(before.count == 2)
        #expect(before[0] != after[0])
        #expect(before[1] == after[1])
        var picked = BrowserSelection<BrowserItemID>()
        picked.click(snapshot.order[0])
        #expect(rows(used: 5, picked: picked)[1] != before[1])
    }

    /// The rules between clips side by side fall in the middle of the gaps,
    /// however wide each clip is, with none before the first or after the
    /// last.
    @Test func rulesFallBetweenClipsSideBySide() {
        let entry = F.snapshot([F.clip("A")]).entries[0]
        let cells = [96.0, 20, 96].map { width in
            ClipsTabModel.GridCell(
                entry: entry, layout: FilmstripLayout(duration: 20, interval: .all, cellSize: CGSize(width: width, height: 54), width: 300), used: []
            )
        }
        // The narrow one takes the least a column may.
        #expect(ClipsTabModel.rulePositions(of: cells) == [102, 102 + ClipsTabModel.minimumColumnWidth + 12])
        #expect(ClipsTabModel.rulePositions(of: Array(cells.prefix(1))).isEmpty)
        #expect(ClipsTabModel.rulePositions(of: []).isEmpty)
    }

    /// A collapsed video shows only its heading, and its scenes are left
    /// out of what the keys move through; a video listed whole has no
    /// heading to hide it under, so it shows whatever is remembered.
    @Test func aCollapsedVideoShowsOnlyItsHeading() {
        let video = F.clip("Video", seconds: 20)
        let whole = F.clip("Whole", seconds: 20)
        let song = F.clip("Song", .audio, seconds: 20, frameRate: 0)
        let snapshot = F.snapshot([video, whole, song], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:], collapsed: [video.id, whole.id]) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let kinds = lines.map { line -> String in
            switch line {
            case .group: "group"
            case .heading: "heading"
            case .credits: "credits"
            case .title: "title"
            case .strip: "strip"
            case .grid: "grid"
            case .note: "note"
            }
        }
        #expect(kinds == ["heading", "title", "strip", "title", "strip"])
        let shown = ClipsTabModel.shownOrder(snapshot, collapsed: [video.id, whole.id])
        #expect(shown == [.asset(whole.id), .asset(song.id)])
        #expect(ClipsTabModel.shownOrder(snapshot, collapsed: []) == snapshot.order)
    }

    /// With one thumbnail a clip, clips sit side by side, as many to a row
    /// as fit with a gap between them: a video's scenes under its heading,
    /// then the clips listed whole after it in rows of their own. Show in
    /// Assets tab scrolls to the row a clip is in.
    @Test func clipsOfOneThumbnailSitSideBySide() throws {
        let video = F.clip("Video", seconds: 20)
        let whole = F.clip("Whole", seconds: 20)
        let song = F.clip("Song", .audio, seconds: 20, frameRate: 0)
        let snapshot = F.snapshot([video, whole, song], found: [video.id: F.coverage(cuts: [0, 4, 8, 12, 16], end: 20)])
        let cell = CGSize(width: 96, height: 54)
        // 330 points, beside the scenes' indent, hold three 96-point clips
        // 12 apart, not four.
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: 330 + ClipsTabModel.nameIndent) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: cell, width: 330)
        }
        let rows = lines.map { line -> String in
            switch line {
            case .group: "group"
            case .heading: "heading"
            case .credits: "credits"
            case .grid(let cells): "\(cells.count)"
            default: "other"
            }
        }
        #expect(rows == ["heading", "3", "2", "2"])
        #expect(Set(lines.map(\.id)).count == lines.count)
        let fourth = snapshot.order[3]
        #expect(ClipsTabModel.lineID(of: fourth, in: lines) == lines[2].id)
        #expect(ClipsTabModel.lineID(of: .asset(song.id), in: lines) == lines[3].id)

        // Narrower than two clips: one a row.
        let narrow = ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: 150) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: cell, width: 150)
        }
        #expect(narrow.filter { if case .grid = $0 { true } else { false } }.count == 7)
    }

    @Test func aNoteFollowsOnlyScenesWithFootageMissing() {
        let whole = F.clip("Whole")
        let gappy = F.clip("Gappy")
        let snapshot = F.snapshot([whole, gappy], found: [
            whole.id: F.coverage(cuts: [0], end: 20),
            gappy.id: F.coverage(cuts: [0], end: 15, uncovered: [CMTimeRange(start: F.s(15), end: F.s(20))]),
        ])
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:]) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let notes = lines.compactMap { line -> UUID? in
            if case .note(let id, _) = line { return id }
            return nil
        }
        #expect(notes == [gappy.id])
    }

    /// Every thumbnail the same height, as wide as its footage's shape,
    /// 16:9 until that is known, and held to 3:1 either way.
    @Test func thumbnailsFollowTheFootagesShape() {
        #expect(ClipsTabModel.thumbnailSize(height: 54, ratio: nil) == CGSize(width: 96, height: 54))
        #expect(ClipsTabModel.thumbnailSize(height: 54, ratio: 4.0 / 3) == CGSize(width: 72, height: 54))
        #expect(ClipsTabModel.thumbnailSize(height: 54, ratio: 9.0 / 16) == CGSize(width: 30, height: 54))
        #expect(ClipsTabModel.thumbnailSize(height: 54, ratio: 10) == CGSize(width: 162, height: 54))
    }

    /// Clips of different shapes side by side: a row takes them until the
    /// next wouldn't fit.
    @Test func clipsOfDifferentWidthsFillEachRow() {
        let clips = (0..<4).map { F.clip("Clip \($0)") }
        let widths: [UUID: CGFloat] = [clips[0].id: 96, clips[1].id: 30, clips[2].id: 160, clips[3].id: 72]
        let snapshot = F.snapshot(clips)
        // 96 + 12 + 30 + 12 + 160 = 310 > 300: the third starts a row.
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: 300) { entry in
            FilmstripLayout(duration: entry.seconds, interval: .all, cellSize: CGSize(width: widths[entry.clip.id] ?? 96, height: 54), width: 300)
        }
        let rows = lines.compactMap { line -> [UUID]? in
            if case .grid(let cells) = line { return cells.map(\.entry.clip.id) }
            return nil
        }
        let expected = [[clips[0].id, clips[1].id], [clips[2].id, clips[3].id]]
        #expect(rows == expected)
    }

    /// A clip's title says whether the timelines use its stretch; a
    /// scene, titled by the number on its strip, says it by what of its
    /// strip is used.
    @Test func aTitleSaysWhetherTheTimelinesUseItsStretch() {
        let video = F.clip("Video")
        let whole = F.clip("Whole")
        let snapshot = F.snapshot([video, whole], scored: [video.id], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        let used = [
            video.id: [CMTimeRange(start: F.s(12), end: F.s(14))],
            whole.id: [CMTimeRange(start: F.s(1), end: F.s(2))],
        ]
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: used) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
        let scenesUsed = lines.compactMap { line -> Bool? in
            if line.startsEntry, case .strip(_, _, _, let spans) = line { return !spans.isEmpty }
            return nil
        }
        let titlesUsed = lines.compactMap { line -> Bool? in
            if case .title(_, let isUsed) = line { return isUsed }
            return nil
        }
        #expect(scenesUsed == [false, true])
        #expect(titlesUsed == [true])
    }

    // MARK: - Scenes

    private let scenes = ClipsTabFixtures.coverage(cuts: [0, 5, 10, 15], end: 20).scenes

    private func cutTimes(_ picked: [Int]) -> [Double] {
        ClipsTabModel.cutsToRemove(Set(picked.map { scenes[$0].id }), in: scenes).map(\.time.seconds)
    }

    @Test func theFirstSceneAloneHasNothingToMergeWith() {
        #expect(cutTimes([0]).isEmpty)
    }

    @Test func aLaterSceneAloneMergesWithTheOneBefore() {
        #expect(cutTimes([2]) == [10])
    }

    @Test func aRunOfScenesLosesTheCutsInsideIt() {
        #expect(cutTimes([1, 2, 3]) == [10, 15])
    }

    @Test func scenesApartLoseOnlyTheCutsAfterAPickedScene() {
        #expect(cutTimes([0, 2, 3]) == [15])
        #expect(cutTimes([0, 2]).isEmpty)
    }

    // MARK: - Picks

    @Test func aSceneOfAnAssetAlsoPickedWholeIsntDraggedTwice() {
        let video = F.clip("Video"), song = F.clip("Song", .audio, frameRate: 0)
        let snapshot = F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        let scene = snapshot.order[1]
        // The video's own entry isn't listed once it is split, but a pick
        // can still name it (a drag of the heading's whole clip).
        let pieces = ClipsTabModel.dragPieces(for: [.asset(song.id), scene, .asset(video.id)], snapshot: snapshot)
        #expect(pieces.map(\.assetID) == [song.id])
        let scenesOnly = ClipsTabModel.dragPieces(for: [scene, .asset(song.id)], snapshot: snapshot)
        #expect(scenesOnly.map(\.assetID) == [video.id, song.id])
        #expect(scenesOnly[0].start.seconds == 10)
    }

    @Test func addingFromAClipWithARangeAddsTheRange() throws {
        let video = F.clip("Video")
        let snapshot = F.snapshot([video])
        var picked = BrowserSelection<BrowserItemID>()
        picked.setRange(of: .asset(video.id), from: 2, to: 6, duration: 20)
        let pieces = ClipsTabModel.piecesToAdd(from: .asset(video.id), snapshot: snapshot, picked: picked)
        let piece = try #require(pieces.first)
        #expect(pieces.count == 1)
        #expect(piece.start.seconds == 2)
        #expect(piece.end.seconds == 6)
    }

    @Test func addingFromAClipWithoutARangeAddsWhatIsSelected() {
        let a = F.clip("A"), b = F.clip("B"), c = F.clip("C")
        let snapshot = F.snapshot([a, b, c])
        var picked = BrowserSelection<BrowserItemID>()
        picked.commandClick(.asset(c.id))
        picked.commandClick(.asset(a.id))
        #expect(ClipsTabModel.piecesToAdd(from: .asset(c.id), snapshot: snapshot, picked: picked).map(\.assetID) == [a.id, c.id])
        #expect(ClipsTabModel.piecesToAdd(from: .asset(b.id), snapshot: snapshot, picked: picked).map(\.assetID) == [b.id])
    }

    @Test func onlyAssetsWithEveryClipPickedArePickedWhole() {
        let video = F.clip("Video"), song = F.clip("Song", .audio, frameRate: 0), other = F.clip("Other")
        let snapshot = F.snapshot([video, song, other], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
        var picked = BrowserSelection<BrowserItemID>()
        picked.selectAll(in: Array(snapshot.order.prefix(3)))
        #expect(ClipsTabModel.wholeAssetsPicked(snapshot: snapshot, picked: picked) == [video.id, song.id])
        picked.commandClick(snapshot.order[0])
        #expect(ClipsTabModel.wholeAssetsPicked(snapshot: snapshot, picked: picked) == [song.id])
        picked.setRange(of: .asset(song.id), from: 1, to: 2, duration: 20)
        #expect(ClipsTabModel.wholeAssetsPicked(snapshot: snapshot, picked: picked).isEmpty)
    }

    @Test func theSplitterShowsFromTheFirstPickToTheEndOfTheLastOfItsVideo() throws {
        let video = F.clip("Video"), song = F.clip("Song", .audio, frameRate: 0)
        let snapshot = F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 5, 10, 15], end: 20)])
        let ids = [snapshot.order[1], .asset(song.id), snapshot.order[2]]
        let focus = try #require(ClipsTabModel.splitterFocus(for: ids, snapshot: snapshot))
        #expect(focus.assetID == video.id)
        #expect(focus.start.seconds == 5)
        #expect(focus.end.seconds == 15)
        #expect(ClipsTabModel.sceneIDs(ids, of: video.id).count == 2)
        #expect(ClipsTabModel.splitterFocus(for: [.asset(song.id)], snapshot: snapshot) == nil)
    }

    // MARK: - Text

    @Test func theClockShowsHoursFromAnHourOn() {
        #expect(ClipsTabModel.clock(75.5) == "1:15.50")
        #expect(ClipsTabModel.clock(4500) == "1:15:00.00")
    }

    @Test func soundWithoutAFrameRateCountsThirtyFramesASecond() {
        let song = BrowserEntry(id: .asset(UUID()), clip: F.clip("Song", .audio, frameRate: 0), start: .zero, duration: F.s(20))
        #expect(song.frameSeconds == 1.0 / 30)
        #expect(song.snapped(1.234) == 1.234)
    }

    // MARK: - Memo

    @MainActor @Test func aMemoWorksItsValueOutOnlyWhenItsKeyChanges() {
        let memo = Memo<Int, String>()
        var made = 0
        let make = { made += 1; return "value \(made)" }
        #expect(memo.value(for: 1, make: make) == "value 1")
        #expect(memo.value(for: 1, make: make) == "value 1")
        #expect(memo.revision == 1)
        #expect(memo.value(for: 2, make: make) == "value 2")
        #expect(memo.revision == 2)
        #expect(memo.latest == "value 2")
        #expect(made == 2)
    }

    // MARK: - Remembered ranges

    @Test func rangesOfClipsGoneForGoodAreForgotten() {
        let video = F.clip("Video"), pending = F.clip("Pending"), gone = UUID()
        let snapshot = F.snapshot([video, pending], found: [video.id: F.coverage(cuts: [0, 5], end: 20)])
        let kept = BrowserItemID.scene(asset: video.id, scene: "3000/600")
        let merged = BrowserItemID.scene(asset: video.id, scene: "1800/600")
        let waiting = BrowserItemID.scene(asset: pending.id, scene: "600/600")
        var picked = BrowserSelection<BrowserItemID>()
        picked.remember([
            kept: SecondsSpan(start: 1, end: 30),
            merged: SecondsSpan(start: 1, end: 2),
            waiting: SecondsSpan(start: 1, end: 2),
            .asset(gone): SecondsSpan(start: 1, end: 2),
        ])
        ClipsTabModel.keepRanges(&picked, snapshot: snapshot)
        let spans = picked.rangeSpans
        #expect(spans.count == 2)
        // Held to the scene's 15 seconds.
        #expect(spans[kept] == SecondsSpan(start: 1, end: 15))
        // Its video's scenes aren't found yet: kept for when they are.
        #expect(spans[waiting] == SecondsSpan(start: 1, end: 2))
    }
}
