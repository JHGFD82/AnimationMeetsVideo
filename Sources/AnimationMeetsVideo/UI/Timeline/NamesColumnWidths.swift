import CoreGraphics

/// How wide the timeline's column of layer names is: one width for the
/// names alone, and one for while volume or parameter rows show, whose
/// values need more room. Each is dragged, and kept, on its own.
struct NamesColumnWidths: Equatable {
    static let defaultNames: CGFloat = 150
    static let defaultRows: CGFloat = 300
    /// The least a layer's name and buttons take, and the least its rows'
    /// names and values do.
    static let minimumNames: CGFloat = 120
    static let minimumRows: CGFloat = 300
    static let widest: CGFloat = 520
    /// What is left for the tracks however wide the column is dragged.
    static let minimumTracks: CGFloat = 240

    var names: CGFloat = defaultNames
    var rows: CGFloat = defaultRows

    /// The width the column is drawn at. Rows opening never narrow a
    /// column already dragged wider than they need.
    func shown(withRows: Bool) -> CGFloat {
        let names = names.clamped(between: Self.minimumNames, and: Self.widest)
        guard withRows else { return names }
        return max(names, rows.clamped(between: Self.minimumRows, and: Self.widest))
    }

    static func minimum(withRows: Bool) -> CGFloat { withRows ? minimumRows : minimumNames }

    /// The widest the column goes in a timeline `total` wide.
    static func maximum(withRows: Bool, in total: CGFloat) -> CGFloat {
        min(widest, total - minimumTracks).clamped(between: minimum(withRows: withRows), and: widest)
    }

    /// Sizes the column as it shows now, leaving the other width alone
    /// but for the names' when the rows are dragged narrower than it.
    mutating func resize(to width: CGFloat, withRows: Bool, in total: CGFloat) {
        let width = width.clamped(between: Self.minimum(withRows: withRows), and: Self.maximum(withRows: withRows, in: total))
        if withRows {
            rows = width
            names = min(names, width)
        } else {
            names = width
        }
    }
}
