import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

/// How far a view scrolls with a drag held near an end of it
/// (`EdgeStepper`).
@MainActor
@Suite struct EdgeStepperTests {
    private let span: ClosedRange<CGFloat> = 100...500

    @Test func itScrollsNearTheEndsTheFasterTheDeeper() {
        #expect(EdgeStepper.step(at: 300, in: span) == 0)
        let shallow = EdgeStepper.step(at: 474, in: span), deep = EdgeStepper.step(at: 490, in: span)
        #expect(shallow > 0 && deep > shallow)
        #expect(EdgeStepper.step(at: 900, in: span) == EdgeStepper.maximumStep)
        #expect(EdgeStepper.step(at: 0, in: span) == -EdgeStepper.maximumStep)
    }

    /// A lasso begun beside an end, drawn away from it, stays where it is.
    @Test func aLassoScrollsOnlyTheWayItIsDrawn() {
        #expect(EdgeStepper.step(at: 480, from: 495, in: span) == 0)
        #expect(EdgeStepper.step(at: 498, from: 495, in: span) > 0)
        #expect(EdgeStepper.step(at: 120, from: 105, in: span) == 0)
        #expect(EdgeStepper.step(at: 102, from: 105, in: span) < 0)
    }

    @Test func aViewTooNarrowForTwoEdgesStaysStill() {
        #expect(EdgeStepper.step(at: 100, in: 0...100) == 0)
    }

    @Test func itStopsWhereTheViewHasNoMoreToShow() async throws {
        var x: CGFloat = 0, placed = 0
        let stepper = EdgeStepper()
        stepper.track(500, in: { 100...500 }, by: { distance in
            let before = x
            x = min(60, x + distance)
            return x - before
        }, onScroll: { placed += 1 })
        try await waitUntil("the end") { x == 60 }
        // 24, 24 and 12.
        #expect(placed == 3)
        stepper.end()
    }
}
