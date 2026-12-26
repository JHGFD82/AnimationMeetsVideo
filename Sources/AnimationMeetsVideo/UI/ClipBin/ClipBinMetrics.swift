import AppKit

/// The sizes of the clip bin's drawer, which its height decides: the
/// taller it is, the larger its thumbnails.
enum ClipBinMetrics {
    static let defaultHeight: Double = 132
    static let minHeight: CGFloat = 84
    /// Past this a thumbnail is no longer one.
    static let maxHeight: CGFloat = 320
    /// The lip along the top, with the title and the grip.
    static let lipHeight: CGFloat = 22
    static let padding: CGFloat = 8

    /// How tall the thumbnails are in a drawer `height` tall: what the lip
    /// and the room round them leave, and the scroll bar where the system
    /// always shows one.
    static func thumbnailHeight(inDrawer height: CGFloat, scrollBar: CGFloat = 0) -> CGFloat {
        max(24, (height - lipHeight - padding * 2 - scrollBar).rounded(.down))
    }

    /// The height a thumbnail's picture is read at: a few sizes rather than
    /// each the drawer passes through, so resizing it scales pictures there
    /// already and seldom reads new ones.
    static func pictureHeight(for thumbnail: CGFloat) -> CGFloat {
        [54, 90, 144, 216].first { $0 >= thumbnail } ?? 300
    }

    /// The scroll bar's room below the row; none for one laid over it.
    @MainActor static var scrollBar: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    /// The drawer's height in a window with `room` for it.
    static func height(_ kept: Double, room: CGFloat) -> CGFloat {
        CGFloat(kept).clamped(between: minHeight, and: max(minHeight, min(maxHeight, room)))
    }
}
