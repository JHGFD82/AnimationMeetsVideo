import Foundation

/// The part of an area's layers that shows, as it is scrolled: what tells
/// whether a layer is out of view.
struct AreaWindow: Equatable {
    /// From the top of the area's first layer, in points.
    var top: CGFloat
    var height: CGFloat

    /// The end a row of clips from `rowTop`, `rowHeight` tall, is out of
    /// view past; nil while at least half of it shows, or as much of a row
    /// taller than the area as fills half of that.
    func end(hiding rowTop: CGFloat, height rowHeight: CGFloat) -> LayerEnd? {
        guard height > 0, rowHeight > 0 else { return nil }
        let shown = min(rowTop + rowHeight, top + height) - max(rowTop, top)
        guard shown < min(rowHeight, height) / 2 else { return nil }
        return rowTop + rowHeight / 2 < top + height / 2 ? .top : .bottom
    }
}
