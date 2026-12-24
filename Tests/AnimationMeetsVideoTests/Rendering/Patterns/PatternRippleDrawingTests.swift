import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Ripples of color and Opacity as they are drawn (docs/pattern-ripples.md):
/// each instance as `PatternRipple` has it, whatever its art is made of.
@Suite(.serialized) struct PatternRippleDrawingTests {
    typealias Color = SIMD4<Float>

    private static let color = [0.8, 0.4, 0.2, 1]
    private static let tint = ColorChange(hue: 0, saturation: 100, tint: [0.2, 0.5, 1], amount: 80, brightness: 90)
    private static let dark = ColorChange(hue: 90, saturation: 60, tint: [1, 1, 1], amount: 0, brightness: 40)

    private static func ripple(
        _ source: RippleSource = .point, length: Double = 170, phase: Double = 0.3, color: ColorChange = .none, opacity: Double = 1
    ) -> PatternRipple {
        var ripple = PatternRipple()
        ripple.source = source
        ripple.point = CGPoint(x: 30, y: -20)
        ripple.angle = 35
        ripple.length = length
        ripple.phase = phase
        ripple.change.color = color
        ripple.change.opacity = opacity
        return ripple
    }

    private func covering(_ fixture: PatternFixture) -> CGSize {
        let box = fixture.geometry.cellBox
        return CGSize(width: 2 * max(-box.minX, box.maxX), height: 2 * max(-box.minY, box.maxY))
    }

    /// What instance `instance` of art in `color` should come out as,
    /// premultiplied.
    private func expected(_ instance: PatternInstance, _ pattern: PatternDraw, _ color: [Double] = Self.color) -> Color {
        let change = pattern.ripples.change(of: instance, in: pattern.geometry, offset: pattern.offset, center: pattern.rippleCenter)
        let own = pattern.colorings[pattern.coloring.coloring(of: instance)].applied(to: color)
        let made = change.color.applied(to: own)
        return Color(Float(made[0]), Float(made[1]), Float(made[2]), 1) * Float(change.opacity)
    }

    /// The farthest a pixel well inside a cell is from what it should be, and
    /// how many were looked at.
    private func farthest(
        _ drawn: PatternFixture.Drawn, _ fixture: PatternFixture, inset: Int = 0, _ color: (PatternInstance) -> Color
    ) -> (off: Float, count: Int, spread: Float) {
        let geometry = fixture.geometry, toPattern = fixture.pattern.offset.inverted()
        var off: Float = 0, count = 0, low = Color(repeating: 9), high = Color(repeating: -9)
        for y in stride(from: inset, to: drawn.height - inset, by: 3) {
            for x in stride(from: inset, to: drawn.width - inset, by: 3) {
                let place = CGPoint(x: Double(x) + 0.5 - fixture.pattern.center.x, y: Double(y) + 0.5 - fixture.pattern.center.y).applying(toPattern)
                let instance = geometry.instance(at: place)
                guard geometry.depth(of: place.applying(geometry.move(instance).inverted())) > 3 else { continue }
                off = max(off, simd_reduce_max(simd_abs(drawn[x, y] - color(instance))))
                low = simd_min(low, drawn[x, y])
                high = simd_max(high, drawn[x, y])
                count += 1
            }
        }
        return (off, count, simd_reduce_max(high - low))
    }

    private func cover(_ fixture: inout PatternFixture, footage: Bool) throws {
        let size = covering(fixture)
        if footage {
            let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            try fixture.addFootage(CGSize(width: 200, height: 160), over: rect, cut: true) { _, _ in Color(0.8, 0.4, 0.2, 1) }
        } else {
            fixture.addShape([PatternFixture.solid(size)], cut: true)
        }
    }

    private func most(_ a: PatternFixture.Drawn, _ b: PatternFixture.Drawn, inset: Int = 0) -> Float {
        var most: Float = 0
        for y in inset..<(a.height - inset) {
            for x in inset..<(a.width - inset) { most = max(most, simd_reduce_max(simd_abs(a[x, y] - b[x, y]))) }
        }
        return most
    }

    // MARK: Colors and Opacity

