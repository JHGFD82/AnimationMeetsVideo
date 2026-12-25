import CoreGraphics
import Foundation

/// The scopes the Color Designer shows a picture on (docs/color-designer.md,
/// "The scopes").
enum ColorScope: String, CaseIterable, Identifiable, Sendable {
    case waveform, parade, vectorscope, histogram

    var id: Self { self }

    var name: String {
        switch self {
        case .waveform: "Waveform"
        case .parade: "RGB Parade"
        case .vectorscope: "Vectorscope"
        case .histogram: "Histogram"
        }
    }

    var systemImage: String {
        switch self {
        case .waveform: "waveform.path.ecg.rectangle"
        case .parade: "square.split.2x1"
        case .vectorscope: "scope"
        case .histogram: "chart.bar.fill"
        }
    }

    /// What reading it tells.
    var help: String {
        switch self {
        case .waveform: "Waveform: how bright each column of the picture is, from black at the bottom to white"
        case .parade: "RGB Parade: red, green and blue side by side. Level with each other where the picture is gray"
        case .vectorscope: "Vectorscope: which way the colors lean, and how strongly. Grays sit in the middle"
        case .histogram: "Histogram: how much of the picture there is of each brightness, for red, green and blue"
        }
    }
}

/// Brightness and color difference as a timeline's space has them, which
/// the scopes are laid out by.
struct ColorDifference {
    let red: Float, blue: Float

    init(_ space: ProjectColorSpace) {
        (red, blue) = space == .rec709 ? (0.2126, 0.0722) : (0.2627, 0.0593)
    }

    func luma(_ r: Float, _ g: Float, _ b: Float) -> Float { red * r + (1 - red - blue) * g + blue * b }

    /// Toward blue and toward red, each -0.5 to 0.5.
    func chroma(_ r: Float, _ g: Float, _ b: Float) -> SIMD2<Float> {
        let y = luma(r, g, b)
        return SIMD2((b - y) / (2 * (1 - blue)), (r - y) / (2 * (1 - red)))
    }

    /// The color of `chroma` at brightness `y`.
    func color(_ chroma: SIMD2<Float>, luma y: Float) -> SIMD3<Float> {
        let r = y + chroma.y * 2 * (1 - red), b = y + chroma.x * 2 * (1 - blue)
        return SIMD3(r, (y - red * r - blue * b) / (1 - red - blue), b)
    }
}

/// A picture drawn on a scope.
struct ScopeTrace: Sendable {
    let scope: ColorScope
    let width: Int
    let height: Int
    /// Red, green, blue and alpha, multiplied by it, rows from the top;
    /// empty for a histogram.
    let pixels: [UInt8]
    /// A histogram's red, green and blue, each from black to white, 1 for
    /// the tallest shown.
    let bins: [[Float]]

    /// Steps from black to white, and across a vectorscope.
    static let levels = 128, vectorSize = 160

    /// `isGhost` draws it gray, under another.
    init(_ sample: ColorSample, on scope: ColorScope, in space: ProjectColorSpace, isGhost: Bool = false) {
        self.scope = scope
        let difference = ColorDifference(space), levels = Self.levels, gray = SIMD3<Float>(repeating: 0.62)
        func level(_ value: Float) -> Int { Int((value.clamped(between: 0, and: 1) * Float(levels - 1)).rounded()) }
        var counts: [Int]
        switch scope {
        case .waveform:
            (width, height, bins) = (sample.width, levels, [])
            counts = [Int](repeating: 0, count: width * height)
            for (index, color) in sample.colors.enumerated() where color.w > 0.5 {
                counts[(levels - 1 - level(difference.luma(color.x, color.y, color.z))) * width + index % width] += 1
            }
            let ink = isGhost ? gray : SIMD3(0.86, 0.93, 0.9)
            pixels = Self.drawn(counts, share: 6 / Float(max(sample.height, 1))) { _ in ink }
        case .parade:
            let across = sample.width
            (width, height, bins) = (across * 3, levels, [])
            counts = [Int](repeating: 0, count: width * height)
            for (index, color) in sample.colors.enumerated() where color.w > 0.5 {
                for channel in 0..<3 { counts[(levels - 1 - level(color[channel])) * width + channel * across + index % across] += 1 }
            }
            let whole = width, inks = isGhost ? [gray, gray, gray] : Self.inks
            pixels = Self.drawn(counts, share: 6 / Float(max(sample.height, 1))) { inks[$0 % whole / across] }
        case .vectorscope:
            let size = Self.vectorSize
            (width, height, bins) = (size, size, [])
            counts = [Int](repeating: 0, count: size * size)
            for color in sample.colors where color.w > 0.5 {
                let place = Self.place(difference.chroma(color.x, color.y, color.z))
                let x = Int((place.x * CGFloat(size)).rounded(.down)), y = Int((place.y * CGFloat(size)).rounded(.down))
                if (0..<size).contains(x), (0..<size).contains(y) { counts[y * size + x] += 1 }
            }
            pixels = Self.drawn(counts, share: 400 / Float(max(sample.colors.count, 1))) { index in
                if isGhost { return gray }
                let chroma = SIMD2(Float(index % size) / Float(size) - 0.5, 0.5 - Float(index / size) / Float(size))
                let color = difference.color(chroma * 1.6, luma: 0.62)
                return color.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
            }
        case .histogram:
            (width, height, pixels) = (levels, 1, [])
            var heights = [[Float]](repeating: [Float](repeating: 0, count: levels), count: 3)
            for color in sample.colors where color.w > 0.5 {
                for channel in 0..<3 { heights[channel][level(color[channel])] += 1 }
            }
            // By the tallest but the ends, where what is clipped piles up
            // and would flatten the rest.
            let tallest = max(heights.flatMap { $0[1..<(levels - 1)] }.max() ?? 0, 1)
            bins = heights.map { $0.map { min(($0 / tallest).squareRoot(), 1) } }
        }
    }

