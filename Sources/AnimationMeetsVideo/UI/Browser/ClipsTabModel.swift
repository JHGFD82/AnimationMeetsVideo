import CoreGraphics
import CoreMedia
import Foundation

/// What the Assets tab lists and works out from the project, apart from the
/// view: the entries, the lines they are drawn as, and what a pick of them
/// means for adding, dragging, merging and removing. Each is a function of
/// what it is given, so the tab can keep it until that changes (`Memo`) and
/// tests can call it. See docs/browser.md.
enum ClipsTabModel {
    /// Everything listed, worked out once for each change to what it comes
    /// from and handed to what needs it, since scenes are costly to find.
    struct Snapshot {
        /// The assets in the order chosen (`BrowserSort`). One the filter
        /// hides stays while openings or endings are listed by it.
        var clips: [MediaClip] = []
        var entries: [BrowserEntry] = []
        var order: [BrowserItemID] = []
        var byID: [BrowserItemID: BrowserEntry] = [:]
        /// Each asset's clips, in source order: the asset alone, or all its
        /// scenes, those of its openings and endings included.
        var entriesByAsset: [UUID: [BrowserEntry]] = [:]
        /// Each asset's clips drawn under its own name: all of them but
        /// its openings' and endings', or those the filter lets through
        /// (`filtered`).
        var listed: [UUID: [BrowserEntry]] = [:]
        /// Only for videos whose scenes are found.
        var coverage: [UUID: SceneCoverage] = [:]
        /// Whether the lines group the clips under their series and
        /// season (`seriesGroups`): when sorted by series.
        var groupsBySeries = false

        /// Openings listed before a clip, and endings after it.
        var creditsBefore: [UUID: [CreditsBlock]] = [:]
        var creditsAfter: [UUID: [CreditsBlock]] = [:]
        /// The sequence each scene listed under one is in.
        var creditsOf: [BrowserItemID: UUID] = [:]
        /// Sequences listed under their series' Openings or Endings,
        /// beside its seasons rather than in with their episodes, and
        /// which: all of a series', once the files are grouped by series.
        var seriesCredits: [UUID: CreditsKind] = [:]

        /// The headings each clip is listed under, the nearest first, and
        /// all that is listed under each (`ClipsTabModel.index`).
        var headingsOver: [BrowserItemID: [LineID]] = [:]
        var itemsUnder: [LineID: [BrowserItemID]] = [:]

        func scenes(of assetID: UUID) -> [SceneRange] { coverage[assetID]?.scenes ?? [] }
    }

    /// What a snapshot is worked out from. Scenes come from each asset, the
    /// project's sensitivity and the change scores (as `SceneCoverageCache`
    /// remembers them), so these decide when it is worked out again.
    /// Comparing them is cheap when nothing changed: arrays that share
    /// storage compare equal without being read.
    struct SnapshotKey: Equatable {
        var clips: [MediaClip]
        var sort: BrowserSort
        var defaultSensitivity: Double
        var tracks: [UUID: ChangeScoreTrack]
        /// Files showing their openings and endings among their scenes.
        var showingCredits: Set<UUID> = []
    }

    /// What the red lines under the strips are worked out from: the media
    /// (an effect's input reads its length) and the timelines.
    struct UsedKey: Equatable {
        var clips: [MediaClip]
        var timelines: [Timeline]
    }

    /// What the lines are worked out from, beyond the snapshot and the used
    /// ranges, which count as changed whenever their memos work them out again.
    struct LinesKey: Equatable {
        var snapshotRevision: Int
        var usedRevision: Int
        var width: CGFloat
        var interval: ThumbnailInterval
        var thumbnailSize: ThumbnailSize
        /// The headings closed over what is under them.
        var collapsed: CollapsedHeadings
        /// Which footage shapes were known (`FootageAspects.revision`).
        var aspectsRevision = 0
    }

    enum LineID: Hashable {
        /// A series' or season's heading, by `GroupHeading.key`.
        case group(String)
        case heading(UUID)
        /// An opening's or ending's heading, by its sequence and the file
        /// its footage is from.
        case credits(UUID, source: UUID)
        case title(BrowserItemID)
        case strip(BrowserItemID, row: Int, rowCount: Int)
        /// A row of clips side by side, by its first clip.
        case grid(BrowserItemID)
        case note(UUID)
    }

    /// One clip in a row of clips side by side: its title over its single
    /// thumbnail.
    struct GridCell: Equatable {
        var entry: BrowserEntry
        var layout: FilmstripLayout
        var used: [SecondsSpan]
        var isUsed: Bool { !used.isEmpty }
        /// The room it takes across: its thumbnail, or for one narrower
        /// than `minimumColumnWidth` (footage shot upright), that, so its
        /// name and duration still read beside a thin picture.
        var columnWidth: CGFloat { max(layout.cellSize.width, ClipsTabModel.minimumColumnWidth) }
    }

    /// What a row of clips side by side is drawn from, beyond objects that
    /// stay the same: it is drawn again only when one of these changes.
    /// The selection is compared whole, since each clip's menu and what
    /// VoiceOver says of it follow all that is picked; so is what is listed
    /// (by its revision), which the menus read.
    struct GridRowInputs: Equatable {
        var cells: [GridCell]
        var picked: BrowserSelection<BrowserItemID>
        var listRevision: Int
        /// The project's keyword list, which the menus offer.
        var keywords: [String]
        /// Where Add to Timeline adds.
        var activeTimelineID: UUID
        /// The assets whose name or info is being edited, and the clip a
        /// keyword is being dragged over.
        var renaming: UUID?
        var editingInfo: UUID?
        var keywordTarget: BrowserItemID?
    }

