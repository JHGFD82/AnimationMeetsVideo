import CoreGraphics
import Foundation

/// Which headings of the Assets tab are closed: videos', openings' and
/// endings' (`ids`: the asset, or the credits' sequence), and those of
/// series and seasons (`groups`, by `GroupHeading.key`).
struct CollapsedHeadings: Hashable, ExpressibleByArrayLiteral {
    var ids: Set<UUID> = []
    var groups: Set<String> = []

    /// None closed. Its own, since both of the others could be called with
    /// nothing.
    init() {}

    init(ids: Set<UUID> = [], groups: Set<String>) {
        self.ids = ids
        self.groups = groups
    }

    init(arrayLiteral elements: UUID...) { ids = Set(elements) }

    var isEmpty: Bool { ids.isEmpty && groups.isEmpty }

    /// Whether `heading` is closed; false for a line that isn't one.
    func contains(_ heading: ClipsTabModel.LineID) -> Bool {
        switch heading {
        case .group(let key): groups.contains(key)
        case .heading(let asset): ids.contains(asset)
        case .credits(let sequence, _): ids.contains(sequence)
        case .title, .strip, .grid, .note: false
        }
    }

    mutating func set(_ heading: ClipsTabModel.LineID, open: Bool) {
        switch heading {
        case .group(let key): if open { groups.remove(key) } else { groups.insert(key) }
        case .heading(let id), .credits(let id, _): if open { ids.remove(id) } else { ids.insert(id) }
        case .title, .strip, .grid, .note: break
        }
    }
}

// What the arrow keys move through in the Assets tab: the rows on screen,
// headings included. See docs/browser.md, "Keyboard and VoiceOver".
extension ClipsTabModel {
    /// Somewhere the arrow keys stop.
    enum Stop: Hashable {
        case item(BrowserItemID)
        /// A series', season's, video's, opening's or ending's heading, by
        /// its line. Stopping on one picks all that is under it, as a
        /// click on it does.
        case heading(LineID)
    }

    /// One row of stops: a heading, a clip with a filmstrip of its own, or
    /// clips side by side.
    struct StopRow: Equatable {
        var stops: [Stop]
        /// The middle of each clip side by side, across; empty for a row
        /// of one stop that takes the list's whole width.
        var centers: [CGFloat] = []

        var isGrid: Bool { !centers.isEmpty }

        var heading: LineID? {
            if case .heading(let line)? = stops.first { return line }
            return nil
        }

        /// The stop nearest `x` across; the first without one.
        func stop(nearest x: CGFloat?) -> Stop? {
            guard let x, isGrid else { return stops.first }
            return zip(stops, centers).min { abs($0.1 - x) < abs($1.1 - x) }?.0
        }
    }

    /// The rows of stops in `lines`, top to bottom.
    static func stopRows(of lines: [Line]) -> [StopRow] {
        lines.compactMap { line in
            switch line {
            case .group, .heading, .credits:
                return StopRow(stops: [.heading(line.id)])
            case .title(let entry, _):
                return StopRow(stops: [.item(entry.id)])
            case .strip(let entry, _, _, _):
                // Under a title that is a row already.
                return line.startsEntry ? StopRow(stops: [.item(entry.id)]) : nil
            case .grid(let cells):
                var x: CGFloat = 0
                let centers = cells.map { cell -> CGFloat in
                    defer { x += cell.columnWidth + gridSpacing }
                    return x + cell.columnWidth / 2
                }
                return StopRow(stops: cells.map { .item($0.entry.id) }, centers: centers)
            case .note:
                return nil
            }
        }
    }

    /// The keys of the series' and season's headings `clip` is listed
    /// under, the season's first; none while the files aren't grouped. A
    /// freeze frame's is Freeze Frames, whatever its series.
    static func groupKeys(of clip: MediaClip) -> (series: String, season: String?) {
        if clip.isFreezeFrame { return (freezeFramesKey, nil) }
        let key = clip.info.series.map(MediaInfo.seriesKey)
        let season = key.flatMap { key in clip.info.season.map { seasonKey(series: key, number: $0) } }
        return (seriesGroupKey(key), season)
    }

