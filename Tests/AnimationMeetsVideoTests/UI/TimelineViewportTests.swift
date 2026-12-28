import CoreGraphics
import CoreMedia
import Testing
@testable import AnimationMeetsVideo

@Suite struct TimelineViewportTests {
    private func viewport(pixelsPerSecond: CGFloat? = nil, scrollX: CGFloat = 0) -> TimelineViewport {
        TimelineViewport(durationSeconds: 60, frameRate: 24, width: 600, requestedPixelsPerSecond: pixelsPerSecond, requestedScrollX: scrollX)
    }

    @Test func fitsTheTimelineWithRoomAfterItsEnd() {
        let fitted = viewport()
        #expect(fitted.contentSeconds == 63)
        #expect(abs(fitted.contentWidth - 600) < 0.001)
        #expect(fitted.isFitted)
        #expect(fitted.scrollX == 0)
    }

    /// A pattern of one frame fills the width, whatever zoom was left.
    @Test func onePictureFillsTheWidth() {
        for width in [333.3, 600, 1701] as [CGFloat] {
            let shown = TimelineViewport(
                durationSeconds: 1 / 23.976, frameRate: 23.976, width: width, requestedPixelsPerSecond: 40, requestedScrollX: 90, leadIn: 50,
                isOnePicture: true
            )
            #expect(shown.x(atSeconds: 0) == 0)
            #expect(abs(shown.x(atSeconds: 1 / 23.976) - width) < 0.001)
            #expect(shown.isFitted && shown.maxScrollX == 0 && shown.minScrollX == 0)
        }
    }

    @Test func clampsZoomAndScroll() {
        #expect(viewport(pixelsPerSecond: 1).isFitted)
        #expect(viewport(pixelsPerSecond: 1_000_000).pixelsPerSecond == 24 * TimelineViewport.maximumFrameWidth)
        let zoomed = viewport(pixelsPerSecond: 100, scrollX: 99_999)
        #expect(abs(zoomed.scrollX - (6300 - 600)) < 0.001)
        #expect(viewport(pixelsPerSecond: 100, scrollX: -50).scrollX == 0)
    }

    /// A designer's stretch goes right across, from before 0:00 or past the
    /// end too, and one too short for the closest zoom is in the middle.
    @Test func showsAStretchRightAcross() {
        var timeline = EditingProject.empty.timelines[0]
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        timeline.layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        for window in [1.5...4.5, -0.5...1.5, 9.5...10.5] {
            let shown = TimelineViewport(showing: window, of: timeline, width: 600)
            #expect(abs(shown.x(atSeconds: window.lowerBound)) < 0.001, "\(window)")
            #expect(abs(shown.x(atSeconds: window.upperBound) - 600) < 0.001, "\(window)")
        }
        let frame = 1 / timeline.frameRate
        let tight = TimelineViewport(showing: 1...(1 + frame), of: timeline, width: 600)
        #expect(tight.pixelsPerSecond == CGFloat(timeline.frameRate) * TimelineViewport.maximumFrameWidth)
        #expect(abs(tight.x(atSeconds: 1 + frame / 2) - 300) < 0.001)
    }

    @Test func zoomKeepsTheAnchorInPlace() {
        let start = viewport(pixelsPerSecond: 50, scrollX: 400)
        let anchorX: CGFloat = 230
        let seconds = start.seconds(atX: anchorX)
        let zoom = start.zoomed(to: 200, keeping: seconds, atX: anchorX)
        let after = viewport(pixelsPerSecond: zoom.pixelsPerSecond, scrollX: zoom.scrollX)
        #expect(abs(after.x(atSeconds: seconds) - anchorX) < 0.001)
    }

    /// The tracks at width 450 once the 150-point names column takes 150
    /// more.
    private func narrowed(to zoom: (pixelsPerSecond: CGFloat?, scrollX: CGFloat, leadIn: CGFloat)) -> TimelineViewport {
        TimelineViewport(
            durationSeconds: 60, frameRate: 24, width: 450, requestedPixelsPerSecond: zoom.pixelsPerSecond, requestedScrollX: zoom.scrollX,
            leadIn: zoom.leadIn
        )
    }

    /// The tracks at width 600 once the names column narrows from 300 to 150.
    private func widened(to zoom: (pixelsPerSecond: CGFloat?, scrollX: CGFloat, leadIn: CGFloat)) -> TimelineViewport {
        TimelineViewport(
            durationSeconds: 60, frameRate: 24, width: 600, requestedPixelsPerSecond: zoom.pixelsPerSecond, requestedScrollX: zoom.scrollX,
            leadIn: zoom.leadIn
        )
    }

