import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

/// What a press in the tracks comes to (`LassoState`): a lasso, or a click
/// that moves the playhead or lets go of the selection.
@MainActor
@Suite struct LassoStateTests {
    private let start = CGPoint(x: 100, y: 50)

    private func moved(_ dx: CGFloat, _ dy: CGFloat = 0) -> CGPoint { CGPoint(x: start.x + dx, y: start.y + dy) }

    @Test func aPressThatHardlyMovesIsAClick() {
        let lasso = LassoState()
        lasso.press(at: start, movesPlayhead: true)
        lasso.moved(to: moved(2))
        #expect(lasso.release(at: moved(2)) == LassoState.Click(playhead: start))
        // Only once.
        #expect(lasso.release(at: moved(2)) == LassoState.Click())
    }

    /// Moved off and back again, it was a drag all the same.
    @Test func aPressThatMovedIsNoClick() {
        let lasso = LassoState()
        lasso.press(at: start, movesPlayhead: true, clearsSelection: true)
        lasso.moved(to: moved(3))
        #expect(lasso.release(at: start) == LassoState.Click())
    }

    @Test func aPressWithNoLassoToBeginLetsGoOfTheSelection() {
        let lasso = LassoState()
        lasso.press(at: start, movesPlayhead: false, clearsSelection: true)
        #expect(lasso.release(at: moved(1)) == LassoState.Click(clearsSelection: true))
        #expect(lasso.drag == nil)
    }

    @Test func aLassoLetGoFadesAndIsGone() async throws {
        let lasso = LassoState(), drag = LassoDrag(start: start, current: moved(40, 20))
        lasso.press(at: start, movesPlayhead: false)
        lasso.begin(LassoDrag(start: start, current: start)) { _ in }
        lasso.follow(drag)
        #expect(lasso.followed == drag)
        _ = lasso.release(at: moved(40, 20))
        lasso.fade()
        // Still drawn, and no longer following the pointer.
        #expect(lasso.drag == drag && lasso.isFading && lasso.followed == nil)
        try await waitUntil("the lasso to be gone", limit: .seconds(10)) { lasso.drag == nil }
        #expect(!lasso.isFading)
    }

    /// A lasso begun while the last one fades isn't taken with it.
    @Test func aLassoBegunDuringTheFadeStays() async throws {
        let lasso = LassoState(), next = LassoDrag(start: moved(200), current: moved(260))
        lasso.begin(LassoDrag(start: start, current: moved(40))) { _ in }
        _ = lasso.release(at: moved(40))
        lasso.fade()
        lasso.begin(next) { _ in }
        #expect(lasso.followed == next)
        try await Task.sleep(for: .milliseconds(500)) // real time: longer than the fade, which must leave the new lasso
        #expect(lasso.followed == next)
        _ = lasso.release(at: moved(260))
        // Gone, it follows nothing.
        lasso.drop()
        lasso.follow(next)
        #expect(lasso.drag == nil)
    }
}
