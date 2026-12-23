import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Effects inside a pattern work on its instances together from the first
/// that reads past its own pixel (docs/pattern-designer.md, "Effects inside
/// a pattern").
@Suite(.serialized) struct PatternEffectTests {
    typealias Color = SIMD4<Float>

    private static func look(_ id: String, _ values: [String: [Double]] = [:]) -> Effect {
        PatternFixture.effect(EffectKind(package: id), Dictionary(uniqueKeysWithValues: values.map { (ControlKind(package: id, control: $0.key), $0.value) }))
    }

    private static let blur = look("gaussianBlur", ["blurRadius": [6]])

    private func distance(_ a: PatternFixture.Drawn, _ b: PatternFixture.Drawn, inset: Int = 0) -> Float {
        var most: Float = 0
        for y in inset..<(a.height - inset) { for x in inset..<(a.width - inset) { most = max(most, simd_reduce_max(simd_abs(a[x, y] - b[x, y]))) } }
        return most
    }

    /// A background and a spot off its middle, both cut.
    private func spotted(_ setting: PatternSeamTests.Setting, effects: [Effect] = []) -> PatternFixture {
        var fixture = setting.fixture
        let box = fixture.geometry.cellBox
        fixture.addShape([
            PatternFixture.solid(CGSize(width: 2 * max(-box.minX, box.maxX), height: 2 * max(-box.minY, box.maxY)), [0.2, 0.3, 0.6, 1]),
            PatternFixture.ellipse(CGSize(width: 26, height: 14), at: CGPoint(x: 9, y: 5), [0.9, 0.5, 0.1, 1]),
        ] + effects, cut: true)
        return fixture
    }

    /// A blurred background is as opaque as a sharp one, whichever way it
    /// lies.
    @Test(arguments: PatternSeamTests.settings) func aBlurredBackgroundIsWhole(_ setting: PatternSeamTests.Setting) throws {
        for (index, move) in ([.identity] + PatternFixture.moves(4, seed: 31, sizes: 0.5...2)).enumerated() {
            var fixture = spotted(setting, effects: [Self.blur])
            fixture.pattern.offset = move
            let drawn = try fixture.draw()
            // A half float's last bit less, as Core Image's blur leaves any
            // opaque picture.
            #expect(drawn.leastAlpha > 0.999 && drawn.greatestAlpha <= 1, "\(index): \(drawn.leastAlpha)...\(drawn.greatestAlpha)")
        }
    }

    /// Blurred inside, it is the picture of the pattern blurred: what is
    /// read across a cell's edge is the neighbor, turned or flipped as it
    /// is.
    @Test(arguments: PatternSeamTests.settings) func aBlurReadsTheNeighbors(_ setting: PatternSeamTests.Setting) throws {
        let inside = try spotted(setting, effects: [Self.blur]).draw()
        var after = spotted(setting)
        after.effects = [Self.blur]
        let whole = try after.draw(), plain = try spotted(setting).draw()
        #expect(distance(inside, whole, inset: 24) < 0.004)
        #expect(distance(inside, plain, inset: 24) > 0.1)
    }

    /// Glow keeps the picture as it reached it, the instanced one, and
    /// lights the neighbors from it.
    @Test(arguments: PatternSeamTests.settings) func aGlowReadsTheNeighbors(_ setting: PatternSeamTests.Setting) throws {
        let glow = Self.look("glow", ["glowThreshold": [30], "glowRadius": [8]])
        let inside = try spotted(setting, effects: [glow]).draw()
        var after = spotted(setting)
        after.effects = [glow]
        let whole = try after.draw(), plain = try spotted(setting).draw()
        #expect(distance(inside, whole, inset: 40) < 0.004)
        #expect(distance(inside, plain, inset: 40) > 0.02)
    }

    /// A vignette above a blur is part of the art; one below it is still
    /// each instance's own.
    @Test func whatHasAPlaceIsEachInstancesOwn() throws {
        let vignette = Self.look("vignette", ["vignetteSize": [10], "vignetteFeather": [20]])
        for (layout, cell) in [(PatternLayout.grid, PatternCell(width: 80, height: 60)), (.mirror, PatternCell(width: 80, height: 60)), (.halfTurn, PatternCell(width: 80, height: 60))] {
            let setting = PatternSeamTests.Setting(name: layout.name, layout: layout, cell: cell)
            let drawn = try spotted(setting, effects: [Self.blur, vignette]).draw()
            #expect(drawn.leastAlpha > 0.999)
            // The same in every cell, and darker at its sides than its middle.
            for (dx, dy) in [(0, 0), (20, 10), (-30, -20)] {
                let image = layout == .mirror ? 239 - dx : 240 + dx
                #expect(simd_reduce_max(simd_abs(drawn[160 + dx, 90 + dy] - drawn[image, 90 + dy])) < 0.01, "\(layout) \(dx) \(dy)")
            }
            let middle = drawn[160 - 10, 90 - 10].z, side = drawn[160 - 38, 90].z
            #expect(side < middle * 0.8, "\(layout): \(side) \(middle)")
        }
    }