    /// Colors ripple and what covered the plane still does, in every layout,
    /// with colorings of its own beneath and two ripples at once.
    @Test(arguments: PatternSeamTests.settings, [false, true]) func colorsRippleWithoutASeam(_ setting: PatternSeamTests.Setting, footage: Bool) throws {
        var fixture = setting.fixture
        fixture.pattern.colorings = Array(PatternColoringTests.changes.prefix(2))
        fixture.pattern.offset = PatternFixture.moves(1, seed: 5, sizes: 1...1.3)[0]
        fixture.pattern.rippleCenter = CGPoint(x: 12, y: 7)
        fixture.pattern.ripples = [Self.ripple(color: Self.tint), Self.ripple(.random, color: Self.dark)]
        try cover(&fixture, footage: footage)
        let drawn = try fixture.draw()
        #expect(drawn.leastAlpha > 0.999 && drawn.greatestAlpha <= 1.0005)
        let found = farthest(drawn, fixture) { expected($0, fixture.pattern) }
        #expect(found.count > 1000 && found.spread > 0.1)
        #expect(found.off < 0.01, "\(found.off)")
    }

    /// Fading, each instance is as see-through as its strength says, and
    /// there is nothing beside it in the gaps an invisible one leaves.
    @Test(arguments: PatternSeamTests.settings, [false, true]) func instancesFade(_ setting: PatternSeamTests.Setting, footage: Bool) throws {
        var fixture = setting.fixture
        fixture.pattern.offset = PatternFixture.moves(1, seed: 5, sizes: 1...1.3)[0]
        fixture.pattern.ripples = [Self.ripple(.direction, color: Self.tint, opacity: 0)]
        try cover(&fixture, footage: footage)
        let found = farthest(try fixture.draw(), fixture) { expected($0, fixture.pattern) }
        #expect(found.count > 1000 && found.spread > 0.3)
        #expect(found.off < 0.01, "\(found.off)")
    }

    /// Where they all fade alike there is no line between them.
    @Test(arguments: PatternSeamTests.settings, [false, true]) func alikeTheyFadeWithoutALine(_ setting: PatternSeamTests.Setting, footage: Bool) throws {
        var fixture = setting.fixture
        fixture.pattern.offset = PatternFixture.moves(1, seed: 5, sizes: 1...1.3)[0]
        fixture.pattern.ripples = [Self.ripple(.direction, length: 1e9, phase: 0.5, opacity: 0.4)]
        try cover(&fixture, footage: footage)
        let drawn = try fixture.draw()
        #expect(drawn.leastAlpha > 0.396 && drawn.greatestAlpha < 0.404, "\(drawn.leastAlpha) \(drawn.greatestAlpha)")
    }

    /// Art of several shapes fades as one: what is under stays hidden. And
    /// it shows the neighbor it lies over by as much as it has faded.
    @Test func overhangingArtFadesWhole() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        let square = PatternFixture.solid(CGSize(width: 40, height: 40), at: CGPoint(x: 20, y: 0), [1, 0, 0, 1])
        let over = PatternFixture.solid(CGSize(width: 20, height: 20), at: CGPoint(x: 20, y: 0), [0, 1, 0, 1])
        fixture.addShape([square, over], cut: false)
        let whole = try fixture.draw()[180, 90]
        #expect(simd_reduce_max(simd_abs(whole - Color(0, 1, 0, 1))) < 0.001)
        fixture.pattern.ripples = [Self.ripple(.direction, length: 1e9, phase: 0.5, opacity: 0.5)]
        #expect(simd_reduce_max(simd_abs(try fixture.draw()[180, 90] - Color(0, 0.5, 0, 0.5))) < 0.002)