    @Test func narrowingAtTheStartLeavesRoomBeforeItRatherThanMovingIt() {
        // Wide names column, tracks scrolled to the start.
        let wide = narrowed(to: (50, 0, 0))
        let seconds = wide.seconds(atX: 100)
        let kept = wide.keepingPlace(asLeftEdgeMovesBy: -150)
        #expect(kept.leadIn == 150)
        let after = widened(to: kept)
        #expect(after.scrollX == -150)
        // In the window, a moment is at the column's width plus its x.
        #expect(abs((150 + after.x(atSeconds: seconds)) - (300 + 100)) < 0.001)
        // No further than the lead-in.
        #expect(widened(to: (50, -400, 150)).scrollX == -150)
    }

    @MainActor @Test func scrollingPastTheStartLetsTheLeadInGo() {
        let model = TimelineViewportModel()
        model.zoomedPixelsPerSecond = 50
        model.scrollX = -150
        model.leadIn = 150
        model.scroll(to: -100)
        #expect(model.leadIn == 100)
        model.scroll(to: 50)
        #expect(model.leadIn == 0)
        #expect(model.viewport(durationSeconds: 60, frameRate: 24, width: 600).minScrollX == 0)
        model.leadIn = 150
        model.reset()
        #expect(model.leadIn == 0)
    }

    @Test func aFittedTimelineKeepsItsPlaceNarrowingAtTheStart() {
        // Fitted while narrow, widened (now a zoom), scrolled back to the
        // start, then narrowed: the fit's scale is kept, with room before
        // the start.
        let widenedFit = narrowed(to: viewport().keepingPlace(asLeftEdgeMovesBy: 150))
        let atStart = narrowed(to: (widenedFit.pixelsPerSecond, 0, 0))
        let kept = atStart.keepingPlace(asLeftEdgeMovesBy: -150)
        #expect(kept.pixelsPerSecond != nil)
        #expect(widened(to: kept).scrollX == -150)
    }

    @Test func aWideningNamesColumnLeavesEveryMomentInPlace() {
        // In the window, a moment is at the column's width plus its x.
        let zoomed = viewport(pixelsPerSecond: 50, scrollX: 400)
        let seconds = zoomed.seconds(atX: 230)
        let after = narrowed(to: zoomed.keepingPlace(asLeftEdgeMovesBy: 150))
        let moved = 300 + after.x(atSeconds: seconds) - (150 + 230)
        #expect(abs(moved) < 0.001)
    }

    /// The areas' frame isn't reported again as the column widens, since it
    /// doesn't change; the tracks' edge has to move all the same.
    @Test func theTracksEdgeFollowsTheNamesColumnWithoutTheAreasMoving() {
        let store = TimelineGeometryStore()
        store.areasFrame = CGRect(x: 40, y: 500, width: 1_200, height: 300)
        store.namesColumnWidth = 150
        #expect(store.namesColumn == CGRect(x: 40, y: 500, width: 150, height: 300))
        store.namesColumnWidth = 300
        #expect(store.namesColumn.maxX == 340)
    }

    @Test func aFittedTimelineComesBackToTheFitWhenTheColumnNarrowsAgain() {
        let fitted = viewport()
        let seconds = fitted.seconds(atX: 300)
        let widened = narrowed(to: fitted.keepingPlace(asLeftEdgeMovesBy: 150))
        let moved = 300 + widened.x(atSeconds: seconds) - (150 + 300)
        #expect(abs(moved) < 0.001)
        let back = widened.keepingPlace(asLeftEdgeMovesBy: -150)
        #expect(back.pixelsPerSecond == nil)
        #expect(back.scrollX == 0)
    }

    /// Fitted beside a wide column, which narrows: the scale is then less
    /// than what would fit the wider tracks, and nothing moves.
    @Test func aTimelineFittedBesideAWideColumnKeepsItsPlaceAsItNarrows() {
        let fitted = narrowed(to: (nil, 0, 0))
        let seconds = fitted.seconds(atX: 200)
        let kept = widened(to: fitted.keepingPlace(asLeftEdgeMovesBy: -150))
        #expect(abs((150 + kept.x(atSeconds: seconds)) - (300 + 200)) < 0.001)
        let back = kept.keepingPlace(asLeftEdgeMovesBy: 150)
        #expect(back.pixelsPerSecond == nil)
    }

