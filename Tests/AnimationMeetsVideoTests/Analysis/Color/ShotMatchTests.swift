import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the Color Designer works out from a picture's colors
/// (docs/color-designer.md).
@Suite struct ShotMatchTests {
    /// Colors from dark to light, each a little off gray.
    static func ramp(_ change: (SIMD3<Double>) -> SIMD3<Double> = { $0 }) -> ColorSample {
        let colors = (0..<(64 * 36)).map { index -> SIMD4<Float> in
            let up = 0.08 + 0.8 * Double(index) / Double(64 * 36 - 1)
            let color = change(SIMD3(up, up * 0.96 + 0.02, up * 0.9 + 0.04))
            return SIMD4(Float(color.x), Float(color.y), Float(color.z), 1)
        }
        return ColorSample(width: 64, height: 36, colors: colors)
    }

    private func ops(_ match: ShotMatch) -> [ColorOp] {
        func op(_ kind: ColorOp.Kind, _ v: [Double]) -> ColorOp { ColorOp(kind: kind, value: SIMD4(Float(v[0]), Float(v[1]), Float(v[2]), Float(v[3]))) }
        return [op(.lift, match.lift), op(.gamma, match.gamma), op(.gain, match.gain)]
    }

    /// A shot graded by known settings is matched by the ones that undo it
    /// or make it: its marks land on the reference's in every channel.
    @Test(arguments: ProjectColorSpace.allCases)
    func aGradedShotIsMatched(space: ProjectColorSpace) throws {
        let grade = [
            ColorOp(kind: .lift, value: SIMD4(0.03, 0.02, 0, -0.02)), ColorOp(kind: .gamma, value: SIMD4(1.15, 1, 0.94, 1.06)),
            ColorOp(kind: .gain, value: SIMD4(0.85, 1.1, 1, 0.8)),
        ]
        let plain = Self.ramp()
        let reference = Self.ramp { color in
            ColorMath.each(ColorMath.light(of: color, after: grade, in: space)) { ColorMath.encoded(linear: $0, in: space) }
        }
        for (picture, wanted) in [(plain, reference), (reference, plain)] {
            let match = try #require(ShotMatch(picture, after: [], to: wanted, in: space))
            let made = try #require(ShotMatch.tones(of: picture, after: ops(match), in: space))
            let tones = try #require(ShotMatch.tones(of: wanted, after: [], in: space))
            for (made, wanted) in zip(made, tones) {
                for channel in 0..<3 { #expect(abs(made[channel] - wanted[channel]) < 0.004, "\(space) channel \(channel): \(made) for \(wanted)") }
            }
        }
    }

    /// What is ahead of Lift counts: a shot brightened by Exposure needs
    /// less to match.
    @Test func theStepsAheadAreCounted() throws {
        let plain = Self.ramp(), up = [ColorOp(kind: .exposure, value: SIMD4(1, 0, 0, 0))]
        let brighter = Self.ramp { color in
            ColorMath.each(ColorMath.light(of: color, after: up, in: .rec709)) { ColorMath.encoded(linear: $0, in: .rec709) }
        }
        let match = try #require(ShotMatch(plain, after: up, to: brighter, in: .rec709))
        #expect(match.lift.allSatisfy { abs($0) < 0.005 })
        #expect((match.gamma + match.gain).allSatisfy { abs($0 - 1) < 0.02 })
    }

    /// One color says nothing of shadows or highlights: it is matched
    /// without going anywhere wild.
    @Test func aFlatPictureIsMatchedGently() throws {
        func flat(_ value: Float) -> ColorSample { ColorSample(width: 8, height: 4, colors: [SIMD4<Float>](repeating: SIMD4(value, value, value, 1), count: 32)) }
        let match = try #require(ShotMatch(flat(0.4), after: [], to: flat(0.5), in: .rec709))
        let made = try #require(ShotMatch.tones(of: flat(0.4), after: ops(match), in: .rec709))
        #expect(abs(ColorMath.encoded(linear: ColorMath.light(log: made[1].x), in: .rec709) - 0.5) < 0.01)
        #expect(match.gain[0] < 2 && match.gamma[0] < 2.5 && abs(match.lift[0]) < 0.3)
    }

    @Test func nothingIsMatchedToAnEmptyPicture() {
        let clear = ColorSample(width: 2, height: 1, colors: [.zero, .zero])
        #expect(ShotMatch(Self.ramp(), after: [], to: clear, in: .rec709) == nil)
        #expect(ShotMatch(clear, after: [], to: Self.ramp(), in: .rec709) == nil)
    }

    // MARK: White balance

    @Test func aPickedColorBecomesGray() throws {
        let light = SIMD3(0.42, 0.3, 0.24)
        let balance = try #require(WhiteBalance.neutral(light))
        #expect(balance.reaches && balance.temperature < 0)
        let ops = [
            ColorOp(kind: .temperature, value: SIMD4(Float(balance.temperature / 100), 0, 0, 0)),
            ColorOp(kind: .tint, value: SIMD4(Float(balance.tint / 100), 0, 0, 0)),
        ]
        let encoded = ColorMath.each(light) { ColorMath.encoded(linear: $0, in: .rec709) }
        let made = ColorMath.light(of: encoded, after: ops, in: .rec709)
        #expect(made.max() - made.min() < 0.002, "\(made)")
    }

    @Test func aBalanceGoesOnlyAsFarAsItCan() throws {
        let balance = try #require(WhiteBalance.neutral(SIMD3(0.9, 0.3, 0.05)))
        #expect(!balance.reaches && balance.temperature == -100)
        #expect(WhiteBalance.neutral(SIMD3(0.0001, 0.0001, 0.0001)) == nil)
    }
}
