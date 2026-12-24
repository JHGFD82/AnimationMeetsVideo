import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// The colorings as they are drawn: each pixel has the color of the instance
/// whose it is, in shapes and footage alike.
@Suite(.serialized) struct PatternColorTests {
    typealias Color = SIMD4<Float>

    private static let color = [0.8, 0.4, 0.2, 1]

    private func expected(_ index: Int, _ color: [Double] = Self.color) -> Color {
        let made = PatternColoringTests.changes[index].applied(to: color)
        return Color(Float(made[0]), Float(made[1]), Float(made[2]), 1)
    }

    private func covering(_ fixture: PatternFixture) -> CGSize {
        let box = fixture.geometry.cellBox
        return CGSize(width: 2 * max(-box.minX, box.maxX), height: 2 * max(-box.minY, box.maxY))
    }

    /// The farthest a pixel well inside a cell is from its instance's color,
    /// and how many were looked at.
    private func farthest(_ drawn: PatternFixture.Drawn, _ fixture: PatternFixture, inset: Int = 0, _ color: (Int) -> Color) -> (off: Float, count: Int) {
        let map = fixture.pattern.coloring, geometry = fixture.geometry
        let toPattern = fixture.pattern.offset.inverted()
        var off: Float = 0, count = 0
        for y in stride(from: inset, to: drawn.height - inset, by: 3) {
            for x in stride(from: inset, to: drawn.width - inset, by: 3) {
                let place = CGPoint(x: Double(x) + 0.5 - fixture.pattern.center.x, y: Double(y) + 0.5 - fixture.pattern.center.y).applying(toPattern)
                let instance = geometry.instance(at: place)
                guard geometry.depth(of: place.applying(geometry.move(instance).inverted())) > 3 else { continue }
                off = max(off, simd_reduce_max(simd_abs(drawn[x, y] - color(map.coloring(of: instance)))))
                count += 1
            }
        }
        return (off, count)
    }