    /// The names column's edge dragged there and back, a few points a step,
    /// each told of twice, as the drag and the layout after it do.
    @MainActor @Test(arguments: [(nil, 0), (nil, 0.5), (50, 0), (50, 400), (50, 2_550)] as [(CGFloat?, CGFloat)])
    func draggingTheNamesColumnLeavesThePlayheadWhereItIs(zoom: CGFloat?, scroll: CGFloat) {
        let total: CGFloat = 750
        let model = TimelineViewportModel()
        model.zoomedPixelsPerSecond = zoom
        model.scrollX = scroll
        func window(_ seconds: Double, _ column: CGFloat) -> CGFloat {
            column + model.viewport(durationSeconds: 60, frameRate: 24, width: total - column).x(atSeconds: seconds)
        }
        model.namesColumnMoved(to: 150, in: total, durationSeconds: 60, frameRate: 24)
        let playhead = model.viewport(durationSeconds: 60, frameRate: 24, width: total - 150).seconds(atX: 260)
        let before = window(playhead, 150)
        for column: CGFloat in [157, 180, 240, 400, 310, 150, 131, 120, 150] {
            for _ in 0..<2 { model.namesColumnMoved(to: column, in: total, durationSeconds: 60, frameRate: 24) }
            #expect(abs(window(playhead, column) - before) < 0.001, "column \(column)")
        }
    }

    @MainActor @Test func anotherTimelinesColumnMovesNothing() {
        let model = TimelineViewportModel()
        model.namesColumnMoved(to: 150, in: 750, durationSeconds: 60, frameRate: 24)
        model.zoomedPixelsPerSecond = 50
        model.scrollX = 400
        model.namesColumnShown(at: 300)
        model.namesColumnMoved(to: 300, in: 750, durationSeconds: 60, frameRate: 24)
        #expect(model.scrollX == 400)
    }

    @Test func theNamesColumnKeepsAWidthForNamesAndOneForRows() {
        var widths = NamesColumnWidths()
        #expect(widths.shown(withRows: false) == 150)
        #expect(widths.shown(withRows: true) == 300)
        widths.resize(to: 220, withRows: false, in: 1_200)
        #expect(widths.shown(withRows: false) == 220)
        #expect(widths.shown(withRows: true) == 300)
        // Rows opening don't narrow it.
        widths.resize(to: 400, withRows: false, in: 1_200)
        #expect(widths.shown(withRows: true) == 400)
        widths.resize(to: 340, withRows: true, in: 1_200)
        #expect(widths.shown(withRows: true) == 340)
        // Neither too narrow nor over the tracks.
        widths.resize(to: 10, withRows: false, in: 1_200)
        #expect(widths.shown(withRows: false) == NamesColumnWidths.minimumNames)
        widths.resize(to: 5_000, withRows: false, in: 600)
        #expect(widths.shown(withRows: false) == 600 - NamesColumnWidths.minimumTracks)
    }

    @Test func zoomingOutToTheFitReturnsNil() {
        let start = viewport(pixelsPerSecond: 50, scrollX: 400)
        #expect(start.zoomed(to: 0.1, keeping: 10, atX: 0).pixelsPerSecond == nil)
    }

    @Test func zoomFractionRoundTrips() {
        let start = viewport(pixelsPerSecond: 120)
        let fraction = start.zoomFraction
        #expect(abs(start.pixelsPerSecond(atZoomFraction: fraction) - 120) < 0.001)
        #expect(viewport().zoomFraction == 0)
    }

    @Test func fittingASpanCentersItWithinTheMargin() {
        let fit = viewport().fitting(20, 24, margin: 0.1)
        let after = viewport(pixelsPerSecond: fit.pixelsPerSecond, scrollX: fit.scrollX)
        #expect(abs(after.x(atSeconds: 20) - 60) < 0.001)
        #expect(abs(after.x(atSeconds: 24) - 540) < 0.001)
    }

    @Test func fittingAShortSpanCentersItAtTheClosestZoom() {
        let fit = viewport().fitting(30, 30.001, margin: 0.1)
        #expect(fit.pixelsPerSecond == 24 * TimelineViewport.maximumFrameWidth)
        let after = viewport(pixelsPerSecond: fit.pixelsPerSecond, scrollX: fit.scrollX)
        #expect(abs(after.x(atSeconds: 30.0005) - 300) < 0.001)
    }

    @Test func fittingALongSpanGetsTheFit() {
        #expect(viewport().fitting(0, 60, margin: 0.1).pixelsPerSecond == nil)
    }
}
