import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What a masked layer looks like (docs/layer-masks.md).
@Suite struct LayerMaskDrawingTests {
    private let red = SIMD4<Float>(0.8, 0.1, 0.2, 1), blue = SIMD4<Float>(0.2, 0.3, 0.9, 1)

    /// Track 1 is red, 2 blue, 3 the mask, 4 solid white.
    private func harness(mask: (Double, Double) -> SIMD4<Float>) throws -> CompositorHarness {
        var harness = CompositorHarness()
        try harness.addSolid(track: 1, red)
        try harness.addSolid(track: 2, blue)
        try harness.addPicture(track: 3, mask)
        try harness.addSolid(track: 4, SIMD4(1, 1, 1, 1))
        return harness
    }

    private func masked(_ clips: [DrawClip], by mask: [DrawClip], _ mode: MatteMode = .alpha, layer: UUID = UUID()) -> DrawClip {
        DrawClip(
            content: .masked(MaskedDraw(clips: clips, mask: mask, mode: mode, maskID: UUID())), stack: .none,
            range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), owner: UUID(), layerID: layer
        )
    }

    private let darker: Effect = {
        var effect = Effect(kind: .color, controls: [EffectControl(kind: .exposure)])
        effect.controls[0].number = AnimatedValue(ComponentValue(values: [-1]))
        return effect
    }()

    private func blending(_ mode: BlendMode) -> Effect {
        var effect = Effect(kind: .blending)
        effect.controls[0].blendMode = mode
        return effect
    }

    private func opacity(_ amount: Double) -> Effect {
        var effect = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
        effect.controls[0].number = AnimatedValue(ComponentValue(values: [amount]))
        return effect
    }

    private func same(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>], tolerance: Float = 0.002) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { close($0, $1, tolerance: tolerance) }
    }

    @Test func eachModeKeepsItsPart() throws {
        // Left: half-clear white. Right: opaque black.
        let harness = try harness { x, _ in x < 0.5 ? SIMD4(1, 1, 1, 0.5) : SIMD4(0, 0, 0, 1) }
        let expected: [MatteMode: (Float, Float)] = [
            .alpha: (0.5, 1), .invertedAlpha: (0.5, 0), .luma: (0.5, 0), .invertedLuma: (0.5, 1),
        ]
        for mode in MatteMode.allCases {
            let frame = try harness.draw([
                masked([CompositorHarness.clip(track: 1)], by: [CompositorHarness.clip(track: 3)], mode),
                CompositorHarness.clip(track: 2),
            ])
            let (left, right) = try #require(expected[mode])
            #expect(close(harness.pixel(frame, x: 3, y: 4), blue * (1 - left) + red * left, tolerance: 0.004), "\(mode)")
            #expect(close(harness.pixel(frame, x: 12, y: 4), blue * (1 - right) + red * right, tolerance: 0.004), "\(mode)")
        }
    }

    @Test(arguments: BlendMode.allCases) func aMaskThatCoversEverythingChangesNothing(mode: BlendMode) throws {
        let harness = try harness { _, _ in SIMD4(1, 1, 1, 1) }
        let clip = CompositorHarness.clip(track: 1, effects: [blending(mode)])
        let under = CompositorHarness.clip(track: 2)
        let plain = try harness.draw([clip, under])
        #expect(same(try harness.draw([masked([clip], by: [CompositorHarness.clip(track: 3)]), under]), plain))
        #expect(same(try harness.draw([masked([clip], by: [CompositorHarness.clip(track: 3)], .luma), under]), plain))
        // Covering half, it is as unmasked there and as without the layer
        // in the other half.
        let half = try self.harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        let frame = try half.draw([masked([clip], by: [CompositorHarness.clip(track: 3)]), under])
        #expect(close(half.pixel(frame, x: 3, y: 4), harness.pixel(plain, x: 3, y: 4), tolerance: 0.002))
        #expect(close(half.pixel(frame, x: 12, y: 4), blue, tolerance: 0.002))
    }

    @Test func aMaskLimitsWhereAnAdjustmentAdjusts() throws {
        let harness = try harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        let a = UUID(), b = UUID()
        let stack = [
            CompositorHarness.clip(track: 1, effects: [opacity(50)], layer: a), CompositorHarness.clip(track: 2, layer: b),
        ]
        for reach in [nil, [a]] as [Set<UUID>?] {
            let adjustment = CompositorHarness.adjustment(effects: [darker], reaching: reach)
            let plain = try harness.draw(stack), adjusted = try harness.draw([adjustment] + stack)
            #expect(!same(plain, adjusted, tolerance: 0.05))
            let frame = try harness.draw([masked([adjustment], by: [CompositorHarness.clip(track: 3)])] + stack)
            #expect(close(harness.pixel(frame, x: 3, y: 4), harness.pixel(adjusted, x: 3, y: 4), tolerance: 0.003))
            #expect(close(harness.pixel(frame, x: 12, y: 4), harness.pixel(plain, x: 12, y: 4), tolerance: 0.003))
        }
    }

    @Test func anAdjustmentOverAMaskedLayerAdjustsItAsItIsCut() throws {
        let harness = try harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        let layer = UUID()
        let cut = masked([CompositorHarness.clip(track: 1, layer: layer)], by: [CompositorHarness.clip(track: 3)], layer: layer)
        let under = CompositorHarness.clip(track: 2)
        let frame = try harness.draw([CompositorHarness.adjustment(effects: [darker], reaching: [layer]), cut, under])
        #expect(close(harness.pixel(frame, x: 12, y: 4), blue, tolerance: 0.003))
        #expect(!close(harness.pixel(frame, x: 3, y: 4), red, tolerance: 0.1))
    }

    @Test func blendingOnTheMaskReadsNothingAndItsEffectsCount() throws {
        let harness = try harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        func frame(_ effects: [Effect]) throws -> [SIMD4<Float>] {
            try harness.draw([
                masked([CompositorHarness.clip(track: 1)], by: [CompositorHarness.clip(track: 3, effects: effects)]),
                CompositorHarness.clip(track: 2),
            ])
        }
        #expect(same(try frame([blending(.multiply)]), try frame([])))
        let faded = try frame([opacity(50)])
        #expect(close(harness.pixel(faded, x: 3, y: 4), (red + blue) / 2, tolerance: 0.004))
        var move = Effect(kind: .transform, controls: [EffectControl(kind: .position)])
        move.controls[0].number = AnimatedValue(ComponentValue(values: [8, 0]))
        let moved = try frame([move])
        #expect(close(harness.pixel(moved, x: 3, y: 4), blue) && close(harness.pixel(moved, x: 12, y: 4), red))
    }

    @Test func aMaskCanBeMasked() throws {
        let harness = try harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        let cutting = masked([CompositorHarness.clip(track: 4)], by: [CompositorHarness.clip(track: 3)])
        let frame = try harness.draw([masked([CompositorHarness.clip(track: 1)], by: [cutting]), CompositorHarness.clip(track: 2)])
        #expect(close(harness.pixel(frame, x: 3, y: 4), red) && close(harness.pixel(frame, x: 12, y: 4), blue))
    }

    @Test func inAPassThroughTimelineTheMaskMovesWithTheLayerAndFadesOnce() throws {
        let harness = try harness { x, _ in SIMD4(1, 1, 1, x < 0.5 ? 1 : 0) }
        var effect = Effect(kind: .transform, controls: [EffectControl(kind: .position), EffectControl(kind: .opacity)])
        effect.controls[0].number = AnimatedValue(ComponentValue(values: [4, 0]))
        effect.controls[1].number = AnimatedValue(ComponentValue(values: [50]))
        for passThrough in [true, false] {
            let nested = CompositorHarness.group(
                [masked([CompositorHarness.clip(track: 1)], by: [CompositorHarness.clip(track: 3)])],
                effects: [effect], passThrough: passThrough
            )
            let frame = try harness.draw([nested, CompositorHarness.clip(track: 2)])
            #expect(close(harness.pixel(frame, x: 2, y: 4), blue))
            #expect(close(harness.pixel(frame, x: 8, y: 4), (red + blue) / 2, tolerance: 0.004))
            #expect(close(harness.pixel(frame, x: 13, y: 4), blue))
        }
    }

    // MARK: Through a project

    private let time = CMTime(value: 1, timescale: 2)

    /// A gray clip at the bottom, a white Solid over it, and over that a
    /// box covering the middle half of the frame each way; and how the
    /// gray looks.
    private func scene() async throws -> (DrawingFixture, white: UUID, box: (layerID: UUID, clipID: UUID), gray: Int) {
        var fixture = try DrawingFixture()
        fixture.project.updateTimeline(fixture.timelineID) { $0.layers = [] }
        let gray = try fixture.addShape(.solid)
        fixture.setControl(.solidColor, [0.4, 0.4, 0.4, 1], ofClip: gray.clipID)
        let level = try await levels(fixture, at: time).middle
        let white = try fixture.addShape(.solid)
        let box = try fixture.addShape(.rectangle)
        return (fixture, white.layerID, box, level)
    }

    private func levels(_ fixture: DrawingFixture, at time: CMTime) async throws -> (middle: Int, corner: Int) {
        let composed = try await fixture.build()
        return (try await grayLevel(of: composed, at: time), try await grayLevel(of: composed, at: time, x: 0.05, y: 0.05))
    }

    @Test func aLayerCutsTheOneBelowAndIsNotDrawnItself() async throws {
        var (fixture, white, box, gray) = try await scene()
        defer { fixture.cleanUp() }
        let t = fixture.timelineID
        fixture.setControl(.fill, [0, 0, 0, 1], ofClip: box.clipID)
        fixture.project.setMaskSource(.above, ofLayer: white, in: t)
        #expect(fixture.project.timeline(id: t)?.layer(id: white)?.mask?.mode == .alpha)
        var seen = try await levels(fixture, at: time)
        #expect(seen.middle > 250 && abs(seen.corner - gray) < 4)
        // Also Show draws the black box over what it cut.
        fixture.project.setShowsAsMask(true, ofLayer: box.layerID, in: t)
        seen = try await levels(fixture, at: time)
        #expect(seen.middle < 5 && abs(seen.corner - gray) < 4)
        fixture.project.setShowsAsMask(false, ofLayer: box.layerID, in: t)
        // Hidden, it cuts nothing.
        fixture.project.setLayerHidden(true, box.layerID, in: t)
        seen = try await levels(fixture, at: time)
        #expect(seen.middle > 250 && seen.corner > 250)
    }

    @Test func whereTheMaskHasNoClipTheLayerIsGoneOrWhole() async throws {
        var (fixture, white, box, gray) = try await scene()
        defer { fixture.cleanUp() }
        let t = fixture.timelineID
        fixture.project.setMaskSource(.above, ofLayer: white, in: t)
        fixture.project.editClip(box.clipID, in: t) { $0.trimEnd = CMTime(value: 1, timescale: 1) }
        let after = CMTime(value: 3, timescale: 2)
        #expect(try await levels(fixture, at: time).middle > 250)
        #expect(abs(try await levels(fixture, at: after).middle - gray) < 4)
        fixture.project.updateLayer(white, in: t) { $0.mask?.mode = .invertedAlpha }
        #expect(abs(try await levels(fixture, at: time).middle - gray) < 4)
        #expect(try await levels(fixture, at: after).middle > 250)
    }

    @Test func aTransitionDrawnFromTwoPicturesIsCutAsAWhole() async throws {
        var (fixture, white, box, gray) = try await scene()
        defer { fixture.cleanUp() }
        let t = fixture.timelineID
        fixture.project.updateLayer(white, in: t) { layer in
            layer.clips[0].transitionIn = ClipTransition(kind: .dipToColor, duration: CMTime(value: 1, timescale: 1))
        }
        var plain = fixture
        plain.project.deleteLayer(box.layerID, in: t)
        for quarter in 1...3 {
            let time = CMTime(value: Int64(quarter), timescale: 4)
            let unmasked = try await levels(plain, at: time)
            var cut = fixture
            cut.project.setMaskSource(.above, ofLayer: white, in: t)
            let seen = try await levels(cut, at: time)
            #expect(abs(seen.middle - unmasked.middle) < 3 && abs(seen.corner - gray) < 4)
        }
    }

    @Test func oneMaskCutsSeveralLayersAndCountsInKeysTracksAndMemory() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let t = fixture.timelineID
        let low = try await fixture.addClip(luma: 120), high = try await fixture.addClip(luma: 200)
        let mask = try await fixture.addClip(luma: 235)
        let plain = try await fixture.build()
        for layer in [low, high] { fixture.project.setMask(LayerMask(source: .layer(mask.layerID), mode: .luma), ofLayer: layer.layerID, in: t) }
        let composed = try await fixture.build()
        let segment = try #require(composed.segments.first)
        #expect(segment.needsRender && segment.clipIDs == [low.clipID, high.clipID, mask.clipID])
        #expect(segment.key != plain.segments.first?.key)
        let stretch = try #require(composed.videoComposition?.instructions.first as? LayeredInstruction)
        #expect(Set(stretch.clips.flatMap(\.allTrackIDs)).count == 3)
        guard case .masked(let first) = stretch.clips[0].content, case .masked(let second) = stretch.clips[1].content else {
            Issue.record("The layers aren't drawn through their mask.")
            return
        }
        #expect(first.maskID == second.maskID && first.isShared)
        // A value of the mask dragged is seen through it.
        var clips = fixture.project.clipsByID
        clips[mask.clipID]?.effects = [darker]
        let patched = try #require(stretch.clips[0].withValues(from: clips))
        #expect(patched.everyClip.contains { $0.stack.effects.first == darker })
        // Another mode, or another picture in the mask, is another render.
        fixture.project.updateLayer(low.layerID, in: t) { $0.mask?.mode = .invertedLuma }
        let inverted = try await fixture.build().segments.first?.key
        fixture.project.editClip(mask.clipID, in: t) { $0.effects = [darker] }
        let changed = try await fixture.build().segments.first?.key
        #expect(Set([segment.key, inverted, changed]).count == 3)
        let before = try #require(plain.videoComposition?.instructions.first as? LayeredInstruction)
        #expect(FrameMemory.estimate(stretch, at: .zero) > FrameMemory.estimate(before, at: .zero))
    }

    @Test func aCircleIsRefusedRatherThanDrawn() async throws {
        var (fixture, white, box, _) = try await scene()
        defer { fixture.cleanUp() }
        let t = fixture.timelineID
        fixture.project.updateLayer(white, in: t) { $0.mask = LayerMask(source: .layer(box.layerID)) }
        fixture.project.updateLayer(box.layerID, in: t) { $0.mask = LayerMask(source: .layer(white)) }
        do {
            _ = try await fixture.build()
            Issue.record("A layer masking itself was built.")
        } catch CompositionError.cyclicMask {}
    }
}
