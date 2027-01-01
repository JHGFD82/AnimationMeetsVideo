import CoreGraphics
import Foundation

/// Where every line of the Assets tab is down the list, drawn or not: the
/// lines drawn are only those in view, and the list is as tall as all of
/// them. SwiftUI's own lazy stack guesses the height of what it hasn't
/// drawn from what it has, and a list of names, filmstrips and rows of
/// clips came out thousands of points off: its scroll bar jumped about, and
/// dragged to the bottom it showed nothing.
struct ClipsTabLayout {
    typealias Line = ClipsTabModel.Line
    typealias LineID = ClipsTabModel.LineID

    /// Lines as tall as one another.
    enum Kind: Hashable {
        case group(isRuled: Bool, isOutermost: Bool)
        case heading, credits, title
        case strip(height: CGFloat, startsEntry: Bool)
        /// Clips side by side, all titled or all with their number on them.
        case grid(height: CGFloat, isTitled: Bool)
        /// Wraps to the list's width.
        case note(width: Int)

        init(_ line: Line, rule: ClipsTabModel.Rule?, width: CGFloat) {
            self = switch line {
            case .group(let group): .group(isRuled: rule != nil, isOutermost: group.isOutermost)
            case .heading: .heading
            case .credits: .credits
            case .title: .title
            case .strip(_, let layout, _, _): .strip(height: layout.cellSize.height, startsEntry: line.startsEntry)
            case .grid(let cells):
                .grid(height: cells.map(\.layout.cellSize.height).max() ?? 0, isTitled: cells.contains { $0.entry.sceneNumber == nil })
            case .note: .note(width: Int(width))
            }
        }

        /// About how tall one is, until one has been drawn.
        var guess: CGFloat {
            switch self {
            case .group: 34
            case .heading, .credits: 32
            case .title: 26
            case .strip(let height, let startsEntry): height + FilmstripLayout.rowSpacing + (startsEntry ? Design.Space.step : 0)
            case .grid(let height, let isTitled): height + ClipsTabModel.gridSpacing + (isTitled ? 18 : 0)
            case .note: 28
            }
        }
    }

    private(set) var lines: [Line] = []
    private(set) var kinds: [Kind] = []
    private(set) var rules: [LineID: ClipsTabModel.Rule] = [:]
    /// How far down each line starts, and last where the list ends.
    private(set) var tops: [CGFloat] = [0]
    /// For each line, the one naming what it is under, if any: itself for a
    /// name (`ClipsTabModel.sections`).
    private(set) var labels: [Int?] = []
    private(set) var index: [LineID: Int] = [:]

    init() {}

    init(lines: [Line], width: CGFloat, height: (LineID, Kind) -> CGFloat) {
        self.lines = lines
        let rules = ClipsTabModel.rules(of: lines)
        self.rules = rules
        kinds = lines.map { Kind($0, rule: rules[$0.id], width: width) }
        index = Dictionary(lines.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var label: Int?
        for (place, line) in lines.enumerated() {
            if line.isLabel { label = place } else if line.isGroup { label = nil }
            labels.append(label)
        }
        place(height)
    }

    /// Puts the lines where `height` now has them.
    mutating func place(_ height: (LineID, Kind) -> CGFloat) {
        tops = [0]
        tops.reserveCapacity(lines.count + 1)
        for (line, kind) in zip(lines, kinds) { tops.append(tops[tops.count - 1] + height(line.id, kind)) }
    }

    /// How tall the lines are together.
    var height: CGFloat { tops[tops.count - 1] }

    func height(at place: Int) -> CGFloat { tops[place + 1] - tops[place] }

    func frame(of id: LineID) -> CGRect? {
        index[id].map { CGRect(x: 0, y: tops[$0], width: 0, height: height(at: $0)) }
    }

    /// How far the name at `place` can go down with the view: to the end of
    /// what is under it, where the next pushes it off.
    func travel(ofLabelAt place: Int) -> CGFloat {
        let end = labels[place...].firstIndex { $0 != place } ?? lines.count
        return max(0, tops[end] - tops[place + 1])
    }

    /// The lines drawn for the stretch from `top` to `bottom`, in order, with
    /// the name over the first of them wherever it is.
    func drawn(from top: CGFloat, to bottom: CGFloat) -> [Int] {
        guard !lines.isEmpty, bottom > top else { return [] }
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high) / 2
            if tops[middle + 1] > top { high = middle } else { low = middle + 1 }
        }
        var drawn = Array(lines.indices[low...].prefix { tops[$0] < bottom })
        if drawn.isEmpty { drawn = [low] }
        if let label = labels[drawn[0]], label < drawn[0] { drawn.insert(label, at: 0) }
        return drawn
    }
}