        // One wide enough to lie half over the next.
        fixture.clips = []
        fixture.addShape([PatternFixture.solid(CGSize(width: 120, height: 20), [1, 0, 0, 1])], cut: false)
        #expect(abs(try fixture.draw()[160, 90].w - 0.5) < 0.002)
        #expect(abs(try fixture.draw()[200, 90].w - 0.75) < 0.002)
    }

    // MARK: What it leaves alone

    /// At rest a ripple changes nothing, to the bit, but where it makes the
    /// art be drawn another way.
    @Test func atRestNothingChanges() throws {
        for footage in [false, true] {
            var fixture = PatternFixture(.pinwheel, PatternCell(width: 60, height: 60))
            try cover(&fixture, footage: footage)
            let before = try fixture.draw()
            fixture.pattern.ripples = [Self.ripple(color: Self.tint, opacity: 0.2)]
            fixture.pattern.ripples[0].amount = 0
            #expect(most(before, try fixture.draw()) < 0.002)
            // Nor do those not drawn yet, or one that sets nothing.
            fixture.pattern.ripples = [Self.ripple()]
            #expect(try fixture.draw().pixels == before.pixels)
        }
    }

    /// A layer that keeps its colors keeps them in a ripple, but fades.
    @Test func aLayerCanKeepItsColors() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        try cover(&fixture, footage: false)
        fixture.pattern.plainLayers = [fixture.clips[0].layerID]
        fixture.pattern.ripples = [Self.ripple(color: Self.tint, opacity: 0.5)]
        var plain = fixture.pattern
        plain.ripples[0].change.color = .none
        let found = farthest(try fixture.draw(), fixture) { expected($0, plain) }
        #expect(found.off < 0.005 && found.spread > 0.2)
    }

    /// A grade is of the art, before the ripple's color.
    @Test func aGradeComesFirst() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60)), PatternEffectTests.look("invert")], cut: true)
        let plain = try fixture.draw()[160, 90]
        fixture.pattern.ripples = [Self.ripple(color: Self.dark)]
        let graded = [Double(plain.x), Double(plain.y), Double(plain.z), 1]
        #expect(farthest(try fixture.draw(), fixture) { expected($0, fixture.pattern, graded) }.off < 0.01)
    }

    // MARK: Effects, loops, small cells

    /// A blur runs the rippled neighbors into each other; one with a place in
    /// the frame, a mask, is every instance's own, once.
    @Test func effectsSeeTheRipple() throws {
        let blur = PatternEffectTests.look("gaussianBlur", ["blurRadius": [6]])
        func fixture(_ effects: [Effect]) -> PatternFixture {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            fixture.pattern.ripples = [Self.ripple(color: Self.tint, opacity: 0.4)]
            fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))] + effects, cut: true)
            return fixture
        }
        var after = fixture([])
        after.effects = [blur]
        #expect(most(try fixture([blur]).draw(), try after.draw(), inset: 24) < 0.01)
        let mask = PatternEffectTests.look("rectangleMask", ["maskSize": [2000, 2000], "maskFeather": [0]])
        let masked = fixture([mask])
        let found = farthest(try masked.draw(), masked) { expected($0, masked.pattern) }
        #expect(found.off < 0.01 && found.spread > 0.2, "\(found.off)")
    }

    /// Slid by a whole stride, the wave stays where it is and the picture is
    /// what it was: a scroll loops.
    @Test func aScrollLoopsAsItIsDrawn() throws {
        var fixture = PatternFixture(.pinwheel, PatternCell(width: 60, height: 60))
        fixture.pattern.ripples = [Self.ripple(color: Self.tint, opacity: 0.3), Self.ripple(.direction, length: 90, color: Self.dark)]
        try cover(&fixture, footage: false)
        let before = try fixture.draw(), slide = fixture.geometry.strides.0
        fixture.pattern.offset = CGAffineTransform(translationX: slide.dx, y: slide.dy)
        #expect(most(before, try fixture.draw()) < 0.02)
        // (Half a stride puts a turned instance where each was.)
        fixture.pattern.offset = CGAffineTransform(translationX: slide.dx / 4, y: slide.dy / 4)
        #expect(most(before, try fixture.draw()) > 0.05)
    }

    /// Too small to see its cells, a pattern still shows its waves, where
    /// they are and as strong. Random is the mean of all its moments.
    @Test func wavesShowInCellsTooSmallToSee() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 3, height: 3))
        fixture.pattern.rippleCenter = CGPoint(x: 9, y: -4)
        fixture.pattern.offset = CGAffineTransform(rotationAngle: 0.2)
        fixture.pattern.ripples = [
            Self.ripple(color: Self.tint, opacity: 0.4), Self.ripple(.direction, length: 230, color: Self.dark),
        ]
        fixture.addShape([PatternFixture.solid(CGSize(width: 3, height: 3))], cut: true)
        let drawn = try fixture.draw()
        var off: Float = 0
        for y in stride(from: 4, to: 176, by: 7) {
            for x in stride(from: 4, to: 316, by: 7) {
                let place = CGPoint(x: Double(x) + 0.5 - 160, y: Double(y) + 0.5 - 90).applying(fixture.pattern.offset.inverted())
                off = max(off, simd_reduce_max(simd_abs(drawn[x, y] - expected(fixture.geometry.instance(at: place), fixture.pattern))))
            }
        }
        // An instance's middle is up to two pixels from the pixel.
        #expect(off < 0.06, "\(off)")

        fixture.pattern.ripples = [Self.ripple(.random, opacity: 0)]
        fixture.pattern.ripples[0].width = 0.6
        #expect(abs(try fixture.draw()[100, 70].w - 0.7) < 0.01)
    }
}
