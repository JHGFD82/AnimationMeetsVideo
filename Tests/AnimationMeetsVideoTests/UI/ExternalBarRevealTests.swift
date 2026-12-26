import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

/// When the external display's bar shows and hides.
struct ExternalBarRevealTests {
    private func moved(_ reveal: ExternalBarReveal, to y: CGFloat?, edge: ExternalBarReveal.Edge = .bottom) -> ExternalBarReveal {
        var next = reveal
        next.pointer(at: y, height: 1000, barHeight: 40, edge: edge)
        return next
    }

    @Test func itShowsAtFirstWhereverThePointerIs() {
        #expect(ExternalBarReveal().isShown)
        #expect(moved(ExternalBarReveal(), to: 500).isShown)
        #expect(moved(ExternalBarReveal(), to: nil).isShown)
    }

    @Test(arguments: ExternalBarReveal.Edge.allCases)
    func thePointerAtItsEdgeBringsItBackAndLeavingItHidesIt(edge: ExternalBarReveal.Edge) {
        func y(_ away: CGFloat) -> CGFloat { edge == .top ? away : 1000 - away }
        var reveal = ExternalBarReveal()
        reveal.isIntroducing = false
        #expect(!reveal.isShown)
        // Where it will be isn't enough: the picture there is worked on.
        reveal = moved(reveal, to: y(30), edge: edge)
        #expect(!reveal.isShown)
        reveal = moved(reveal, to: y(2), edge: edge)
        #expect(reveal.isShown)
        // Over it, and a little past it, it stays.
        reveal = moved(reveal, to: y(38), edge: edge)
        #expect(reveal.isShown)
        reveal = moved(reveal, to: y(55), edge: edge)
        #expect(reveal.isShown)
        reveal = moved(reveal, to: y(200), edge: edge)
        #expect(!reveal.isShown)
        // The other edge is the picture's.
        reveal = moved(reveal, to: y(998), edge: edge)
        #expect(!reveal.isShown)
    }

    @Test func thePointerLeavingTheScreenHidesIt() {
        var reveal = ExternalBarReveal()
        reveal.isIntroducing = false
        reveal = moved(reveal, to: 999)
        #expect(reveal.isShown)
        #expect(!moved(reveal, to: nil).isShown)
    }
}