    static let inks: [SIMD3<Float>] = [SIMD3(1, 0.36, 0.33), SIMD3(0.35, 0.92, 0.47), SIMD3(0.42, 0.6, 1)]

    /// Where a color difference is on the vectorscope, in fractions of it
    /// from the top left: blue to the right, red up.
    static func place(_ chroma: SIMD2<Float>) -> CGPoint { CGPoint(x: 0.5 + Double(chroma.x), y: 0.5 - Double(chroma.y)) }

    /// Brighter where more of the picture is, quickly at first, so that a
    /// few pixels show beside many.
    private static func drawn(_ counts: [Int], share: Float, _ ink: (Int) -> SIMD3<Float>) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: counts.count * 4)
        for (index, count) in counts.enumerated() where count > 0 {
            let alpha = min((Float(count) * share).squareRoot(), 1), color = ink(index) * alpha * 255
            pixels[index * 4] = UInt8(color.x)
            pixels[index * 4 + 1] = UInt8(color.y)
            pixels[index * 4 + 2] = UInt8(color.z)
            pixels[index * 4 + 3] = UInt8(alpha * 255)
        }
        return pixels
    }

    /// The trace to draw; nil for a histogram.
    var image: CGImage? { CGImage.fromBytes(pixels, width: width, height: height) }
}

extension CGImage {
    /// From red, green, blue and alpha multiplied by it, rows from the top.
    static func fromBytes(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard !pixels.isEmpty, pixels.count == width * height * 4, let data = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

/// What the scopes say in words: how dark and bright the picture gets, and
/// which color it leans to.
struct ColorSummary: Equatable, Sendable {
    /// The brightness, 0 to 1, that all but a fiftieth of the picture is
    /// over, and under.
    var darkest: Double
    var brightest: Double
    /// The average color's name; nil when it is as good as gray.
    var cast: String?

    init?(_ sample: ColorSample, in space: ProjectColorSpace) {
        let difference = ColorDifference(space)
        var lumas: [Float] = [], chroma = SIMD2<Float>.zero
        for color in sample.colors where color.w > 0.5 {
            lumas.append(difference.luma(color.x, color.y, color.z))
            chroma += difference.chroma(color.x, color.y, color.z)
        }
        guard !lumas.isEmpty else { return nil }
        lumas.sort()
        darkest = Double(lumas[(lumas.count - 1) / 50])
        brightest = Double(lumas[lumas.count - 1 - (lumas.count - 1) / 50])
        chroma /= Float(lumas.count)
        cast = (chroma * chroma).sum().squareRoot() < 0.02 ? nil : Self.name(of: chroma, difference)
    }

    /// The hues a vectorscope marks, by name.
    static let hues: [(name: String, short: String, color: SIMD3<Float>)] = [
        ("red", "R", SIMD3(1, 0, 0)), ("yellow", "Yl", SIMD3(1, 1, 0)), ("green", "G", SIMD3(0, 1, 0)),
        ("cyan", "Cy", SIMD3(0, 1, 1)), ("blue", "B", SIMD3(0, 0, 1)), ("magenta", "Mg", SIMD3(1, 0, 1)),
    ]

    private static func name(of chroma: SIMD2<Float>, _ difference: ColorDifference) -> String? {
        func along(_ hue: SIMD3<Float>) -> Float {
            let mark = difference.chroma(hue.x, hue.y, hue.z)
            return (mark * chroma).sum() / (mark * mark).sum().squareRoot()
        }
        return hues.max { along($0.color) < along($1.color) }?.name
    }

    var text: String {
        func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
        return "\(percent(darkest)) to \(percent(brightest))" + (cast.map { ", leans \($0)" } ?? "")
    }
}
