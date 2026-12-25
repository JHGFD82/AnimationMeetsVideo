import CoreImage
import CoreVideo
import Foundation

/// A picture's colors at a small size, in the timeline's own values, for
/// what looks at all of them at once: the scopes, and a match between two
/// shots.
struct ColorSample: Sendable {
    let id = UUID()
    let width: Int
    let height: Int
    /// Red, green and blue as they are, not multiplied by the alpha that is
    /// fourth; rows from the top.
    let colors: [SIMD4<Float>]

    /// How wide a frame is read, enough for a scope as wide.
    static let width = 256

    init(width: Int, height: Int, colors: [SIMD4<Float>]) {
        precondition(colors.count == width * height)
        self.width = width
        self.height = height
        self.colors = colors
    }

    /// One of a viewer's frames, `width` pixels of it across.
    init(_ buffer: CVPixelBuffer, width: Int = ColorSample.width) {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let width = max(min(width, Int(size.width)), 1)
        let height = max(Int((CGFloat(width) * size.height / max(size.width, 1)).rounded()), 1)
        // Pixels that are there, not blends of them, which would draw
        // colors in a scope that the picture hasn't got.
        let picture = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / size.width, y: CGFloat(height) / size.height))
        self.init(width: width, height: height, colors: Self.straight(FloatBitmap.read(picture, width: width, height: height)))
    }

    /// A picture drawn for looking into, every so many pixels of it.
    init(_ picture: SubjectPicture, width: Int = ColorSample.width) {
        let width = max(min(width, picture.width), 1)
        let height = max(width * picture.height / max(picture.width, 1), 1)
        var colors: [SIMD4<Float>] = []
        colors.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                colors.append(picture.color(x: (2 * x + 1) * picture.width / (2 * width), y: (2 * y + 1) * picture.height / (2 * height)))
            }
        }
        self.init(width: width, height: height, colors: colors)
    }

    private static func straight(_ rgba: [Float]) -> [SIMD4<Float>] {
        stride(from: 0, to: rgba.count, by: 4).map { i in
            let alpha = rgba[i + 3]
            guard alpha > 0 else { return .zero }
            return SIMD4(rgba[i] / alpha, rgba[i + 1] / alpha, rgba[i + 2] / alpha, alpha)
        }
    }

    /// The color of `buffer` at `point`, in fractions of it from the top
    /// left; nil outside it.
    static func color(at point: CGPoint, of buffer: CVPixelBuffer) -> SIMD4<Float>? {
        guard (0..<1).contains(point.x), (0..<1).contains(point.y) else { return nil }
        let width = CGFloat(CVPixelBufferGetWidth(buffer)), height = CGFloat(CVPixelBufferGetHeight(buffer))
        let x = (point.x * width).rounded(.down), y = (point.y * height).rounded(.down)
        let picture = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: -x, y: -(height - 1 - y)))
        return straight(FloatBitmap.read(picture, width: 1, height: 1)).first
    }
}

extension SubjectPicture {
    /// The straight color of a pixel, and its alpha.
    func color(x: Int, y: Int) -> SIMD4<Float> {
        let at = (y.clamped(between: 0, and: height - 1) * width + x.clamped(between: 0, and: width - 1)) * 4
        let alpha = Float(pixels[at + 3])
        guard alpha > 0 else { return .zero }
        return SIMD4(Float(pixels[at + 2]) / alpha, Float(pixels[at + 1]) / alpha, Float(pixels[at]) / alpha, alpha / 255)
    }

    /// The average color within `reach` pixels of `point`, in fractions of
    /// the picture from the top left; nil outside it, and where most of it
    /// is clear.
    func color(at point: CGPoint, reach: Int = 2) -> SIMD3<Double>? {
        guard (0..<1).contains(point.x), (0..<1).contains(point.y) else { return nil }
        let x = Int(point.x * CGFloat(width)), y = Int(point.y * CGFloat(height))
        var sum = SIMD3<Double>.zero, count = 0.0, all = 0.0
        for row in (y - reach)...(y + reach) where (0..<height).contains(row) {
            for column in (x - reach)...(x + reach) where (0..<width).contains(column) {
                all += 1
                let color = self.color(x: column, y: row)
                guard color.w > 0.5 else { continue }
                sum += SIMD3(Double(color.x), Double(color.y), Double(color.z))
                count += 1
            }
        }
        return count * 2 > all ? sum / count : nil
    }
}
