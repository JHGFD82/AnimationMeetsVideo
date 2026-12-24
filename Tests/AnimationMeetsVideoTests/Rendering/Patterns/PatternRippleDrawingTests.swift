import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Ripples as they are drawn (docs/pattern-ripples.md):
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
        var known: [PatternInstance: Color] = [:]
        var off: Float = 0, count = 0, low = Color(repeating: 9), high = Color(repeating: -9)
        for y in stride(from: inset, to: drawn.height - inset, by: 3) {
            for x in stride(from: inset, to: drawn.width - inset, by: 3) {
                let place = CGPoint(x: Double(x) + 0.5 - fixture.pattern.center.x, y: Double(y) + 0.5 - fixture.pattern.center.y).applying(toPattern)
                let instance = geometry.instance(at: place)
                guard geometry.depth(of: place.applying(geometry.move(instance).inverted())) > 3 else { continue }
                let wanted = known[instance] ?? color(instance)
                known[instance] = wanted
                off = max(off, simd_reduce_max(simd_abs(drawn[x, y] - wanted)))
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
            // Nor does one that sets nothing.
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

    // MARK: Scale, Turn and Move

    private static func moving(
        _ source: RippleSource = .point, length: Double = 170, phase: Double = 0.3, scale: Double = 1, turn: Double = 0, move: CGVector = .zero
    ) -> PatternRipple {
        var ripple = ripple(source, length: length, phase: phase)
        ripple.change.scale = scale
        ripple.change.turn = turn
        ripple.change.move = move
        return ripple
    }

    /// Worked out apart from the drawing: at each pixel, the color of the
    /// last instance in the table's order whose cell is there, or nothing.
    /// Pixels near an edge are left out. How far off the drawing is, how many
    /// were looked at, and how many of those are gaps, or in several cells.
    private func compared(_ drawn: PatternFixture.Drawn, _ fixture: PatternFixture) -> (off: Float, count: Int, gaps: Int, overlaps: Int) {
        let pattern = fixture.pattern, geometry = fixture.geometry
        let shown = CGRect(x: -160, y: -90, width: 320, height: 180)
        let radius = geometry.cellRadius
        let instances = geometry.instances(touching: shown.insetBy(dx: -250, dy: -250), art: geometry.cellBox, placedBy: pattern.offset).map { instance in
            let change = pattern.ripples.change(of: instance, in: geometry, offset: pattern.offset, center: pattern.rippleCenter)
            let place = change.matrix(about: geometry.cellMiddle).concatenating(geometry.move(instance)).concatenating(pattern.offset)
            let size = Double(hypot(place.a, place.b)), middle = geometry.cellMiddle.applying(place)
            return (middle: middle, reach: radius * size + 3, back: place.inverted(), size: size, color: expected(instance, pattern))
        }
        var off: Float = 0, count = 0, gaps = 0, overlaps = 0
        for y in stride(from: 1, to: drawn.height, by: 4) {
            for x in stride(from: 1, to: drawn.width, by: 4) {
                let place = CGPoint(x: Double(x) + 0.5 - pattern.center.x, y: Double(y) + 0.5 - pattern.center.y)
                let near = instances.filter { Double(hypot($0.middle.x - place.x, $0.middle.y - place.y)) < $0.reach }
                let depths = near.map { geometry.depth(of: place.applying($0.back)) * $0.size }
                guard depths.allSatisfy({ abs($0) > 1.5 }) else { continue }
                let has = depths.indices.filter { depths[$0] > 0 }
                off = max(off, simd_reduce_max(simd_abs(drawn[x, y] - (has.last.map { near[$0].color } ?? .zero))))
                count += 1
                if has.isEmpty { gaps += 1 }
                if has.count > 1 { overlaps += 1 }
            }
        }
        return (off, count, gaps, overlaps)
    }

    /// Instances are where the ripple puts them, at its size and turn, the
    /// layout's order saying which is on top, with nothing in the gaps.
    @Test(arguments: PatternSeamTests.settings, [false, true]) func instancesMove(_ setting: PatternSeamTests.Setting, footage: Bool) throws {
        var fixture = setting.fixture
        fixture.pattern.offset = CGAffineTransform(rotationAngle: 0.3).concatenating(CGAffineTransform(translationX: 11.3, y: -7.6))
        fixture.pattern.rippleCenter = CGPoint(x: 12, y: 7)
        fixture.pattern.ripples = [
            Self.moving(scale: 1.5, turn: 70), Self.moving(.direction, length: 230, scale: 0.4, move: CGVector(dx: 14, dy: 6)),
        ]
        fixture.pattern.ripples[0].change.color = Self.tint
        try cover(&fixture, footage: footage)
        let found = compared(try fixture.draw(), fixture)
        #expect(found.count > 400 && found.gaps > 5 && found.overlaps > 5, "\(found)")
        #expect(found.off < 0.02, "\(found)")
    }

    /// Whatever covered the plane still does as it swells, however little.
    @Test(arguments: PatternSeamTests.settings, [false, true]) func aSwellOpensNoGap(_ setting: PatternSeamTests.Setting, footage: Bool) throws {
        for (index, scale) in [1.00001, 1.0002, 1.003, 1.03, 1.3, 2].enumerated() {
            var fixture = setting.fixture
            fixture.pattern.offset = PatternFixture.moves(6, seed: 11, sizes: 0.6...1.6)[index]
            fixture.pattern.ripples = [Self.moving(length: 130, scale: scale), Self.moving(.random, scale: scale)]
            fixture.pattern.ripples[0].width = 0.7
            try cover(&fixture, footage: footage)
            let drawn = try fixture.draw()
            #expect(drawn.leastAlpha > 0.999 && drawn.greatestAlpha <= 1.0005, "\(scale): \(drawn.leastAlpha)")
        }
    }

    /// The few places, found by a search of 1,150 pictures, where paths a ten
    /// thousandth larger had speckles of 254 in 255 before their resting cells
    /// were joined in (`PlacedInstance.resting`).
    @Test(arguments: [(1, [18, 19, 43]), (2, [9, 47]), (3, [6, 7, 31])] as [(UInt64, [Int])]) func aTinySwellHasNoSpeckles(_ seed: UInt64, _ found: [Int]) throws {
        let moves = PatternFixture.moves(48, seed: seed, sizes: 0.5...1.7)
        for index in found {
            var fixture = PatternFixture(.grid, PatternCell(width: 34, height: 40), size: CGSize(width: 512, height: 512))
            fixture.addShape([PatternFixture.solid(CGSize(width: 200, height: 200))], cut: true)
            fixture.pattern.offset = moves[index]
            fixture.pattern.ripples = [Self.moving(length: 100 + Double(index * 37 % 300), scale: 1.0001)]
            #expect(try fixture.draw().leastAlpha > 0.999, "\(index)")
        }
    }

    /// With waves that leave some at rest, those have no line between them,
    /// though the others open gaps.
    @Test(arguments: [false, true]) func instancesAtRestHaveNoSeam(footage: Bool) throws {
        var fixture = PatternFixture(.hexagon, PatternCell(width: 36, height: 42))
        fixture.pattern.offset = CGAffineTransform(rotationAngle: 0.37)
        fixture.pattern.ripples = [Self.moving(.direction, length: 900, scale: 0.5, turn: 40)]
        fixture.pattern.ripples[0].width = 0.1
        fixture.pattern.ripples[0].angle = 0
        // Across the left quarter of the picture.
        fixture.pattern.ripples[0].phase = 0.822
        try cover(&fixture, footage: footage)
        let drawn = try fixture.draw()
        var least: Float = 1
        for y in 0..<drawn.height { for x in 0..<drawn.width where x > 115 { least = min(least, drawn[x, y].w) } }
        #expect(least > 0.999 && drawn.leastAlpha < 0.01, "\(least) \(drawn.leastAlpha) \((0..<drawn.width).filter { x in (0..<drawn.height).contains { drawn[x, $0].w < 0.999 } })")
    }

    /// An instance from outside the picture comes in where Move brings it,
    /// and one whose place is inside goes out.
    @Test func instancesComeInFromOutside() throws {
        for (footage, cut) in [(false, true), (true, true), (false, false)] {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            let far = CGVector(dx: 400, dy: 0)
            if cut { try cover(&fixture, footage: footage) } else { fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))], cut: false) }
            fixture.pattern.ripples = [Self.moving(.direction, length: 1e9, phase: 0.5, move: far)]
            #expect(try fixture.draw().leastAlpha > 0.999)
        }
    }

    /// Of no size, nothing is drawn, and nothing fails.
    @Test func shrunkToNothingItIsGone() throws {
        for footage in [false, true] {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            try cover(&fixture, footage: footage)
            fixture.pattern.ripples = [Self.moving(.direction, length: 1e9, phase: 0.5, scale: 0)]
            #expect(try fixture.draw().greatestAlpha == 0)
        }
    }

    /// Overhanging art and effects go with the instance.
    @Test func overhangingArtMoves() throws {
        for footage in [false, true] {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            if footage {
                try fixture.addFootage(CGSize(width: 40, height: 40), over: CGRect(x: 20, y: -10, width: 20, height: 20), cut: false) { _, _ in Color(0.8, 0.4, 0.2, 1) }
            } else {
                fixture.addShape([PatternFixture.solid(CGSize(width: 20, height: 20), at: CGPoint(x: 30, y: 0))], cut: false)
            }
            // A quarter turn about the cell's middle and twice the size.
            fixture.pattern.ripples = [Self.moving(.direction, length: 1e9, phase: 0.5, scale: 2, turn: 90)]
            let drawn = try fixture.draw()
            // 60 below the home instance's middle, 40 across: at the next's.
            #expect(drawn[160, 95].w > 0.99 && drawn[145, 95].w > 0.99 && drawn[130, 95].w < 0.01, "\(footage)")
        }
    }

    /// Larger, footage is read from its own pixels, not a smaller size of
    /// them; and a blur sees where the instances have gone.
    @Test func effectsSeeWhereInstancesAre() throws {
        let blur = PatternEffectTests.look("gaussianBlur", ["blurRadius": [6]])
        func fixture(_ effects: [Effect]) -> PatternFixture {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            fixture.pattern.ripples = [Self.moving(scale: 0.5, turn: 45)]
            fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))] + effects, cut: true)
            return fixture
        }
        var after = fixture([])
        after.effects = [blur]
        #expect(most(try fixture([blur]).draw(), try after.draw(), inset: 24) < 0.01)
        let mask = PatternEffectTests.look("rectangleMask", ["maskSize": [2000, 2000], "maskFeather": [0]])
        let found = compared(try fixture([mask]).draw(), fixture([mask]))
        #expect(found.off < 0.02 && found.gaps > 5, "\(found)")
    }

    /// A scroll by a whole stride still ends as it began.
    @Test func aScrollLoopsWithInstancesMoving() throws {
        var fixture = PatternFixture(.pinwheel, PatternCell(width: 60, height: 60))
        fixture.pattern.ripples = [Self.moving(scale: 1.6, turn: 50), Self.moving(.direction, length: 90, move: CGVector(dx: 9, dy: 0))]
        try cover(&fixture, footage: false)
        let before = try fixture.draw(), slide = fixture.geometry.strides.0
        fixture.pattern.offset = CGAffineTransform(translationX: slide.dx, y: slide.dy)
        #expect(most(before, try fixture.draw()) < 0.02)
    }

    /// Too small to see, instances of half the size leave a quarter covered.
    @Test func smallCellsShrinkToo() throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 3, height: 3))
        fixture.addShape([PatternFixture.solid(CGSize(width: 3, height: 3))], cut: true)
        fixture.pattern.ripples = [Self.moving(.direction, length: 1e9, phase: 0.5, scale: 0.5)]
        #expect(abs(try fixture.draw()[100, 70].w - 0.25) < 0.01)
    }

    /// A layer that isn't in the ripple is drawn as if there were none, in
    /// shapes and footage, with an effect placed in the frame too.
    @Test func aLayerCanHoldStill() throws {
        let mask = PatternEffectTests.look("rectangleMask", ["maskSize": [2000, 2000], "maskFeather": [0]])
        for kind in 0..<3 {
            var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
            if kind == 2 {
                fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60)), mask], cut: true)
            } else {
                try cover(&fixture, footage: kind == 1)
            }
            let before = try fixture.draw()
            fixture.pattern.ripples = [Self.moving(scale: 0.5, turn: 40)]
            fixture.pattern.ripples[0].change.color = Self.tint
            fixture.pattern.ripples[0].change.opacity = 0.3
            #expect(try fixture.draw().leastAlpha < 0.01)
            fixture.pattern.stillLayers = [fixture.clips[0].layerID]
            #expect(try fixture.draw().pixels == before.pixels, "\(kind)")
        }
    }
}
