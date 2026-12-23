import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Art with Neighbors, the Pattern Designer's view (docs/pattern-designer.md,
/// "The designer"): the finished pattern but for its colors, which are dimmed
/// where the home instance isn't.
@Suite(.serialized) struct PatternNeighborTests {
    private static let shown = Float(Drawing.neighborsShow)

    /// The pattern as it is and with its neighbors dimmed, and at each pixel
    /// what part of the light is left.
    private func compared(_ fixture: PatternFixture) throws -> (drawn: PatternFixture.Drawn, light: [Float]) {
        var dimmed = fixture
        dimmed.pattern.dimsNeighbors = true
        let whole = try fixture.draw(), dim = try dimmed.draw()
        #expect(whole.pixels.count == dim.pixels.count)
        let worst = zip(whole.pixels, dim.pixels).map { abs($0.w - $1.w) }.max() ?? 1
        #expect(worst < 0.001, "alpha moved by \(worst)")
        return (dim, zip(whole.pixels, dim.pixels).map { $0.x > 0.01 ? $1.x / $0.x : 1 })
    }

    @Test(arguments: PatternSeamTests.settings) func itOpensNoSeamInAnyLayout(_ setting: PatternSeamTests.Setting) throws {
        var fixture = setting.fixture
        fixture.addShape([PatternFixture.ellipse(CGSize(width: 40, height: 30), at: CGPoint(x: 6, y: 4))], cut: false)
        fixture.addShape([PatternFixture.solid(CGSize(width: 260, height: 260))], cut: true)
        let (drawn, light) = try compared(fixture)
        #expect(drawn.leastAlpha == 1)
        #expect(light.allSatisfy { $0 > Self.shown - 0.01 && $0 < 1.01 })
        // Some of the home instance shows, and a corner of the frame is
        // another's.
        #expect(light.contains { abs($0 - 1) < 0.01 })
        #expect(abs(light[2 * drawn.width + 2] - Self.shown) < 0.01)
    }

    /// Art that runs over its neighbors on both sides: the later one wins, as
    /// in the finished pattern, so the home instance shows over the one
    /// before it and under the one after.
    @Test func theSameInstanceWinsAnOverlap() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.addShape([PatternFixture.solid(CGSize(width: 110, height: 40))], cut: false)
        let (drawn, light) = try compared(fixture)
        func at(_ x: Int, _ y: Int = 90) -> Float { light[y * drawn.width + x] }
        // The home instance is at 105...215; the next at 185, the last to 135.
        #expect(abs(at(160) - 1) < 0.01)
        #expect(abs(at(120) - 1) < 0.01)
        #expect(abs(at(200) - Self.shown) < 0.01)
        #expect(abs(at(95) - Self.shown) < 0.01)
        // Between the rows there is nothing to dim.
        #expect(drawn[160, 62].w == 0)
    }

    /// A cut layer's art is the home instance's inside its cell alone, and an
    /// overhanging layer over it hides whose cell it is on.
    @Test func eachLayerCountsForWhatShowsOfIt() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.addShape([PatternFixture.ellipse(CGSize(width: 100, height: 20), [0.5, 0.5, 0.5, 1])], cut: false)
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))], cut: true)
        let (drawn, light) = try compared(fixture)
        func at(_ x: Int, _ y: Int) -> Float { light[y * drawn.width + x] }
        // The home cell is 120...200 by 60...120.
        #expect(abs(at(125, 65) - 1) < 0.01)
        #expect(abs(at(205, 65) - Self.shown) < 0.01)
        // The home ellipse's left end lies in the cell before.
        #expect(abs(at(115, 90) - 1) < 0.01)
        // The next one's end lies in the home cell.
        #expect(abs(at(197, 90) - Self.shown) < 0.01)
    }

    /// See-through art mixes the light as it mixes the colors.
    @Test func seeThroughArtMixes() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.addShape([PatternFixture.solid(CGSize(width: 110, height: 40)), PatternFixture.transform(opacity: 50)], cut: false)
        let (drawn, light) = try compared(fixture)
        let both = light[90 * drawn.width + 200], alone = light[90 * drawn.width + 160]
        #expect(abs(alone - 1) < 0.01)
        #expect(both > Self.shown + 0.05 && both < 0.95, "\(both)")
    }

    /// The Offset isn't in it, so handles on the art are on the art.
    @Test func theOffsetIsLeftOut() async throws {
        var (project, id) = PatternSetupTests.project()
        project.editPattern(id) { PatternSetupTests.set(.offsetPosition, [130, 40], in: &$0.cell) }
        let frame = project.timelines[0].frameSize
        func center(_ view: PatternView) async throws -> CGPoint {
            var viewed = project.viewingPattern(id, as: PatternShowing(view, in: frame))
            viewed.rootTimelineID = id
            viewed.timelines.removeAll { $0.id == project.rootTimelineID }
            viewed.timelines.swapAt(0, viewed.timelines.firstIndex { $0.id == id }!)
            let (plan, stack) = try await PatternSetupTests.plan(viewed)
            let drawn = plan.drawn(atRoot: .zero, in: stack)
            #expect(drawn.dimsNeighbors == (view == .neighbors))
            return CGPoint.zero.applying(drawn.toFrame(frame))
        }
        let art = try await center(.neighbors), finished = try await center(.pattern)
        #expect(art == CGPoint(x: 960, y: 540))
        #expect(finished != art)
    }
}
