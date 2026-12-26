import CoreGraphics

/// Two drawn pictures for the Effects Library to show transitions on, where
/// there is no cut yet to take them from: a dark one, hills at night, and a
/// light one, hills at sunrise. Unlike in color, brightness and shape, so
/// the kinds that go by any of them can be told apart.
enum TransitionSamples {
    static let frameSize = CGSize(width: 1920, height: 1080)

    static func pair() -> TransitionPreview.Pair {
        TransitionPreview.Pair(before: picture(night), after: picture(sunrise), frameSize: frameSize)
    }

    /// Red, green and blue at a spot in fractions of the frame, y downward.
    typealias Shade = (_ x: Double, _ y: Double) -> SIMD3<Double>

    static func night(_ x: Double, _ y: Double) -> SIMD3<Double> {
        if y > 0.78 + 0.07 * wave(x, 5) { return SIMD3(0.03, 0.05, 0.10) }
        if y > 0.58 + 0.12 * wave(x + 0.3, 3) { return SIMD3(0.07, 0.11, 0.22) }
        if distance(x, y, 0.72, 0.26) < 0.11 { return SIMD3(0.88, 0.92, 1) }
        return SIMD3(0.09, 0.15, 0.36) + SIMD3(0.10, 0.14, 0.18) * y
    }

    static func sunrise(_ x: Double, _ y: Double) -> SIMD3<Double> {
        if y > 0.80 + 0.06 * wave(x + 0.5, 4) { return SIMD3(0.36, 0.17, 0.20) }
        if y > 0.62 + 0.10 * wave(x, 2.5) { return SIMD3(0.72, 0.34, 0.27) }
        if distance(x, y, 0.32, 0.46) < 0.17 { return SIMD3(1, 0.95, 0.72) }
        return SIMD3(0.98, 0.62, 0.40) + SIMD3(0, 0.24, 0.12) * y
    }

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
