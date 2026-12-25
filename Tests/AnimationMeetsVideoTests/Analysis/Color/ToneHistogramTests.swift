import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

/// The histogram behind the tone graphs and over the Levels sliders.
@Suite struct ToneHistogramTests {
    /// A picture whose left half is one gray and right half another.
    private func halves(_ left: Float, _ right: Float) -> ColorSample {
        ColorSample(width: 256, height: 2, colors: (0..<512).map { SIMD4(repeating: $0 % 256 < 128 ? left : right) }.map { SIMD4($0.x, $0.y, $0.z, 1) })
    }

    @Test func eachToneIsWhereItIsInTheTimeline() throws {
        for space in [ProjectColorSpace.rec709, .rec2020PQ] {
            let histogram = ToneHistogram(halves(0.2, 0.5), in: space)
            let shares = histogram.shares(of: .white)
            #expect(abs(shares.reduce(0, +) - 1) < 1e-6)
            for value in [0.2, 0.5] {
                // Within the step its tone is in, or one beside it.
                let step = Int(ColorMath.tone(value, in: space) * Double(ToneHistogram.count))
                let around = shares[max(step - 2, 0)...min(step + 2, ToneHistogram.count - 1)].reduce(0, +)
                #expect(abs(around - 0.5) < 0.01, "\(value) in \(space)")
            }
        }
    }

    @Test func autoTakesTheDarkestAndBrightest() throws {
        let histogram = ToneHistogram(halves(0.2, 0.5), in: .rec709)
        let ends = try #require(histogram.ends(of: .white))
        #expect(abs(ends.lowerBound - ColorMath.tone(0.2, in: .rec709)) < 0.03 && abs(ends.upperBound - ColorMath.tone(0.5, in: .rec709)) < 0.03, "\(ends)")
        // One tone has no black and white to take.
        #expect(ToneHistogram(halves(0.4, 0.4), in: .rec709).ends(of: .white) == nil)
        // Stretched by them, the picture reaches both ends.
        var setting = LevelsSetting.neutral
        setting.inputBlack = ends.lowerBound * 100
        setting.inputWhite = ends.upperBound * 100
        let stretched = histogram.mapped(by: setting.apply)
        let reached = try #require(stretched.ends(of: .white))
        #expect(reached.lowerBound < 0.02 && reached.upperBound > 0.98)
        #expect(abs(stretched.shares(of: .red).reduce(0, +) - 1) < 1e-6)
    }

    @Test func whatIsClippedDoesNotFlattenTheRest() {
        var steps = [Double](repeating: 0.1 / 126, count: ToneHistogram.count)
        steps[0] = 0.9
        let heights = ToneHistogram(channels: [steps, steps, steps]).heights(of: .green)
        #expect(heights.allSatisfy { abs($0 - 1) < 1e-9 })
    }
}
