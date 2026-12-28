import CoreMedia
import SwiftUI

/// What changes as the timeline is scrolled and zoomed, many times a
/// second: kept out of `TimelineView`'s own state so that only the views
/// that draw the tracks (`TimelineTrackSurface` and the views it hands the
/// viewport to) follow it, and the header and the rest of `TimelineView`
/// aren't built again for each step of a scroll, a pinch or a bounce.
@MainActor
@Observable
final class TimelineViewportModel {
    /// Set through `scroll(to:)`, which lets the lead-in go as the
    /// tracks scroll past it.
    var scrollX: CGFloat = 0
    /// Empty room before 0:00 (`TimelineViewport.leadIn`), left by the
    /// names column narrowing; it shrinks as the tracks are scrolled
    /// right and is gone once they pass the start.
    var leadIn: CGFloat = 0
    /// The chosen zoom, or nil while the whole timeline is fitted to the
    /// window. Kept in points per second, not relative to the fit, so
    /// moving a clip past the end doesn't rescale everything.
    var zoomedPixelsPerSecond: CGFloat?
    /// The time zoom's edge: a zoom past the fit or the closest stretches
    /// the tracks and springs back.
    var zoomBand = RubberBandZoom()
    /// The sideways scroll's edge: past the start or end of the timeline
    /// the tracks slide on and spring back. Time zooms, so it bounces;
    /// the areas scroll up and down in system scroll views, which do too.
    var scrollBand = RubberBandScroll()
    /// The same for a vertical pinch's layer height, in the area it pinched.
    var layerHeightBand = RubberBandZoom()
    var layerHeightBandKind: LayerKind?
    /// Where a drag in progress snapped, drawn as a line across the layers.
    var snapIndicator: CMTime?
    var trackAreaWidth: CGFloat = 800

    func viewport(durationSeconds: Double, frameRate: Double, width: CGFloat, isOnePicture: Bool = false) -> TimelineViewport {
        TimelineViewport(
            durationSeconds: durationSeconds,
            frameRate: frameRate,
            width: width,
            requestedPixelsPerSecond: zoomedPixelsPerSecond,
            requestedScrollX: scrollX,
            leadIn: leadIn,
            isOnePicture: isOnePicture
        )
    }

    /// How wide the names column was when the zoom and scroll were last
    /// set to keep their place beside it; nil until it is first laid out.
    @ObservationIgnored private(set) var placedNamesWidth: CGFloat?

    /// Scrolls the tracks by as much as the names column's edge moves, so
    /// every moment stays where it is in the window (see
    /// `TimelineViewport.keepingPlace(asLeftEdgeMovesBy:)`). It goes by the
    /// width last placed for, so telling it of one twice, as a drag does and
    /// then the layout that follows, moves nothing more. `total` is the
    /// timeline's width, names and tracks.
    func namesColumnMoved(to width: CGFloat, in total: CGFloat, durationSeconds: Double, frameRate: Double) {
        defer { placedNamesWidth = width }
        guard let placed = placedNamesWidth, placed != width else { return }
        let kept = viewport(durationSeconds: durationSeconds, frameRate: frameRate, width: total - placed)
            .keepingPlace(asLeftEdgeMovesBy: width - placed)
        zoomedPixelsPerSecond = kept.pixelsPerSecond
        scrollX = kept.pixelsPerSecond == nil ? 0 : kept.scrollX
        leadIn = kept.leadIn
        trackAreaWidth = total - width
    }

    /// The column is `width` wide for another timeline, which was left
    /// scrolled as it is.
    func namesColumnShown(at width: CGFloat) { placedNamesWidth = width }

    /// Scrolls the tracks to `x`, the lead-in shrinking to what is still
    /// shown of it: none once `x` is past the start.
    func scroll(to x: CGFloat) {
        scrollX = x
        leadIn = max(0, min(leadIn, -x))
    }

    /// Counts the timelines shown, so scrolling the areas back for one
    /// stops once another is shown.
    @ObservationIgnored private(set) var shown = 0
    /// How far down the areas are being scrolled back to, until they get
    /// there (`TimelineView.restoreAreaOffsets`): what they were left at,
    /// should the timeline be left again first.
    @ObservationIgnored var restoringAreaOffsets: [LayerKind: CGFloat] = [:]

    /// Back to the whole timeline fitted.
    func reset() {
        zoomedPixelsPerSecond = nil
        scrollX = 0
        leadIn = 0
        snapIndicator = nil
    }

    /// Shows a timeline zoomed and scrolled as it was left, or fitted to
    /// the window when it wasn't shown before. A scroll past a timeline
    /// shortened since is held back by `TimelineViewport`.
    func show(_ parked: ViewState.Timeline?) {
        shown += 1
        restoringAreaOffsets = [:]
        reset()
        guard let parked else { return }
        zoomedPixelsPerSecond = parked.zoomedPixelsPerSecond.flatMap { $0.isFinite && $0 > 0 ? CGFloat($0) : nil }
        scrollX = parked.scrollX.isFinite ? CGFloat(parked.scrollX) : 0
    }
}
