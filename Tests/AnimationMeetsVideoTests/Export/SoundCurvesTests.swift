import AudioToolbox
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The curves the audio thread reads (`ScalarCurve`, the effect plans) say
/// what the controls they were made from say (F129, code-review-notes.md).
struct SoundCurvesTests {
    private func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    /// Keyframes at random times, with random eases and holds, some with
    /// fewer components than others.
    private func randomValue(components: Int, using generator: inout SeededGenerator) -> AnimatedValue<ComponentValue> {
        func value() -> ComponentValue {
            let count = Int.random(in: 0...10, using: &generator) == 0 ? components - 1 : components
            return ComponentValue(values: (0..<count).map { _ in Double.random(in: -50...50, using: &generator) })
        }
        func ease() -> KeyframeEase? {
            Bool.random(using: &generator) ? nil
                : KeyframeEase(influence: .random(in: 0.01...1, using: &generator), speed: .random(in: -3...3, using: &generator))
        }
        var times = Set<Int>()
        while times.count < Int.random(in: 0...6, using: &generator) { times.insert(Int.random(in: 0...1200, using: &generator)) }
        let keyframes = times.sorted().map { tick in
            Keyframe(time: CMTime(value: CMTimeValue(tick), timescale: 600), value: value(), easeIn: ease(), easeOut: ease(),
                     hold: Int.random(in: 0...4, using: &generator) == 0)
        }
        return AnimatedValue(value(), keyframes: keyframes)
    }

    @Test func aCurveReadsAsItsKeyframedValue() {
        var generator = SeededGenerator(state: 129)
        for _ in 0..<200 {
            let animated = randomValue(components: 3, using: &generator)
            let curves = (0..<3).map { ScalarCurve(animated, component: $0, fallback: -999) }
            // Between keyframes, on them, and outside them.
            var times = (0...60).map { at(-0.5 + Double($0) * 0.05) }
            times += animated.keyframes.map(\.time)
            for time in times {
                let values = animated.value(at: time).values
                for (index, curve) in curves.enumerated() {
                    let expected = values.indices.contains(index) ? values[index] : -999
                    #expect(curve.value(at: time) == expected, "component \(index) at \(time.seconds) s")
                }
            }
        }
    }

    @Test func aVolumeCurveReadsAsItsValue() {
        var generator = SeededGenerator(state: 7)
        for _ in 0..<50 {
            let components = randomValue(components: 1, using: &generator)
            let volume = AnimatedValue<Double>(components: components)
            let curve = ScalarCurve(volume)
            for step in 0...60 {
                let time = at(-0.5 + Double(step) * 0.05)
                #expect(curve.value(at: time) == volume.value(at: time))
            }
        }
    }

    @Test func aUnitsParametersAreItsControlsClampedAndScaled() throws {
        var compressor = Effect(kind: .compressor)
        let attack = try #require(compressor.controls.firstIndex { $0.kind == .attack })
        compressor.controls[attack].number = AnimatedValue(ComponentValue(values: [10]), keyframes: [
            Keyframe(time: at(0), value: ComponentValue(values: [10])),
            Keyframe(time: at(1), value: ComponentValue(values: [30])),
        ])
        let threshold = try #require(compressor.controls.firstIndex { $0.kind == .threshold })
        compressor.controls[threshold].enabled = false
        let parameters = try #require(AudioEffectUnit.parameters(of: compressor))
        let byID = Dictionary(uniqueKeysWithValues: parameters.map { ($0.id, $0) })
        // Milliseconds to seconds, halfway along.
        #expect(try #require(byID[kDynamicsProcessorParam_AttackTime]).value(at: at(0.5)) == Float(20) / 1000)
        // Off counts as its default.
        #expect(try #require(byID[kDynamicsProcessorParam_Threshold]).value(at: at(0.5)) == Float(ControlKind.threshold.defaultValues[0]))
        #expect(AudioEffectUnit.parameters(of: Effect(kind: .equalizer)) == nil)
    }
}