    /// A mask below a blur cuts each instance in its own place.
    @Test(arguments: [false, true]) func aMaskBelowABlurIsEachInstancesOwn(cut: Bool) throws {
        var mask = Effect(kind: .pathMask)
        let square = [CGPoint(x: -20, y: -15), CGPoint(x: 0, y: -15), CGPoint(x: 0, y: 15), CGPoint(x: -20, y: 15)]
        let index = mask.controls.firstIndex { $0.kind == .path }!
        mask.controls[index].setPath(FreePath(vertices: square.map { FreePath.Vertex($0) }, closed: true), at: .zero)
        mask.controls[index].enabled = true
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60, stagger: 0.5))
        fixture.addShape([PatternFixture.solid(CGSize(width: 50, height: 40)), Self.look("gaussianBlur", ["blurRadius": [2]]), mask], cut: cut)
        let drawn = try fixture.draw()
        for (x, y) in [(160, 90), (240, 90), (200, 30), (120, 150)] {
            #expect(drawn[x - 10, y].w > 0.98, "\(x) \(y)")
            #expect(drawn[x + 8, y].w < 0.02 && drawn[x - 24, y].w < 0.02, "\(x) \(y)")
        }
    }

    /// Art overhanging a neighbor blends with the neighbor's background.
    @Test(arguments: [0.0, 25]) func blendingReadsTheNeighborsBackground(turn: Double) throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.pattern.offset = CGAffineTransform(rotationAngle: turn * .pi / 180)
        var multiply = Effect(kind: .blending)
        multiply.controls[multiply.controls.firstIndex { $0.kind == .mode }!].choice = BlendMode.multiply.rawValue
        for index in multiply.controls.indices { multiply.controls[index].enabled = true }
        fixture.addShape([PatternFixture.solid(CGSize(width: 40, height: 20), at: CGPoint(x: 40, y: 0), [0.5, 0.5, 0.5, 1]), multiply], cut: false)
        fixture.addShape([
            PatternFixture.solid(CGSize(width: 80, height: 60), [0.8, 0.8, 0.8, 1]), PatternFixture.solid(CGSize(width: 40, height: 60), at: CGPoint(x: -20, y: 0), [0.4, 0.4, 0.4, 1]),
        ], cut: true)
        let drawn = try fixture.draw()
        #expect(drawn.leastAlpha == 1)
        func at(_ x: Double, _ y: Double) -> Float {
            let point = CGPoint(x: x, y: y).applying(fixture.pattern.offset)
            return drawn[Int((160 + point.x).rounded()), Int((90 + point.y).rounded())].x
        }
        // Over its own cell's right half, and over the next one's left.
        #expect(abs(at(30, 0) - 0.4) < 0.01 && abs(at(50, 0) - 0.2) < 0.01, "\(at(30, 0)) \(at(50, 0))")
        #expect(abs(at(-50, 0) - 0.4) < 0.01 && abs(at(-30, 0) - 0.2) < 0.01)
    }

    /// An adjustment's effects work on the instanced layers it reaches.
    @Test(arguments: PatternSeamTests.settings) func anAdjustmentReadsTheNeighbors(_ setting: PatternSeamTests.Setting) throws {
        func adjusted(_ fixture: PatternFixture, reachesAll: Bool) throws -> PatternFixture {
            var fixture = fixture
            var clip = fixture.clips[0]
            clip.layerID = UUID()
            clip.content = .adjustment(AdjustmentDraw(reachedLayerIDs: reachesAll ? [] : [fixture.clips[0].layerID], reachesAll: reachesAll))
            clip.stack = ClipStack(effects: [Self.blur], center: CGPoint(x: 160, y: 90))
            fixture.clips = try DrawClip.assembled([clip] + fixture.clips)
            return fixture
        }
        var after = spotted(setting)
        after.effects = [Self.blur]
        let whole = try after.draw()
        for reachesAll in [true, false] {
            let drawn = try adjusted(spotted(setting), reachesAll: reachesAll).draw()
            #expect(distance(drawn, whole, inset: 24) < 0.004, "\(reachesAll)")
        }
    }

    /// A mask layer that overhangs cuts across the cell's edge; one cut to
    /// the cell stops there.
    @Test(arguments: [false, true]) func aLayerMaskReachesAsItsLayerDoes(cut: Bool) throws {
        var fixture = PatternFixture(.grid, PatternCell(width: 80, height: 60))
        fixture.addShape([PatternFixture.solid(CGSize(width: 80, height: 60))], cut: true)
        fixture.addShape([PatternFixture.solid(CGSize(width: 40, height: 20), at: CGPoint(x: 40, y: 0), [1, 1, 1, 1])], cut: cut)
        var masked = fixture.clips[0]
        masked.content = .masked(MaskedDraw(clips: [fixture.clips[0]], mask: [fixture.clips[1]], mode: .alpha, maskID: fixture.clips[1].layerID))
        fixture.clips = [masked]
        let drawn = try fixture.draw()
        #expect(drawn[160 + 30, 90].w == 1 && drawn[160 - 50, 90].w == 1)
        #expect(drawn[160 - 30, 90].w == (cut ? 0 : 1) && drawn[160 + 50, 90].w == (cut ? 0 : 1))
        #expect(drawn[160, 90].w == 0 && drawn[160 + 30, 60].w == 0)
    }

    /// Drawn under a clip that is turned, it is the same picture turned.
    @Test func aTurnedPatternsBlurIsAsLarge() throws {
        let setting = PatternSeamTests.settings[1]
        var turned = spotted(setting, effects: [Self.blur])
        turned.pattern.offset = CGAffineTransform(rotationAngle: .pi / 2)
        var after = spotted(setting)
        after.pattern.offset = turned.pattern.offset
        after.effects = [Self.blur]
        #expect(try distance(turned.draw(), after.draw(), inset: 24) < 0.02)
    }

    /// Too small to see, it is its average still.
    @Test func aBlurredPatternFadesToItsAverageToo() throws {
        var fixture = spotted(PatternSeamTests.settings[0], effects: [Self.blur])
        fixture.pattern.offset = CGAffineTransform(scaleX: 0.05, y: 0.05)
        var plain = spotted(PatternSeamTests.settings[0])
        plain.pattern.offset = fixture.pattern.offset
        #expect(try distance(fixture.draw(), plain.draw()) < 0.002)
    }

    /// The effects panel draws the line where the compositor instances.
    @Test func thePanelsLineIsTheCompositors() {
        var off = Self.look("gaussianBlur")
        off.enabled = false
        let marked = Effect(kind: .transform)
        var against = Effect(kind: .blending)
        against.controls[against.controls.firstIndex { $0.kind == .mode }!].choice = BlendMode.screen.rawValue
        for index in against.controls.indices { against.controls[index].enabled = true }
        var below = against
        against.against = marked.id
        let grade = Self.look("sepia"), glow = Self.look("glow"), feedback = Self.look("feedback"), plain = PatternFixture.transform(opacity: 50)
        below.id = UUID()
        for (effects, line) in [
            ([grade, off], nil), ([plain, grade, Self.blur, grade], 2), ([off, glow], 1), ([marked, against], nil), ([plain, below, glow], 1),
            ([glow, feedback, Self.blur], 2), ([glow, feedback], nil),
        ] as [([Effect], Int?)] {
            var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
            clip.effects = effects
            #expect(clip.instancingEffect == line.map { effects[$0].id })
            // As many steps above it as the compositor draws there.
            let steps = ClipStack(effects: effects).resolve(atRoot: .zero).steps
            let above = line.map { ClipStack(effects: Array(effects[..<$0])).resolve(atRoot: .zero).steps.count }
            #expect(steps.instancingStep == above)
        }
    }

    /// Where a stack's layer is instanced.
    @Test func theLineIsBeforeTheFirstThatReadsAround() {
        let place = ResolvedStep.place(matrix: .identity, opacity: 0.5)
        func step(_ id: String) -> ResolvedStep { .look(LookStep(Effect(kind: EffectKind(package: id)), at: .zero)!) }
        #expect([place, step("sepia"), step("vignette")].instancingStep == nil)
        #expect([place, step("sepia"), step("gaussianBlur"), step("sepia")].instancingStep == 2)
        #expect([place, .blend(mode: .multiply, amount: 1, against: UUID())].instancingStep == nil)
        #expect([.blend(mode: .multiply, amount: 1, against: nil), step("glow")].instancingStep == 0)
        // Feedback draws each instance's own art at other moments.
        #expect([step("gaussianBlur"), step("feedback"), step("glow")].instancingStep == 2)
    }
}