    /// A heading over the files of one series, or of one season of it, or
    /// over the series' openings or its endings, once the files are grouped
    /// by series.
    struct GroupHeading: Equatable {
        enum Level: Equatable { case series, season, credits(CreditsKind), freezeFrames }
        /// Its line's ID: the series' key, and the season's number.
        var key: String
        /// The series' name, "Not in a Series", "S01" or "Openings".
        var title: String
        var level: Level
        /// The files under it, in browser order; none for credits, which
        /// belong to no one file.
        var assetIDs: [UUID]
        /// The openings or endings under it.
        var credits: [CreditsBlock] = []

        /// Whether it stands at the list's edge, under no other: a series'
        /// name, or Freeze Frames.
        var isOutermost: Bool { level == .series || level == .freezeFrames }
    }

    /// The least room across a clip side by side takes (`GridCell.columnWidth`).
    static let minimumColumnWidth: CGFloat = 56

    /// One line of the list: a video's name over its scenes, a clip's
    /// title, one row of its filmstrip, a row of clips side by side (with
    /// one thumbnail a clip), or a note under a video's scenes. Every line
    /// has an ID of its own, so a recycled line never shows another clip's
    /// title or pictures.
    enum Line: Identifiable, Equatable {
        case group(GroupHeading)
        case heading(MediaClip, sceneCount: Int)
        case credits(CreditsBlock)
        case title(BrowserEntry, isUsed: Bool)
        case strip(BrowserEntry, FilmstripLayout, row: Int, used: [SecondsSpan])
        case grid([GridCell])
        case note(UUID, String)

        var id: LineID {
            switch self {
            case .group(let group): .group(group.key)
            case .heading(let clip, _): .heading(clip.id)
            case .credits(let block): .credits(block.sequence.id, source: block.source.id)
            case .title(let entry, _): Self.titleID(of: entry.id)
            case .strip(let entry, let layout, let row, _): .strip(entry.id, row: row, rowCount: layout.rowCount)
            // Never empty.
            case .grid(let cells): .grid(cells.first?.entry.id ?? .asset(UUID()))
            case .note(let assetID, _): .note(assetID)
            }
        }

        static func titleID(of item: BrowserItemID) -> LineID { .title(item) }

        /// A video's name over its scenes, or a series' or season's
        /// heading: what a rule over the next clip would part from it.
        var isHeading: Bool {
            switch self {
            case .heading, .group, .credits: true
            default: false
            }
        }

        var isGroup: Bool {
            if case .group = self { return true }
            return false
        }

        /// Whether the line names what is under it, up to the next that
        /// does: a video's or an opening's name over its scenes, or a whole
        /// clip's over its filmstrip. It stays at the top of the list while
        /// that shows.
        var isLabel: Bool {
            switch self {
            case .heading, .credits, .title: true
            default: false
            }
        }

        /// Openings or Endings: when it is closed, a file after it isn't
        /// under it.
        var isCreditsGroup: Bool {
            if case .group(let group) = self, case .credits = group.level { return true }
            return false
        }

        /// Whether the line is where an entry starts: its title, or for a
        /// scene, which has no title line, its strip's first row, under
        /// the scene's number.
        var startsEntry: Bool {
            switch self {
            case .title: true
            case .strip(let entry, _, let row, _): row == 0 && entry.sceneNumber != nil
            default: false
            }
        }

        /// Whether the line shows `item`'s title: for a scene, its number
        /// on its strip's first row.
        func showsTitle(of item: BrowserItemID) -> Bool {
            switch self {
            case .title(let entry, _): entry.id == item
            case .strip(let entry, _, _, _): startsEntry && entry.id == item
            case .grid(let cells): cells.contains { $0.entry.id == item }
            default: false
            }
        }
    }

    /// Lines kept together: a file's name or an opening's, and what is
    /// listed under it. A line under no such name is in one without.
    struct Section: Identifiable, Equatable {
        struct ID: Hashable {
            var first: LineID
        }

        var label: Line?
        var lines: [Line] = []

        var id: ID { ID(first: (label ?? lines.first)?.id ?? .title(.asset(UUID()))) }
    }

