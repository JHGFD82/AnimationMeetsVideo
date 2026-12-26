import CoreGraphics
import Foundation

/// Two drawn pictures for the Effects Library to show transitions on, where
/// there is no cut yet to take them from: a dark one, hills at night, and a
/// light one, hills at sunrise. Unlike in color, brightness and shape, so
/// the kinds that go by any of them can be told apart, and with stars and
/// lit windows in the dark one, small enough for a kind that takes detail
/// away (Pixelate) to be seen doing it.
enum TransitionSamples {
    static let frameSize = CGSize(width: 1920, height: 1080)

    static func pair() -> TransitionPreview.Pair {
        TransitionPreview.Pair(before: picture(night), after: picture(sunrise), frameSize: frameSize)
    }

    /// Red, green and blue at a spot in fractions of the frame, y downward.
    typealias Shade = (_ x: Double, _ y: Double) -> SIMD3<Double>

    static func night(_ x: Double, _ y: Double) -> SIMD3<Double> {
        if y > 0.78 + 0.07 * wave(x, 5) { return isWindow(x, y) ? SIMD3(1, 0.78, 0.36) : SIMD3(0.03, 0.05, 0.10) }
        if y > 0.58 + 0.12 * wave(x + 0.3, 3) { return SIMD3(0.07, 0.11, 0.22) }
        if distance(x, y, 0.72, 0.26) < 0.11 { return SIMD3(0.88, 0.92, 1) }
        if isStar(x, y) { return SIMD3(0.85, 0.90, 1) }
        return SIMD3(0.09, 0.15, 0.36) + SIMD3(0.10, 0.14, 0.18) * y
    }

    static func sunrise(_ x: Double, _ y: Double) -> SIMD3<Double> {
        if y > 0.80 + 0.06 * wave(x + 0.5, 4) { return SIMD3(0.36, 0.17, 0.20) }
        if y > 0.62 + 0.10 * wave(x, 2.5) { return SIMD3(0.72, 0.34, 0.27) }
        if distance(x, y, 0.32, 0.46) < 0.17 { return SIMD3(1, 0.95, 0.72) }
        return SIMD3(0.98, 0.62, 0.40) + SIMD3(0, 0.24, 0.12) * y
    }

    /// A star in some of the squares of a grid, somewhere in each.
    private static func isStar(_ x: Double, _ y: Double) -> Bool {
        let across = x * 22, down = y * 12.375
        let chance = part(sin(across.rounded(.down) * 12.9898 + down.rounded(.down) * 78.233) * 43758.5453)
        guard chance > 0.6 else { return false }
        let right = part(across) - 0.2 - 0.6 * part(chance * 37), below = part(down) - 0.2 - 0.6 * part(chance * 91)
        return right * right + below * below < 0.13 * 0.13
    }

    /// The windows of the town at the bottom, two of three lit.
    private static func isWindow(_ x: Double, _ y: Double) -> Bool {
        let across = x * 32, down = y * 18
        return y > 0.86 && (across.rounded(.down) * 7 + down.rounded(.down) * 5).truncatingRemainder(dividingBy: 3) != 0
            && abs(part(across) - 0.5) < 0.25 && abs(part(down) - 0.5) < 0.28
    }

    /// What is after the whole number at or below `value`.
    private static func part(_ value: Double) -> Double { value - value.rounded(.down) }

    private static func wave(_ x: Double, _ turns: Double) -> Double {
        // A parabola each way rather than a sine, which is all a hill needs.
        let at = (x * turns).truncatingRemainder(dividingBy: 2) - 1
        return at * at
    }

    /// In fractions of the frame's height.
    private static func distance(_ x: Double, _ y: Double, _ centerX: Double, _ centerY: Double) -> Double {
        let across = (x - centerX) * 16 / 9, down = y - centerY
        return (across * across + down * down).squareRoot()
    }

    private static func picture(_ shade: Shade) -> SubjectPicture {
        let width = 352, height = 198
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let color = shade((Double(column) + 0.5) / Double(width), (Double(row) + 0.5) / Double(height))
                let at = (row * width + column) * 4
                for channel in 0..<3 { pixels[at + channel] = UInt8(max(0, min(1, color[2 - channel])) * 255) }
            }
        }
        return SubjectPicture(width: width, height: height, pixels: pixels)
    }
}
