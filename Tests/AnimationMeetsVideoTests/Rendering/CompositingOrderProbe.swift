import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Phase 7's compositing order check (docs/code-review-notes.md): an
/// Opacity above a look is applied after the look unless the look reads
/// beside each pixel (`LayeredCompositor.runStack`, "settleOpacity").
/// That is the same picture only for a look that scales with alpha. For
/// each look that lets the opacity wait, this draws Opacity then the look
/// as the stack does, and against it the faded clip as a nested
/// timeline's picture with the look on the nested clip, where the opacity
/// is applied first. Run with `COMPOSITING_ORDER=1`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["COMPOSITING_ORDER"] != nil), .serialized)
struct CompositingOrderProbe {
    @Test func looksThatLetOpacityWaitDrawWhatOpacityFirstDoes() throws {
        var harness = CompositorHarness(size: CGSize(width: 16, height: 8))
        try harness.addPicture(track: 1) { x, y in SIMD4(Float(x), Float(y), Float(1 - x * y), 1) }
        var fade = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
        fade.controls[0].number = AnimatedValue(ComponentValue(values: [40]))
        func largest(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
            zip(a, b).map { p, q in max(abs(p.x - q.x), abs(p.y - q.y), abs(p.z - q.z), abs(p.w - q.w)) }.max() ?? 0
        }
        let plain = try harness.draw([CompositorHarness.clip(track: 1, effects: [fade])])
        var lines: [String] = []
        for kind in EffectKind.all where kind.isLook && !kind.readsBesidePixels {
            let effect = look(kind)
            let waiting = try harness.draw([CompositorHarness.clip(track: 1, effects: [fade, effect])])
            let first = try harness.draw([
                CompositorHarness.group([CompositorHarness.clip(track: 1, effects: [fade])], effects: [effect]),
            ])
            let gap = largest(waiting, first), change = largest(first, plain)
            lines.append(String(format: "%-22@ differs %.3f   (changes the picture by %.3f)", kind.name as NSString, gap, change))
        }
        let grades: [(String, ControlKind, [Double])] = [
            ("Exposure", .exposure, [1]), ("Contrast", .contrast, [40]), ("Saturation", .saturation, [0]),
            ("Temperature", .temperature, [30]), ("Tint", .tint, [20]),
            ("Lift", .lift, [0.2, 0, 0, 0]), ("Gamma", .gamma, [1.5, 1, 1, 1]), ("Gain", .gain, [1.5, 1, 1, 1]),
        ]
        for (name, control, values) in grades {
            var effect = Effect(kind: .color, controls: [EffectControl(kind: control)])
            effect.controls[0].number = AnimatedValue(ComponentValue(values: values))
            let waiting = try harness.draw([CompositorHarness.clip(track: 1, effects: [fade, effect])])
            let first = try harness.draw([
                CompositorHarness.group([CompositorHarness.clip(track: 1, effects: [fade])], effects: [effect]),
            ])
            let gap = largest(waiting, first), change = largest(first, plain)
            lines.append(String(format: "Color: %-15@ differs %.3f   (changes the picture by %.3f)", name as NSString, gap, change))
        }
        print("CompositingOrderProbe: Opacity 40% then a look, waiting against applied first")
        for line in lines.sorted() { print("  " + line) }
    }
}

/// An Opacity above a look is applied before it, as the list says, even
/// for a look that doesn't scale with alpha (F169).
@Suite struct CompositingOrderTests {
    @Test(arguments: ["alphaTools", "strobe", "lightLeak", "staticNoise", "interference", "fractalNoise", "lensFlare"])
    func anOpacityAboveALookIsAppliedBeforeIt(_ package: String) throws {
        var harness = CompositorHarness(size: CGSize(width: 16, height: 8))
        try harness.addPicture(track: 1) { x, y in SIMD4(Float(x), Float(y), Float(1 - x * y), 1) }
        var fade = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
        fade.controls[0].number = AnimatedValue(ComponentValue(values: [40]))
        let effect = look(EffectKind(package: package))
        let inStack = try harness.draw([CompositorHarness.clip(track: 1, effects: [fade, effect])])
        // The faded clip as one picture, the look applied to that.
        let fadedFirst = try harness.draw([
            CompositorHarness.group([CompositorHarness.clip(track: 1, effects: [fade])], effects: [effect]),
        ])
        var worst: Float = 0
        for (a, b) in zip(inStack, fadedFirst) {
            worst = max(worst, abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z), abs(a.w - b.w))
        }
        #expect(worst < 0.01, "\(package) differs by \(worst)")
    }
}