    /// `lines` in their sections. A series' or season's heading ends the
    /// one before, and stands in none.
    static func sections(of lines: [Line]) -> [Section] {
        var sections: [Section] = []
        for line in lines {
            if line.isLabel {
                sections.append(Section(label: line))
            } else if line.isGroup || sections.isEmpty {
                sections.append(Section(lines: [line]))
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        return sections
    }

    /// The line showing `item`'s title, to scroll to: its title line, or
    /// the row of clips it sits in.
    static func lineID(of item: BrowserItemID, in lines: [Line]) -> LineID? {
        lines.first { $0.showsTitle(of: item) }?.id
    }

    /// The line drawing `seconds` into `item`: its filmstrip's row there,
    /// or its row of clips side by side. Nil when it isn't shown.
    static func lineID(of item: BrowserItemID, at seconds: Double, in lines: [Line]) -> LineID? {
        lines.first { line in
            switch line {
            case .strip(let entry, let layout, let row, _): entry.id == item && layout.position(atSeconds: seconds).row == row
            case .grid(let cells): cells.contains { $0.entry.id == item }
            case .group, .heading, .credits, .title, .note: false
            }
        }?.id
    }

    /// What play goes through from `item`: its file's scenes, or only its
    /// opening's or ending's when it is listed under one.
    private static func played(with item: BrowserItemID, snapshot: Snapshot) -> [BrowserEntry]? {
        guard let entries = snapshot.entriesByAsset[item.assetID] else { return nil }
        return snapshot.creditsOf[item].map { sequence in entries.filter { snapshot.creditsOf[$0.id] == sequence } } ?? entries
    }

    /// The scenes after `item` in its file, in order; none for a clip
    /// shown whole, or the last.
    static func entries(after item: BrowserItemID?, snapshot: Snapshot) -> [BrowserEntry] {
        guard let item, let entries = played(with: item, snapshot: snapshot),
              let index = entries.firstIndex(where: { $0.id == item })
        else { return [] }
        return Array(entries[(index + 1)...])
    }

    /// The scenes before `item` in its file, in order, for playing back
    /// through.
    static func entries(before item: BrowserItemID?, snapshot: Snapshot) -> [BrowserEntry] {
        guard let item, let entries = played(with: item, snapshot: snapshot),
              let index = entries.firstIndex(where: { $0.id == item })
        else { return [] }
        return Array(entries[..<index])
    }

    /// Space between clips side by side, across and down.
    static let gridSpacing: CGFloat = 12

    /// Where the rules between `cells` go, from the row's leading edge: in
    /// the middle of each gap.
    static func rulePositions(of cells: [GridCell]) -> [CGFloat] {
        var x: CGFloat = 0
        return cells.dropLast().map { cell in
            x += cell.columnWidth + gridSpacing
            return x - gridSpacing / 2
        }
    }

    /// A thumbnail `height` tall and as wide as `ratio` (width over
    /// height) makes it, in whole points: 16:9 without one. A very wide or
    /// very tall shape is held to 3:1 either way, so a thumbnail stays
    /// something one can see and click.
    static func thumbnailSize(height: CGFloat, ratio: CGFloat?) -> CGSize {
        let shape = (ratio ?? 16.0 / 9).clamped(between: 1.0 / 3, and: 3)
        return CGSize(width: (height * shape).rounded(), height: height)
    }

    /// Which edge of a line carries a rule (`browserShelf`).
    enum Rule: Equatable { case above, below }

    /// The rules between the list's lines, by line: each row of clips side
    /// by side sits on a shelf; a video's name has one over it, parting its
    /// scenes from what comes before; and in filmstrips, a rule parts one
    /// clip from the next. Never one between a video's name and its first
    /// scene, which belong together, nor two on the same seam, nor one
    /// over the first line, which the well's own shading tops.
    static func rules(of lines: [Line]) -> [LineID: Rule] {
        var rules: [LineID: Rule] = [:]
        for (index, line) in lines.enumerated() {
            let previous = index > 0 ? lines[index - 1] : nil
            let next = index + 1 < lines.count ? lines[index + 1] : nil
            switch line {
            case .group(let group):
                // What starts under its series' heading has no rule, nor
                // one closed season after another; its openings and its
                // endings are always parted from its seasons.
                guard let previous else { break }
                if case .group(let over) = previous, !group.isOutermost, over.isOutermost || over.level == group.level { break }
                rules[line.id] = .above
            case .credits:
                if let previous, !previous.isGroup { rules[line.id] = .above }
            case .heading:
                if let previous, !previous.isGroup || previous.isCreditsGroup { rules[line.id] = .above }
            case .title, .strip:
                if line.startsEntry, let previous, !previous.isHeading || previous.isCreditsGroup { rules[line.id] = .above }
            case .grid:
                if next?.isHeading != true { rules[line.id] = .below }
            case .note:
                break
            }
        }
        return rules
    }

    // MARK: - Entries

    /// Every asset as one clip, or as its scenes when it is a video whose
    /// scenes are found (`coverage` gives them, given the asset's scores),
    /// with openings and endings listed once each (`placeCredits`) but for
    /// the files in `showingCredits`, which list theirs too.
    static func makeSnapshot(
        clips: [MediaClip], sort: BrowserSort, tracks: [UUID: ChangeScoreTrack], showingCredits: Set<UUID> = [],
        coverage: (MediaClip, ChangeScoreTrack) -> SceneCoverage?
    ) -> Snapshot {
        var snapshot = Snapshot()
        let ordered = sort.ordered(clips), media = ordered.filter { !$0.isFreezeFrame }
        // Apart from what they were made from, after it all.
        snapshot.clips = groupedBySeries(media) + ordered.filter(\.isFreezeFrame)
        snapshot.groupsBySeries = media.contains { $0.info.series != nil }
        for clip in snapshot.clips {
            guard clip.kind == .video, !clip.skipsSceneDetection, let track = tracks[clip.id],
                  let found = coverage(clip, track)
            else {
                snapshot.entries.append(BrowserEntry(id: .asset(clip.id), clip: clip, start: .zero, duration: clip.sourceEnd))
                continue
            }
            snapshot.coverage[clip.id] = found
            snapshot.entries += sceneEntries(of: clip, scenes: found.scenes)
        }
        snapshot.order = snapshot.entries.map(\.id)
        snapshot.byID = Dictionary(snapshot.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        snapshot.entriesByAsset = Dictionary(grouping: snapshot.entries, by: \.clip.id)
        snapshot.listed = snapshot.entriesByAsset
        placeCredits(in: &snapshot, project: clips, showing: showingCredits)
        index(&snapshot)
        return snapshot
    }

    /// What the project's timelines use of each asset, for the red line.
    static func usedRanges(of clips: [MediaClip], in project: EditingProject) -> [UUID: [CMTimeRange]] {
        Dictionary(clips.map { ($0.id, project.usedRanges(ofMedia: $0.id)) }, uniquingKeysWith: { a, _ in a })
    }

    /// The lines for `snapshot`. A video in `collapsed` that is listed by
    /// its scenes shows only its heading; one listed whole has no heading
    /// to hide it under, so it shows as ever. A closed series shows only
    /// its name, and a closed season only its.
    ///
    /// Given `gridWidth`, the room across the list, clips of one thumbnail each sit
    /// side by side, `gridSpacing` apart, as many to a row as fit: a
    /// video's scenes under its heading, and each run of clips listed
    /// whole between headings.
    static func lines(
        snapshot: Snapshot, used: [UUID: [CMTimeRange]], collapsed: CollapsedHeadings = [], gridWidth: CGFloat? = nil,
        layoutProvider layout: (BrowserEntry) -> FilmstripLayout
    ) -> [Line] {
        var lines: [Line] = []
        // Clips side by side waiting to be cut into rows.
        var run: [GridCell] = []
        // Each clip is as wide as its footage's shape, so a row takes clips
        // until the next wouldn't fit, and never none.
        func endRun() {
            guard let gridWidth = run.first.map({ (gridWidth ?? 0) - pictureIndent(of: $0.entry, inGrid: true, snapshot: snapshot) }) else { return }
            var row: [GridCell] = []
            var taken: CGFloat = 0
            for cell in run {
                let width = cell.columnWidth
                if !row.isEmpty, taken + gridSpacing + width > gridWidth + 0.5 {
                    lines.append(.grid(row))
                    row = []
                    taken = 0
                }
                taken += (row.isEmpty ? 0 : gridSpacing) + width
                row.append(cell)
            }
            if !row.isEmpty { lines.append(.grid(row)) }
            run = []
        }
        let groups = groupHeadings(of: snapshot.clips)
        func add(_ entries: [BrowserEntry], of clip: MediaClip) {
            // In order and joined once, for every scene to look through.
            let usedOfClip = FilmstripLayout.joined((used[clip.id] ?? []).map { SecondsSpan(start: $0.start.seconds, end: $0.end.seconds) })
            for entry in entries {
                let usedHere = entry.seconds(withinJoined: usedOfClip)
                if gridWidth != nil {
                    run.append(GridCell(entry: entry, layout: layout(entry), used: usedHere))
                    continue
                }
                // A scene's number sits on its strip instead of a title.
                if entry.sceneNumber == nil {
                    lines.append(.title(entry, isUsed: !usedHere.isEmpty))
                }
                let layout = layout(entry)
                for row in 0..<layout.rowCount {
                    lines.append(.strip(entry, layout, row: row, used: usedHere))
                }
            }
        }
        func add(_ blocks: [CreditsBlock]) {
            guard let first = blocks.first else { return }
            if let kind = snapshot.seriesCredits[first.sequence.id] {
                endRun()
                let heading = GroupHeading(
                    key: creditsKey(kind, series: groupKeys(of: first.source).series), title: "\(kind.name)s", level: .credits(kind),
                    assetIDs: [], credits: blocks
                )
                lines.append(.group(heading))
                if collapsed.groups.contains(heading.key) { return }
            }
            for block in blocks {
                endRun()
                lines.append(.credits(block))
                if collapsed.ids.contains(block.sequence.id) { continue }
                add(block.entries, of: block.source)
                endRun()
            }
        }
        for clip in snapshot.clips {
            let keys = snapshot.groupsBySeries || clip.isFreezeFrame ? groupKeys(of: clip) : nil
            let headings = groups[clip.id] ?? []
            if !headings.isEmpty {
                endRun()
                lines += headings.filter(\.isOutermost).map(Line.group)
            }
            if let keys, collapsed.groups.contains(keys.series) { continue }
            // Openings go over the series' seasons and endings under them.
            add(snapshot.creditsBefore[clip.id] ?? [])
            defer { add(snapshot.creditsAfter[clip.id] ?? []) }
            // A season with none of its files let through has no heading.
            lines += headings.filter { $0.level == .season && $0.assetIDs.contains { snapshot.listed[$0] != nil } }.map(Line.group)
            if let season = keys?.season, collapsed.groups.contains(season) { continue }
            // Here only for the credits by it, the filter hiding the rest.
            guard let entries = snapshot.listed[clip.id] else { continue }
            if let coverage = snapshot.coverage[clip.id] {
                endRun()
                lines.append(.heading(clip, sceneCount: coverage.scenes.count))
                if collapsed.ids.contains(clip.id) { continue }
            }
            add(entries, of: clip)
            if snapshot.coverage[clip.id] != nil { endRun() }
            if let coverage = snapshot.coverage[clip.id], let note = coverageNote(coverage, replaced: clip.wasReplaced) {
                lines.append(.note(clip.id, note))
            }
        }
        endRun()
        return lines
    }

    /// How far each level of the headings sits in from the one over it.
    static let levelIndent: CGFloat = 14

    /// From a heading's triangle to its name, clear of the box set around
    /// the name while it is selected.
    static let chevronGap = FileNameBox.inset.width + Design.Space.tight
    /// How far in a heading's name is, past its triangle: where what is
    /// under it lines up.
    static let nameIndent = DisclosureChevron.side + chevronGap

    /// How far in from the list's edge `line` is shown: a heading by its
    /// depth, and pictures in line with the name they are under.
    static func indent(of line: Line, snapshot: Snapshot) -> CGFloat {
        switch line {
        case .group, .heading, .title, .credits: CGFloat(depth(of: line, snapshot: snapshot)) * levelIndent
        case .strip(let entry, _, _, _): pictureIndent(of: entry, inGrid: false, snapshot: snapshot)
        case .grid(let cells): cells.first.map { pictureIndent(of: $0.entry, inGrid: true, snapshot: snapshot) } ?? 0
        case .note(let id, _):
            snapshot.entriesByAsset[id]?.first.map { CGFloat(depth(of: $0.clip, snapshot: snapshot)) * levelIndent + nameIndent } ?? 0
        }
    }

    /// How far in the pictures of `entry` are: in line with the name of its
    /// video, or of its opening or ending. A file listed whole has its own
    /// title over its strip; side by side (`inGrid`), titles are part of
    /// the cells, so those line up with the season's name or the series'.
    static func pictureIndent(of entry: BrowserEntry, inGrid: Bool, snapshot: Snapshot) -> CGFloat {
        if let sequence = snapshot.creditsOf[entry.id] {
            return CGFloat(creditsDepth(sequence, snapshot: snapshot)) * levelIndent + nameIndent
        }
        let depth = depth(of: entry.clip, snapshot: snapshot)
        if snapshot.coverage[entry.clip.id] != nil { return CGFloat(depth) * levelIndent + nameIndent }
        return inGrid && depth > 0 ? CGFloat(depth - 1) * levelIndent + nameIndent : CGFloat(depth) * levelIndent
    }

    /// How many headings deep `line` is shown: a series at the list's edge,
    /// its seasons, openings and endings in from it, and the files and
    /// credits under those in again. Pictures go by the heading they are
    /// under (`pictureIndent`), so they have none.
    static func depth(of line: Line, snapshot: Snapshot) -> Int {
        switch line {
        case .group(let group): group.isOutermost ? 0 : 1
        case .heading(let clip, _): depth(of: clip, snapshot: snapshot)
        case .title(let entry, _): depth(of: entry.clip, snapshot: snapshot)
        case .credits(let block): creditsDepth(block.sequence.id, snapshot: snapshot)
        case .strip, .grid, .note: 0
        }
    }

    private static func depth(of clip: MediaClip, snapshot: Snapshot) -> Int {
        if clip.isFreezeFrame { return 1 }
        guard snapshot.groupsBySeries else { return 0 }
        return isUnderSeason(clip, snapshot: snapshot) ? 2 : 1
    }

    private static func creditsDepth(_ sequence: UUID, snapshot: Snapshot) -> Int {
        guard snapshot.groupsBySeries else { return 0 }
        return snapshot.seriesCredits[sequence] == nil ? 1 : 2
    }

    /// `clips`, in the order chosen, with every file of a series brought
    /// together: the series first, by name, each file of one in season,
    /// episode and place in the order (`MediaInfo.precedes`), ties kept
    /// in the order chosen; then the files in no series, in the order
    /// chosen. Unchanged while no file is in a series.
    static func groupedBySeries(_ clips: [MediaClip]) -> [MediaClip] {
        guard clips.contains(where: { $0.info.series != nil }) else { return clips }
        let rank = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ($0.element.id, $0.offset) })
        let inSeries = clips.filter { $0.info.series != nil }.sorted { a, b in
            MediaInfo.precedes(a.info, b.info) ?? ((rank[a.id] ?? 0) < (rank[b.id] ?? 0))
        }
        return inSeries + clips.filter { $0.info.series == nil }
    }

    /// Whether `clip` is listed under its season's heading ("S01"),
    /// which says its season already.
    static func isUnderSeason(_ clip: MediaClip, snapshot: Snapshot) -> Bool {
        snapshot.groupsBySeries && !clip.isFreezeFrame && clip.info.series != nil && clip.info.season != nil
    }

    /// The headings to put before each of `clips`, in the list's order: the
    /// series' and seasons' (`seriesGroups`), and Freeze Frames before the
    /// first of those.
    static func groupHeadings(of clips: [MediaClip]) -> [UUID: [GroupHeading]] {
        var headings = seriesGroups(of: clips.filter { !$0.isFreezeFrame })
        let freezes = clips.filter(\.isFreezeFrame)
        if let first = freezes.first {
            headings[first.id] = [GroupHeading(key: freezeFramesKey, title: "Freeze Frames", level: .freezeFrames, assetIDs: freezes.map(\.id))]
        }
        return headings
    }

    /// The headings to put before each of `clips`, already in series order
    /// (`groupedBySeries`): a series' name before its first file, then
    /// "S01" before the first of each season of it. Files in no series
    /// come last, under "Not in a Series", without seasons. None at all
    /// while no file is in a series, so the list reads as it did.
    static func seriesGroups(of clips: [MediaClip]) -> [UUID: [GroupHeading]] {
        guard clips.contains(where: { $0.info.series != nil }) else { return [:] }
        // Each heading, by the file it goes before; files join the open ones.
        var placed: [(before: UUID, heading: GroupHeading)] = []
        var openSeries: Int?, openSeason: Int?
        var seriesKey: String??, season: Int??
        for clip in clips {
            let key = clip.info.series.map(MediaInfo.seriesKey)
            if seriesKey != .some(key) {
                seriesKey = .some(key)
                season = nil
                openSeason = nil
                let title = clip.info.series ?? "Not in a Series"
                placed.append((clip.id, GroupHeading(key: seriesGroupKey(key), title: title, level: .series, assetIDs: [])))
                openSeries = placed.count - 1
            }
            if let key, season != .some(clip.info.season) {
                season = .some(clip.info.season)
                if let number = clip.info.season {
                    placed.append((clip.id, GroupHeading(
                        key: seasonKey(series: key, number: number), title: MediaInfo.seasonLabel(number), level: .season, assetIDs: []
                    )))
                    openSeason = placed.count - 1
                } else {
                    openSeason = nil
                }
            }
            if let openSeries { placed[openSeries].heading.assetIDs.append(clip.id) }
            if let openSeason { placed[openSeason].heading.assetIDs.append(clip.id) }
        }
        return Dictionary(grouping: placed, by: \.before).mapValues { $0.map(\.heading) }
    }

    /// The files the info editor works on from `id`: every file with a clip
    /// selected when `id` is selected, else its own, in browser order.
    static func assetsForInfo(from id: BrowserItemID, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> [UUID] {
        var seen = Set<UUID>()
        return picked.dragged(from: id, in: snapshot.order).map(\.assetID).filter { seen.insert($0).inserted }
    }

    /// The files the info button of `assetID` opens its editor on: every
    /// file with a clip selected when one of its own is, else it alone.
    static func assetsForInfo(ofAsset assetID: UUID, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> [UUID] {
        guard let item = snapshot.entriesByAsset[assetID]?.first(where: { picked.contains($0.id) })?.id else { return [assetID] }
        return assetsForInfo(from: item, picked: picked, snapshot: snapshot)
    }

    /// `snapshot.order` without what is hidden under a closed heading.
    static func shownOrder(_ snapshot: Snapshot, collapsed: CollapsedHeadings) -> [BrowserItemID] {
        guard !collapsed.isEmpty else { return snapshot.order }
        return snapshot.order.filter { !isHidden($0, snapshot: snapshot, collapsed: collapsed) }
    }

    /// Whether `item` is hidden under a closed heading: its video's (or its
    /// opening's or ending's), its season's or its series'.
    static func isHidden(_ item: BrowserItemID, snapshot: Snapshot, collapsed: CollapsedHeadings) -> Bool {
        !collapsed.isEmpty && snapshot.headingsOver[item]?.contains(where: collapsed.contains) == true
    }

    /// What stays picked as `collapsed` changes: what is shown, and what is
    /// hidden under a closed heading only when all that is under the
    /// heading is picked, so a whole file (or series) stays picked under
    /// its name while a part of one, which nothing would show, is let go.
    static func keptWhenCollapsing(
        _ snapshot: Snapshot, collapsed: CollapsedHeadings, picked: BrowserSelection<BrowserItemID>
    ) -> [BrowserItemID] {
        // Each closed heading asked about once, however much is under it.
        var whole: [LineID: Bool] = [:]
        return snapshot.order.filter { item in
            // The outermost one closed is the one on screen.
            guard let heading = snapshot.headingsOver[item]?.last(where: collapsed.contains) else { return true }
            if let known = whole[heading] { return known }
            let isWhole = isWhollyPicked(under: heading, snapshot: snapshot, picked: picked)
            whole[heading] = isWhole
            return isWhole
        }
    }

    /// Whether all that is listed under `heading` is picked whole: what
    /// shows it as selected.
    static func isWhollyPicked(under heading: LineID, snapshot: Snapshot, picked: BrowserSelection<BrowserItemID>) -> Bool {
        guard picked.range == nil, !picked.items.isEmpty else { return false }
        guard let items = snapshot.itemsUnder[heading], !items.isEmpty else { return false }
        return items.allSatisfy(picked.contains)
    }

    /// Whether every clip listed of `assetID` is picked whole: what shows
    /// a video's name as selected, collapsed or not.
    static func isWhollyPicked(_ assetID: UUID, snapshot: Snapshot, picked: BrowserSelection<BrowserItemID>) -> Bool {
        guard picked.range == nil, let listed = snapshot.listed[assetID], !listed.isEmpty else { return false }
        return listed.allSatisfy { picked.contains($0.id) }
    }

    // MARK: - Ranges

    /// The part of the range picked that is in one clip.
    struct RangePart: Equatable {
        /// In seconds into the clip.
        var span: SecondsSpan
        var runsOn: RangeRunsOn
    }

    /// Less than any frame, for times that went through seconds.
    private static let hair = 1e-3

    /// Both ends of the range picked in seconds from `entry`'s start,
    /// before it or past its end where the range goes on into other scenes
    /// of the file; nil for a range of another file, or none.
    static func rangeSeconds(
        from entry: BrowserEntry, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> (start: Double, end: Double)? {
        guard let range = picked.range else { return nil }
        if range.item == entry.id { return (range.start, range.end) }
        guard range.item.assetID == entry.clip.id, let first = snapshot.byID[range.item] else { return nil }
        let offset = CMTimeSubtract(entry.start, first.start).seconds
        return (range.start - offset, range.end - offset)
    }

    /// The part of the range picked that is in `entry`; nil when none is.
    static func rangePart(of entry: BrowserEntry, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> RangePart? {
        guard let (start, end) = rangeSeconds(from: entry, picked: picked, snapshot: snapshot) else { return nil }
        let span = SecondsSpan(start: max(start, 0), end: min(end, entry.seconds))
        // The clip it starts in has it even with no length yet.
        guard span.end - span.start > hair || picked.range?.item == entry.id else { return nil }
        var runsOn: RangeRunsOn = []
        if start < -hair { runsOn.insert(.before) }
        if end > entry.seconds + hair { runsOn.insert(.after) }
        return RangePart(span: span, runsOn: runsOn)
    }

    /// The scenes the range picked covers any of, in order, listed or
    /// hidden: what plays from its start to its end is all in it.
    static func rangeEntries(picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> [BrowserEntry] {
        guard let range = picked.range else { return [] }
        return (snapshot.entriesByAsset[range.item.assetID] ?? []).filter { rangePart(of: $0, picked: picked, snapshot: snapshot) != nil }
    }

    /// The range picked, whole.
    static func rangePiece(picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> MediaPiece? {
        guard let range = picked.range else { return nil }
        return snapshot.byID[range.item]?.piece(from: range.start, to: range.end)
    }

    /// How far a range starting in `entry` may reach, in seconds from its
    /// start: to the end of the last scene of its file.
    static func rangeReach(from entry: BrowserEntry, snapshot: Snapshot) -> Double {
        guard let last = snapshot.entriesByAsset[entry.clip.id]?.last else { return entry.seconds }
        return max(entry.seconds, CMTimeSubtract(CMTimeAdd(last.start, last.duration), entry.start).seconds)
    }

    /// Picks from `a` to `b`, seconds from `entry`'s start in either order,
    /// which may lie in other scenes of its file. The range belongs to the
    /// scene it starts in.
    static func pickRange(
        in picked: inout BrowserSelection<BrowserItemID>, from a: Double, to b: Double, of entry: BrowserEntry, snapshot: Snapshot
    ) {
        let start = min(a, b), end = max(a, b)
        guard start < -hair || end > entry.seconds + hair, let entries = snapshot.entriesByAsset[entry.clip.id] else {
            picked.setRange(of: entry.id, from: a, to: b, duration: entry.seconds)
            return
        }
        func offset(_ other: BrowserEntry) -> Double { CMTimeSubtract(other.start, entry.start).seconds }
        let first = entries.last { offset($0) <= start + hair } ?? entries.first ?? entry
        let shift = offset(first)
        picked.setRange(of: first.id, from: start - shift, to: end - shift, duration: rangeReach(from: first, snapshot: snapshot))
    }

    // MARK: - Picks

    /// The assets the selection takes in whole, in browser order: each one
    /// with every clip of it selected (every scene, for a video split into
    /// them) and no range picked. Its openings and endings, listed apart,
    /// needn't be.
    static func wholeAssetsPicked(snapshot: Snapshot, picked: BrowserSelection<BrowserItemID>) -> [UUID] {
        guard picked.range == nil else { return [] }
        return snapshot.clips.map(\.id).filter { asset in
            let all = snapshot.entriesByAsset[asset] ?? [], own = all.filter { $0.credits == nil }
            let entries = own.isEmpty ? all : own
            return !entries.isEmpty && entries.allSatisfy { picked.contains($0.id) }
        }
    }

    /// The pieces for `ids`, in that order. A scene whose whole asset is
    /// also picked is left out, since the asset already carries it.
    static func dragPieces(for ids: [BrowserItemID], snapshot: Snapshot) -> [MediaPiece] {
        let wholeAssets = Set(ids.compactMap { id -> UUID? in
            if case .asset(let asset) = id { return asset }
            return nil
        })
        return ids.compactMap { id in
            if case .scene(let asset, _) = id, wholeAssets.contains(asset) { return nil }
            return snapshot.byID[id]?.piece()
        }
    }

    /// What Add to Timeline adds from `id`, from its menu, Return or
    /// VoiceOver: the range picked when it has any of it, else every selected clip when
    /// it is one of them, else it alone.
    static func piecesToAdd(from id: BrowserItemID, snapshot: Snapshot, picked: BrowserSelection<BrowserItemID>) -> [MediaPiece] {
        if let entry = snapshot.byID[id], rangePart(of: entry, picked: picked, snapshot: snapshot) != nil,
           let piece = rangePiece(picked: picked, snapshot: snapshot) {
            return [piece]
        }
        return dragPieces(for: picked.dragged(from: id, in: snapshot.order), snapshot: snapshot)
    }

    /// Drops the ranges `picked` remembers of clips that are gone for
    /// good, and fits the rest to the file now. An asset taken
    /// out of the project is gone, and so is a scene of a video listed by
    /// its scenes that isn't one of them (merged, or found again). A scene
    /// of a video listed whole, as while its scenes are being found, keeps
    /// its range for when they are.
    static func keepRanges(_ picked: inout BrowserSelection<BrowserItemID>, snapshot: Snapshot) {
        let assets = Set(snapshot.clips.map(\.id))
        picked.forgetRanges { item in
            guard assets.contains(item.assetID) else { return true }
            if case .scene = item { return snapshot.coverage[item.assetID] != nil && snapshot.byID[item] == nil }
            return false
        }
        picked.fitRanges { snapshot.byID[$0].map { rangeReach(from: $0, snapshot: snapshot) } }
    }

    // MARK: - Scenes

    /// What the scene splitter shows for these picks: the stretch from the
    /// first to the end of the last of them that belong to the first one's
    /// video. Nil when that isn't a video.
    static func splitterFocus(for ids: [BrowserItemID], snapshot: Snapshot) -> SceneSplitter.Focus? {
        guard let first = ids.first.flatMap({ snapshot.byID[$0] }), first.clip.kind == .video else { return nil }
        let entries = ids.compactMap { snapshot.byID[$0] }.filter { $0.clip.id == first.clip.id }
        let start = entries.map(\.start).reduce(first.start, CMTimeMinimum)
        let end = entries.map { CMTimeAdd($0.start, $0.duration) }.reduce(CMTimeAdd(first.start, first.duration), CMTimeMaximum)
        return SceneSplitter.Focus(assetID: first.clip.id, start: start, end: end)
    }

    /// The clips of `assetID` listed whose middles are in `stretches`: of a
    /// scene, itself, or its parts where an opening takes some of it, or
    /// the video, when it is all one scene.
    static func entryIDs(of assetID: UUID, in stretches: [CMTimeRange], snapshot: Snapshot) -> [BrowserItemID] {
        snapshot.order.filter { id in
            guard id.assetID == assetID, let entry = snapshot.byID[id] else { return false }
            let middle = CMTimeAdd(entry.start, CMTimeMultiplyByRatio(entry.duration, multiplier: 1, divisor: 2))
            return stretches.contains { $0.containsTime(middle) }
        }
    }

    /// The scenes of `assetID` among `ids`.
    static func sceneIDs(_ ids: [BrowserItemID], of assetID: UUID) -> [String] {
        ids.compactMap { id in
            if case .scene(let asset, let scene) = id, asset == assetID { return scene }
            return nil
        }
    }

    /// The cuts whose removal joins the picked scenes: each picked scene's
    /// start, except where it begins the run (a single scene merges back into
    /// the one before it).
    static func cutsToRemove(_ sceneIDs: Set<String>, in all: [SceneRange]) -> [SceneCut] {
        let single = sceneIDs.count == 1
        var cuts: [SceneCut] = []
        for (index, scene) in all.enumerated() where sceneIDs.contains(scene.id) && index > 0 {
            if single || sceneIDs.contains(all[index - 1].id) {
                cuts.append(SceneCut(time: scene.start, origin: scene.origin))
            }
        }
        return cuts
    }

    // MARK: - Text

    /// The clip's duration, or a time in it, as a timecode at its own frame
    /// rate (as a clock without one).
    static func timecode(_ seconds: Double, _ entry: BrowserEntry) -> String {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        return entry.clip.frameRate > 0 ? time.compactTimecode(frameRate: entry.clip.frameRate) : time.formatted
    }

    static func durationText(_ entry: BrowserEntry) -> String {
        timecode(entry.seconds, entry)
    }

    /// Says what the file the asset uses now can't play of the original's
    /// time, when it can't.
    static func coverageNote(_ coverage: SceneCoverage?, replaced: Bool) -> String? {
        guard let coverage else { return nil }
        if coverage.hasNoOverlap {
            return replaced ? "The replacement doesn't overlap the original's time, so there are no scenes." : "The file has no footage, so there are no scenes."
        }
        guard !coverage.uncovered.isEmpty else { return nil }
        let spans = coverage.uncovered.map { "\(clock($0.start.seconds))–\(clock($0.end.seconds))" }
        return "\(replaced ? "The replacement has" : "The file has") no footage for \(spans.joined(separator: ", "))."
    }

    /// "m:ss.ss", or "h:mm:ss.ss" from an hour on.
    static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds), fraction = seconds.truncatingRemainder(dividingBy: 60)
        if whole >= 3600 {
            return String(format: "%d:%02d:%05.2f", whole / 3600, whole / 60 % 60, fraction)
        }
        return String(format: "%d:%05.2f", whole / 60, fraction)
    }

    /// "120 BPM", or "92–140 BPM" when the tempo changes noticeably.
    static func tempoText(_ beats: BeatTrack) -> String {
        if let range = beats.tempoRange, range.lowerBound > 0, range.upperBound / range.lowerBound > 1.04 {
            return "\(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded())) BPM"
        }
        return "\(Int(beats.beatsPerMinute.rounded())) BPM"
    }
}

extension BrowserEntry {
    /// One frame of the clip, in seconds. Sound and anything else without a
    /// frame rate counts 30 frames a second, so a drag too short to span
    /// one still picks the whole clip and Show in Assets still
    /// rounds to it.
    var frameSeconds: Double {
        clip.frameRate > 0 ? 1 / clip.frameRate : 1.0 / 30
    }

    /// `seconds` on the nearest frame of the clip.
    func snapped(_ seconds: Double) -> Double {
        guard clip.frameRate > 0 else { return seconds }
        return min((seconds * clip.frameRate).rounded() / clip.frameRate, self.seconds)
    }
}

/// One value worked out from `Key` and kept until the key changes. Held in
/// a view's `@State` and asked from `body`, which can't set state: the
/// object stays the same from one redraw to the next, and SwiftUI doesn't
/// watch it, so keeping a value never redraws anything.
@MainActor
final class Memo<Key: Equatable, Value> {
    private var key: Key?
    /// The value last worked out, for what runs between redraws.
    private(set) var latest: Value?
    /// Goes up each time the value is worked out rather than kept, so what
    /// is worked out from it can be keyed on this instead of on the value.
    private(set) var revision = 0

    func value(for key: Key, make: () -> Value) -> Value {
        if let latest, self.key == key { return latest }
        let value = make()
        self.key = key
        latest = value
        revision += 1
        return value
    }
}