    @Test(arguments: PatternSeamTests.settings, [2, 3]) func eachInstanceHasItsOwn(_ setting: PatternSeamTests.Setting, count: Int) throws {
        for footage in [false, true] {
            var fixture = setting.fixture
            fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(count))
            fixture.pattern.offset = PatternFixture.moves(1, seed: 3, sizes: 1...1.3)[0]
            let size = covering(fixture)
            if footage {
                let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
                try fixture.addFootage(CGSize(width: 200, height: 160), over: rect, cut: true) { _, _ in Color(0.8, 0.4, 0.2, 1) }
            } else {
                fixture.addShape([PatternFixture.solid(size)], cut: true)
            }
            let drawn = try fixture.draw()
            #expect(drawn.leastAlpha > 0.999 && drawn.greatestAlpha <= 1.0005)
            let found = farthest(drawn, fixture) { expected($0) }
            #expect(found.count > 1000)
            #expect(found.off < 0.01, "footage \(footage): \(found.off)")
        }
    }

    /// A layer that keeps its colors is as it was, over one that doesn't.
    @Test func aLayerCanKeepItsColors() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(2))
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))], cut: true)
        #expect(farthest(try fixture.draw(), fixture) { expected($0) }.off < 0.001)
        fixture.pattern.plainLayers = [fixture.clips[0].layerID]
        #expect(farthest(try fixture.draw(), fixture) { _ in expected(0) }.off < 0.001)
    }

    /// Art over a neighbor has its own instance's colors there.
    @Test func overhangingArtKeepsItsColors() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(2))
        fixture.addShape([PatternFixture.solid(CGSize(width: 20, height: 20), at: CGPoint(x: 40, y: 0))], cut: false)
        let drawn = try fixture.draw()
        // Its middle is on the edge, and all of it is the home instance's.
        for x in [193, 207] { #expect(simd_reduce_max(simd_abs(drawn[x, 90] - expected(0))) < 0.001) }
        for x in [113, 127] { #expect(simd_reduce_max(simd_abs(drawn[x, 90] - expected(1))) < 0.001) }
    }

    /// A grade is of the art, before its coloring, as is a gradient.
    @Test func aGradeComesFirst() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        let grade = PatternEffectTests.look("invert")
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60)), grade], cut: true)
        let plain = try fixture.draw()[160, 90]
        #expect(simd_reduce_max(simd_abs(plain - expected(0))) > 0.05)
        fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(2))
        let graded = [Double(plain.x), Double(plain.y), Double(plain.z), 1]
        #expect(farthest(try fixture.draw(), fixture) { expected($0, graded) }.off < 0.01)
    }

    /// Slid by the colored pattern's own strides, it is as it was; by one of
    /// the layout's, only where that keeps the colors.
    @Test(arguments: PatternSeamTests.settings) func itsOwnStridesChangeNothing(_ setting: PatternSeamTests.Setting) throws {
        var fixture = setting.fixture
        fixture.pattern.colorings = PatternColoringTests.changes
        fixture.addShape([PatternFixture.solid(covering(fixture))], cut: true)
        let before = try fixture.draw(), long = fixture.geometry.strides(keeping: fixture.pattern.coloring)
        for slide in [long.0, long.1] {
            fixture.pattern.offset = CGAffineTransform(translationX: slide.dx, y: slide.dy)
            let after = try fixture.draw()
            #expect(zip(before.pixels, after.pixels).allSatisfy { simd_reduce_max(simd_abs($0 - $1)) < 0.02 })
        }
    }

    /// Blurred, the neighbors' colors run into each other, as when the
    /// finished pattern is blurred; and so they do beneath an effect that has
    /// a place in the frame, which is drawn once for each coloring.
    @Test(arguments: [2, 3]) func effectsReadTheNeighborsColors(count: Int) throws {
        let blur = PatternEffectTests.look("gaussianBlur", ["blurRadius": [6]])
        func fixture(_ effects: [Effect]) -> PatternFixture {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60, stagger: count == 3 ? 0.5 : 0))
            fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(count))
            fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))] + effects, cut: true)
            return fixture
        }
        func most(_ a: PatternFixture.Drawn, _ b: PatternFixture.Drawn) -> Float {
            var most: Float = 0
            for y in 24..<(a.height - 24) { for x in 24..<(a.width - 24) { most = max(most, simd_reduce_max(simd_abs(a[x, y] - b[x, y]))) } }
            return most
        }
        var after = fixture([])
        after.effects = [blur]
        let whole = try after.draw(), sharp = try fixture([]).draw()
        #expect(most(try fixture([blur]).draw(), whole) < 0.004)
        #expect(most(sharp, whole) > 0.05)
        // A mask the size of the frame keeps all there is, but makes the
        // picture be shared out.
        let mask = PatternEffectTests.look("rectangleMask", ["maskSize": [2000, 2000], "maskFeather": [0]])
        let shared = try fixture([blur, mask]).draw()
        #expect(most(shared, whole) < 0.02)
        #expect(shared.leastAlpha > 0.99)
    }

    /// Too small to see, it is the average of all its colorings.
    @Test func theAverageCountsThemAll() throws {
        for count in [2, 3] {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(count))
            fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))], cut: true)
            fixture.pattern.offset = CGAffineTransform(scaleX: 0.004, y: 0.004)
            let drawn = try fixture.draw()
            let mean = (0..<count).reduce(Color.zero) { $0 + expected($1) } / Float(count)
            #expect(simd_reduce_max(simd_abs(drawn[100, 70] - mean)) < 0.02, "\(drawn[100, 70]) \(mean)")
        }
    }

    /// A render's key has the colorings in it.
    @Test func theKeyFollowsTheColors() {
        var pattern = PatternFixture(.grid, PatternCell(width: 80, height: 60)).pattern
        let one = pattern.keyText
        pattern.colorings = Array(PatternColoringTests.changes.prefix(2))
        let two = pattern.keyText
        pattern.colorings[1] = PatternColoringTests.changes[2]
        #expect(Set([one, two, pattern.keyText]).count == 3)
    }
}