    static let freezeFramesKey = "freezeframes"

    static func seriesGroupKey(_ key: String?) -> String { "series:\(key ?? "")" }

    static func seasonKey(series key: String, number: Int) -> String { "season:\(key)\u{1F}\(number)" }

    /// The key of the heading over a series' openings, or its endings, given
    /// the series' own (`seriesGroupKey`).
    static func creditsKey(_ kind: CreditsKind, series key: String) -> String { "\(kind.rawValue)s:\(key)" }

    /// Every heading's key that `clip` can be listed under, by itself or by
    /// its openings and endings.
    static func allGroupKeys(of clip: MediaClip) -> [String] {
        let keys = groupKeys(of: clip)
        return [keys.series] + [keys.season].compactMap { $0 } + Set(clip.credits.map(\.kind)).map { creditsKey($0, series: keys.series) }
    }

    /// Notes what is listed under which heading (`Snapshot.headingsOver`,
    /// `itemsUnder`), once, since each heading asks at every redraw.
    static func index(_ snapshot: inout Snapshot) {
        var over: [BrowserItemID: [LineID]] = [:]
        var under: [LineID: [BrowserItemID]] = [:]
        var groups: [UUID: (series: String, season: String?)] = [:]
        for item in snapshot.order {
            var headings: [LineID] = []
            let sequence = snapshot.creditsOf[item]
            if let sequence {
                headings.append(.credits(sequence, source: item.assetID))
            } else if snapshot.coverage[item.assetID] != nil {
                headings.append(.heading(item.assetID))
            }
            if let clip = snapshot.byID[item]?.clip, snapshot.groupsBySeries || clip.isFreezeFrame {
                let keys = groups[clip.id] ?? groupKeys(of: clip)
                groups[clip.id] = keys
                if let kind = sequence.flatMap({ snapshot.seriesCredits[$0] }) {
                    headings.append(.group(creditsKey(kind, series: keys.series)))
                } else if let season = keys.season {
                    headings.append(.group(season))
                }
                headings.append(.group(keys.series))
            }
            over[item] = headings
            for heading in headings { under[heading, default: []].append(item) }
        }
        snapshot.headingsOver = over
        snapshot.itemsUnder = under
    }

    /// Every heading listed, for opening or closing them all: those of
    /// `heading`'s own level, so closing every season (and the openings and
    /// endings beside them) leaves the series.
    static func headings(like heading: LineID, snapshot: Snapshot) -> [LineID] {
        /// A series', Freeze Frames, or one under a series.
        func level(_ key: String) -> Int { key.hasPrefix("series:") ? 0 : key == freezeFramesKey ? 1 : 2 }
        var seen = Set<LineID>()
        return snapshot.order.flatMap { snapshot.headingsOver[$0] ?? [] }.filter { other in
            let isAlike = switch (heading, other) {
            case (.group(let a), .group(let b)): level(a) == level(b)
            // Videos and their openings and endings are one level.
            case (.heading, .heading), (.heading, .credits), (.credits, .heading), (.credits, .credits): true
            default: false
            }
            return isAlike && seen.insert(other).inserted
        }
    }

    /// The line to scroll to so `stop` shows. Going `down` onto a clip its
    /// filmstrip's last row, so its pictures come up with its title,
    /// unless they are more than `room` tall; its first line otherwise.
    static func lineID(of stop: Stop, goingDown down: Bool, room: CGFloat, in lines: [Line]) -> LineID? {
        switch stop {
        case .heading(let line):
            return line
        case .item(let item):
            if down {
                for line in lines {
                    guard case .strip(let entry, let layout, _, _) = line, entry.id == item else { continue }
                    guard CGFloat(layout.rowCount) * layout.rowPitch < room * 0.8 else { break }
                    return .strip(item, row: layout.rowCount - 1, rowCount: layout.rowCount)
                }
            }
            return lineID(of: item, in: lines)
        }
    }
}
