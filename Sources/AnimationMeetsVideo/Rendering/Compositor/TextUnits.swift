import CoreGraphics
import Foundation

/// Where the units a Text Animator's or Text Behavior's range counts
/// (letters, words, lines) are in a block as laid out, and the way between
/// a place in the block and an end of the range: what the range's handles
/// in the viewer (`TextRangeHandles`) and the Text Designer's chart are
/// drawn and dragged by. Places are in the block's own space, its top left
/// at the origin, y down, before anything moves its letters.
struct TextUnits: Equatable {
    /// The letters of one unit on one line; a word broken across lines has
    /// a piece on each.
    struct Piece: Equatable {
        var unit: Int
        var line: Int
        var minX: Double
        var maxX: Double
    }

    /// How far a line of letters reaches, up and down.
    struct Row: Equatable {
        var top: Double
        var bottom: Double
        var middle: Double { (top + bottom) / 2 }
    }

    /// In reading order.
    private(set) var pieces: [Piece] = []
    /// By line; one without letters has none.
    private(set) var rows: [Int: Row] = [:]
    let count: Int

    init(_ laid: TextLayout.Laid, countedBy unit: TextAnimatorUnit) {
        count = laid.count(of: unit)
        for glyph in laid.glyphs {
            let index = glyph.index(countedBy: unit), left = Double(glyph.origin.x), right = left + max(glyph.advance, 0)
            if let last = pieces.last, last.unit == index, last.line == glyph.line {
                pieces[pieces.count - 1].minX = min(last.minX, left)
                pieces[pieces.count - 1].maxX = max(last.maxX, right)
            } else {
                pieces.append(Piece(unit: index, line: glyph.line, minX: left, maxX: right))
            }
            let size = laid.styles.indices.contains(glyph.style) ? laid.styles[glyph.style].size : 0
            let top = Double(glyph.origin.y) - size * 0.8, bottom = Double(glyph.origin.y) + size * 0.25
            if let row = rows[glyph.line] {
                rows[glyph.line] = Row(top: min(row.top, top), bottom: max(row.bottom, bottom))
            } else {
                rows[glyph.line] = Row(top: top, bottom: bottom)
            }
        }
        // Letters written right to left are laid out from the left.
        pieces.sort { ($0.line, $0.unit) < ($1.line, $1.unit) }
    }

    /// An end of a range on the letters: a line down the side of a unit, or
    /// partway across one.
    struct Edge: Equatable {
        var x: Double
        var row: Row
    }

    /// Where a range starting at `fraction` of all the units starts: at the
    /// left of the unit it takes in first.
    func start(at fraction: Double) -> Edge? {
        let place = Double(count) * fraction.clamped(between: 0, and: 1)
        let unit = Int(floor(place + 1e-6)), part = max(0, place - Double(unit))
        guard let piece = pieces.first(where: { $0.unit >= unit }) ?? pieces.last, let row = rows[piece.line] else { return nil }
        guard piece.unit >= unit else { return Edge(x: piece.maxX, row: row) }
        return Edge(x: piece.minX + (piece.maxX - piece.minX) * (piece.unit == unit ? part : 0), row: row)
    }

    /// Where a range ending at `fraction` ends: at the right of the unit it
    /// takes in last.
    func end(at fraction: Double) -> Edge? {
        let place = Double(count) * fraction.clamped(between: 0, and: 1)
        let unit = Int(ceil(place - 1e-6)) - 1, part = min(1, place - Double(unit))
        guard let piece = pieces.last(where: { $0.unit <= unit }) ?? pieces.first, let row = rows[piece.line] else { return nil }
        guard piece.unit <= unit else { return Edge(x: piece.minX, row: row) }
        return Edge(x: piece.minX + (piece.maxX - piece.minX) * (piece.unit == unit ? part : 1), row: row)
    }

    /// The end of a range nearest to `point`, in fractions of all the
    /// units: between two of them, or anywhere across one when `free`.
    func fraction(at point: CGPoint, free: Bool = false) -> Double {
        guard count > 0, let line = rows.min(by: { abs($0.value.middle - point.y) < abs($1.value.middle - point.y) })?.key else { return 0 }
        let row = pieces.filter { $0.line == line }
        let x = Double(point.x)
        guard let nearest = row.min(by: { Self.distance(x, $0) < Self.distance(x, $1) }) else { return 0 }
        let width = nearest.maxX - nearest.minX
        let part = width > 0 ? ((x - nearest.minX) / width).clamped(between: 0, and: 1) : 0
        return (Double(nearest.unit) + (free ? part : part.rounded())) / Double(count)
    }

    private static func distance(_ x: Double, _ piece: Piece) -> Double {
        x < piece.minX ? piece.minX - x : x > piece.maxX ? x - piece.maxX : 0
    }

    /// The box the range from `start` to `end` covers on each line, for
    /// drawing it over the letters.
    func boxes(from start: Double, to end: Double) -> [CGRect] {
        let low = min(start, end) * Double(count), high = max(start, end) * Double(count)
        var found: [Int: (Double, Double)] = [:]
        for piece in pieces {
            let from = max(low, Double(piece.unit)) - Double(piece.unit), to = min(high, Double(piece.unit + 1)) - Double(piece.unit)
            guard to - from > 1e-6 else { continue }
            let width = piece.maxX - piece.minX
            let left = piece.minX + width * from, right = piece.minX + width * to
            found[piece.line] = found[piece.line].map { (min($0.0, left), max($0.1, right)) } ?? (left, right)
        }
        return found.keys.sorted().compactMap { line in
            guard let span = found[line], let row = rows[line] else { return nil }
            return CGRect(x: span.0, y: row.top, width: span.1 - span.0, height: row.bottom - row.top)
        }
    }

    /// What each unit is called: its letter, its word, or its line's
    /// number. A space is its own symbol, which would be blank.
    static func names(of string: String, countedBy unit: TextAnimatorUnit, count: Int) -> [String] {
        let names: [String] = switch unit {
        case .characters: string.filter { !$0.isNewline }.map { $0.isWhitespace ? "\u{2423}" : String($0) }
        case .charactersExcludingSpaces: string.filter { !$0.isWhitespace }.map { String($0) }
        case .words: string.split(whereSeparator: \.isWhitespace).map { String($0) }
        case .lines: (0..<max(count, 0)).map { "\($0 + 1)" }
        }
        // Letters drawn as more or fewer than were typed: by number.
        return names.count == count ? names : (0..<max(count, 0)).map { "\($0 + 1)" }
    }
}
