import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which clips of the next page are built while playing goes toward it.
@MainActor
struct TimelinePageAheadTests {
    private func viewport(scrollX: CGFloat = 0) -> TimelineViewport {
        TimelineViewport(durationSeconds: 200, frameRate: 24, width: 600, requestedPixelsPerSecond: 20, requestedScrollX: scrollX)
    }

    /// The page built is the one the playhead turns to at the right edge.
    @Test func theNextPageIsTheOneTurnedTo() {
        let shown = viewport(scrollX: 400)
        let turned = viewport(scrollX: shown.pageStart(at: shown.visibleSeconds.upperBound))
        #expect(shown.nextPage == turned.visibleContentX)
        // At the end, the view stops with the tracks, and so does the page.
        let last = viewport(scrollX: .infinity)
        #expect(last.nextPage == last.visibleContentX)
    }

    /// Some at a time, all of them well before the turn.
    @Test func clipsAreSharedOutOverTheTimeLeft() {
        let starts = (0..<40).reversed().map { CGFloat($0 * 10) }
        let slow = TimelinePageAhead.limits(starts: starts, seconds: 60)
        #expect(slow.count == 20)
        #expect(slow == slow.sorted())
        #expect(slow.last == 390)
        let soon = TimelinePageAhead.limits(starts: starts, seconds: 1)
        #expect(Double(soon.count) * TimelinePageAhead.interval <= 0.7)
        #expect(soon.last == 390)
        // With no time left, at once.
        #expect(TimelinePageAhead.limits(starts: starts, seconds: 0) == [390])
        #expect(TimelinePageAhead.limits(starts: [], seconds: 5).isEmpty)
    }

    /// What is built counts for the view it was built from, and no longer
    /// once the page is turned, or after scrolling away or zooming.
    @Test func whatIsBuiltIsForThePageAfterTheView() async throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID, second = CMTime(value: 1, timescale: 1)
        for start in 0..<80 {
            project.addShapeLayer(.star, to: t, from: CMTime(value: Int64(start), timescale: 1), duration: second)
        }
        let timeline = try #require(project.timeline(id: t))
        let ahead = TimelinePageAhead(), shown = viewport()
        await ahead.build(after: shown, of: timeline, playing: 0)
        let built = ahead.past(shown.visibleContentX, pixelsPerSecond: 20)
        #expect(built?.page == shown.nextPage)
        // The last clip starting within the page or in the margin past it.
        #expect(built?.limit == 1360)
        #expect(ahead.past(shown.nextPage, pixelsPerSecond: 20) == nil)
        #expect(ahead.past(1200...1800, pixelsPerSecond: 20) == nil)
        #expect(ahead.past(shown.visibleContentX, pixelsPerSecond: 21) == nil)
        ahead.clear()
        #expect(ahead.past(shown.visibleContentX, pixelsPerSecond: 20) == nil)
    }
}
