import CoreMedia
import Foundation
import simd

/// Lift, Gamma and Gain that make one picture's shadows, middle and
/// highlights another's, channel by channel (docs/color-designer.md,
/// "Matching a shot").
struct ShotMatch: Equatable, Sendable {
    /// Each for all channels, then red, green and blue, as the Color
    /// effect's controls have them.
    var lift: [Double]
    var gamma: [Double]
    var gain: [Double]

    /// The marks a picture is matched by, each the tone that so much of it
    /// is under.
    static let marks = [0.03, 0.5, 0.97]

    /// Makes `picture`, as `before` leaves it (the steps ahead of Lift),
    /// look like `reference`. Nil when either has nothing in it.
    init?(_ picture: ColorSample, after before: [ColorOp], to reference: ColorSample, in space: ProjectColorSpace) {
        guard let from = Self.tones(of: picture, after: before, in: space), let to = Self.tones(of: reference, after: [], in: space) else { return nil }
        let solved = (0..<3).map { channel in Self.solve(from.map { $0[channel] }, to.map { $0[channel] }) }
        func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        /// What the channels share, then what each adds to it or scales it by.
        func split(_ values: [Double]) -> (all: Double, parts: [Double]) {
            let mean = values.reduce(0, +) / 3
            return (mean, values.map { $0 - mean })
        }
        let lifts = split(solved.map(\.x)), gammas = split(solved.map(\.y)), gains = split(solved.map(\.z))
        lift = ([lifts.all] + lifts.parts).map(rounded)
        gamma = ([gammas.all] + gammas.parts).map { rounded(exp($0)) }
        gain = ([gains.all] + gains.parts).map { rounded(exp($0)) }
    }

    /// Where `marks` of the picture are on the log curve, each for red,
    /// green and blue.
    static func tones(of sample: ColorSample, after ops: [ColorOp], in space: ProjectColorSpace) -> [SIMD3<Double>]? {
        let colors = sample.colors.filter { $0.w > 0.5 }.map { color in
            ColorMath.each(ColorMath.light(of: SIMD3(Double(color.x), Double(color.y), Double(color.z)), after: ops, in: space)) { ColorMath.log(max($0, 0)) }
        }
        guard !colors.isEmpty else { return nil }
        let channels = (0..<3).map { channel in colors.map { $0[channel] }.sorted() }
        return marks.map { mark in
            let at = Int((mark * Double(colors.count - 1)).rounded())
            return SIMD3(channels[0][at], channels[1][at], channels[2][at])
        }
    }

    /// The lift, and the logarithms of the gamma and gain, that take the
    /// tones `from` to `to` on one channel: by Levenberg and Marquardt's
    /// steps from none of each, held near none where the tones don't say,
    /// as in a flat picture.
    static func solve(_ from: [Double], _ to: [Double]) -> SIMD3<Double> {
        let limits = SIMD3(0.4, log(5.0), log(8.0))
        func off(_ p: SIMD3<Double>) -> [Double] {
            zip(from, to).map { from, to in
                ColorMath.log(ColorMath.light(log: ColorMath.gamma(ColorMath.lift(from, p.x), exp(p.y))) * exp(p.z)) - to
            }
        }
        let hold = 1e-6
        func cost(_ off: [Double], _ p: SIMD3<Double>) -> Double { off.reduce(0) { $0 + $1 * $1 } + hold * (p * p).sum() }
        var p = SIMD3<Double>.zero, now = off(p), best = cost(now, p), damping = 1e-3
        for _ in 0..<80 {
            // How far each mark moves for a little of each.
            let slopes = (0..<3).map { axis -> [Double] in
                var nudged = p
                nudged[axis] += 1e-4
                return zip(off(nudged), now).map { ($0 - $1) / 1e-4 }
            }
            var normal = simd_double3x3(diagonal: SIMD3(repeating: hold + damping)), pull = p * -hold
            for i in 0..<3 {
                for j in 0..<3 { normal[j][i] += zip(slopes[i], slopes[j]).reduce(0) { $0 + $1.0 * $1.1 } }
                pull[i] -= zip(slopes[i], now).reduce(0) { $0 + $1.0 * $1.1 }
            }
            let next = (p + normal.inverse * pull).clamped(lowerBound: -limits, upperBound: limits)
            let there = off(next), costs = cost(there, next)
            if costs < best {
                let gained = best - costs
                (p, now, best, damping) = (next, there, costs, max(damping / 4, 1e-9))
                if gained < 1e-12 { break }
            } else {
                damping *= 5
                if damping > 1e6 { break }
            }
        }
        return p
    }
}

/// Temperature and Tint from a color that should be gray.
enum WhiteBalance {
    /// The controls' values, -100 to 100, that make `light` gray, and
    /// whether they are as far as they go short of it. Nil for a color too
    /// dark to say what light is on it.
    static func neutral(_ light: SIMD3<Double>) -> (temperature: Double, tint: Double, reaches: Bool)? {
        guard light.min() > 0.0005, light.max() > 0.004 else { return nil }
        let stops = ColorMath.each(light) { log2($0) }
        let temperature = stops.z - stops.x, tint = (stops.y - (stops.x + stops.z) / 2) / 0.75
        func percent(_ value: Double) -> Double { (value.clamped(between: -1, and: 1) * 1000).rounded() / 10 }
        return (percent(temperature), percent(tint), abs(temperature) <= 1 && abs(tint) <= 1)
    }
}
