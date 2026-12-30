import CoreImage
import Foundation

/// The Glitch transition (docs/transitions.md, "Glitch").
extension TransitionRenderer {
    /// The picture before until halfway and the next one after, broken up
    /// most in the middle. The breaks change `rate` times over the
    /// transition; each set comes from the seed and the step alone, so they
    /// are the same every time it plays, in the viewer and in an export.
    static func glitched(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1)
        let intensity = frame.options.amount * sin(.pi * p)
        let base = opaque(p < 0.5 ? a : b, in: bounds)
        guard intensity > 0.001 else { return base }
        let step = Int(p * frame.value(.rate)), seed = Int(frame.value(.seed)) * 1_000_003
        /// How strong one of its breaks is now: as set, at an Intensity of
        /// half or over in the middle.
        func strength(_ number: TransitionNumber) -> Double { frame.value(number) * min(1, 2 * intensity) }
        /// Numbers of a break's own, so that one more changes no other.
        func random(_ salt: Int, _ index: Int = 0) -> Double { TransitionMasks.unitRandom(seed + step * 101 + salt * 1_000_000_007 + index) }

        var output = base
        if strength(.wobble) > 0.001 { output = wobbled(output, by: strength(.wobble), random: { random(1, $0) }, in: bounds) }
        if strength(.edges) > 0.001 { output = tornAtEdges(output, by: strength(.edges), random: { random(2, $0) }, in: bounds) }
        if strength(.colorCrush) > 0.001 {
            // From 32 levels of each color to 2.
            output = output.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 2 + 30 * pow(1 - strength(.colorCrush), 2)])
        }
        output = parted(output, by: 0.04 * frame.value(.colorSplit) * intensity, angle: frame.value(.splitAngle) * .pi / 180, in: bounds)

        // The torn bands, some of them from the other picture.
        var draw = 0
        func next() -> Double {
            draw += 1
            return TransitionMasks.unitRandom(seed + step * 101 + draw)
        }
        let tall = 2 * frame.value(.tearHeight), far = 0.2 * frame.value(.tearDistance)
        for _ in 0..<Int(frame.value(.tears)) {
            let height = max(bounds.height * (0.02 + 0.1 * next()) * tall, 1)
            let y = bounds.minY + (bounds.height - height) * next()
            let dx = (next() - 0.5) * 2 * bounds.width * far * intensity
            let source = next() < p ? b : a
            let band = source.cropped(to: CGRect(x: bounds.minX, y: y, width: bounds.width, height: height))
                .transformed(by: CGAffineTransform(translationX: dx, y: 0))
            output = band.composited(over: output)
        }

        // Blocks on a grid, as a video's are, each showing another place.
        let side = max(bounds.width / 40, 2)
        for index in 0..<Int((frame.value(.blocks) * min(1, 2 * intensity)).rounded()) {
            func pick(_ salt: Int) -> Double { random(3, index * 8 + salt) }
            let columns = (1 + (pick(0) * 6).rounded(.down)) * side, rows = (1 + (pick(1) * 2).rounded(.down)) * side
            let x = bounds.minX + (pick(2) * bounds.width / side).rounded(.down) * side
            let y = bounds.minY + (pick(3) * bounds.height / side).rounded(.down) * side
            let dx = (pick(4) - 0.5) * 0.5 * bounds.width, dy = (pick(5) - 0.5) * 0.3 * bounds.height
            let source = (pick(6) < p ? b : a).clampedToExtent()
            output = source.transformed(by: CGAffineTransform(translationX: dx, y: dy))
                .cropped(to: CGRect(x: x, y: y, width: columns, height: rows)).composited(over: output)
        }

        if strength(.roll) > 0.001, random(4) < 0.35 + 0.4 * strength(.roll) {
            // Up or down, what goes off coming round again.
            let dy = (random(4, 1) - 0.5) * bounds.height * strength(.roll)
            let framed = output.cropped(to: bounds)
            output = framed.transformed(by: CGAffineTransform(translationX: 0, y: dy))
                .composited(over: framed.transformed(by: CGAffineTransform(translationX: 0, y: dy > 0 ? dy - bounds.height : dy + bounds.height)))
        }
        output = output.cropped(to: bounds)
        if strength(.scanLines) > 0.001 { output = lined(output, by: strength(.scanLines), in: bounds) }
        if strength(.noise) > 0.001 { output = noisy(output, by: strength(.noise), at: (random(5), random(5, 1)), in: bounds) }
        if strength(.flash) > 0.001, random(6) < 0.5 * strength(.flash) {
            let amount = strength(.flash)
            output = random(6, 1) < 0.4
                ? mix(output, opaque(output, in: bounds).applyingFilter("CIColorInvert"), amount)
                : scaled(output, red: 1 + 1.5 * amount, green: 1 + 1.5 * amount, blue: 1 + 1.5 * amount)
        }
        return output.cropped(to: bounds)
    }

    /// Red carried `amount` of the width one way along `angle` (clockwise
    /// from the right) and blue as far the other.
    private static func parted(_ image: CIImage, by amount: Double, angle: Double, in bounds: CGRect) -> CIImage {
        let shift = bounds.width * amount, dx = shift * cos(angle), dy = angle == 0 ? 0 : -shift * sin(angle)
        let red = scaled(image, red: 1, green: 0, blue: 0).transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let green = scaled(image, red: 0, green: 1, blue: 0)
        let blue = scaled(image, red: 0, green: 0, blue: 1).transformed(by: CGAffineTransform(translationX: -dx, y: -dy))
        return add(add(green, red), blue).cropped(to: bounds)
    }

    /// A small picture of `columns` by `rows` grays given for red and green,
    /// from 0 to 1, spread over `bounds`: smoothly, or in blocks.
    private static func spreadMap(
        columns: Int, rows: Int, isSmooth: Bool, in bounds: CGRect, _ value: (_ column: Int, _ row: Int) -> (Double, Double)
    ) -> CIImage {
        var bytes = [UInt8](repeating: 128, count: columns * rows * 4)
        for row in 0..<rows {
            for column in 0..<columns {
                let (x, y) = value(column, row), at = (row * columns + column) * 4
                bytes[at] = UInt8((x.clamped(between: 0, and: 1) * 255).rounded())
                bytes[at + 1] = UInt8((y.clamped(between: 0, and: 1) * 255).rounded())
                bytes[at + 3] = 255
            }
        }
        let map = CIImage(
            bitmapData: Data(bytes), bytesPerRow: columns * 4, size: CGSize(width: columns, height: rows), format: .RGBA8, colorSpace: nil
        )
        return (isSmooth ? map.clampedToExtent().samplingLinear() : map.clampedToExtent().samplingNearest())
            .transformed(by: CGAffineTransform(scaleX: bounds.width / CGFloat(columns), y: bounds.height / CGFloat(rows))
                .concatenating(CGAffineTransform(translationX: bounds.minX, y: bounds.minY)))
            .cropped(to: bounds)
    }

    /// `image` with each place taken from as far off as `map` says there:
    /// half is none, and 0 and 1 half of `distance` either way.
    private static func displaced(_ image: CIImage, by map: CIImage, distance: Double, in bounds: CGRect) -> CIImage {
        image.cropped(to: bounds).clampedToExtent()
            .applyingFilter("CIDisplacementDistortion", parameters: ["inputDisplacementImage": map, kCIInputScaleKey: distance])
            .cropped(to: bounds)
    }

    /// Rows swinging from side to side, up to 6% of the width.
    private static func wobbled(_ image: CIImage, by amount: Double, random: (Int) -> Double, in bounds: CGRect) -> CIImage {
        let turn = random(0) * 2 * .pi, waves = 1.5 + 5 * random(1), rows = 96
        let map = spreadMap(columns: 1, rows: rows, isSmooth: true, in: bounds) { _, row in
            let along = Double(row) / Double(rows)
            return (0.5 + 0.35 * sin(2 * .pi * waves * along + turn) + 0.3 * (random(8 + row / 6) - 0.5), 0.5)
        }
        return displaced(image, by: map, distance: 0.12 * amount * bounds.width, in: bounds)
    }

    /// The picture's own outlines torn out of place in small jagged steps,
    /// up to 6% of the width, and what is even left as it is.
    private static func tornAtEdges(_ image: CIImage, by amount: Double, random: (Int) -> Double, in bounds: CGRect) -> CIImage {
        let columns = 24, rows = 60
        let jagged = spreadMap(columns: columns, rows: rows, isSmooth: false, in: bounds) { column, row in
            let at = row * columns + column
            return (random(2 * at), 0.5 + 0.4 * (random(2 * at + 1) - 0.5))
        }
        let third = CIVector(x: 1.0 / 3, y: 1.0 / 3, z: 1.0 / 3, w: 0)
        // Where its outlines are, and a little round them.
        let outlines = image.clampedToExtent()
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 6])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(bounds.width * 0.012, 1)])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(bounds.width * 0.006, 1)])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": third, "inputGVector": third, "inputBVector": third,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            .applyingFilter("CIColorClamp")
            .cropped(to: bounds)
        let still = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: bounds)
        return displaced(image, by: reveal(jagged, over: still, mask: outlines), distance: 0.12 * amount * bounds.width, in: bounds)
    }

    /// Every other line darkened, 270 pairs of them down the frame.
    private static func lined(_ image: CIImage, by amount: Double, in bounds: CGRect) -> CIImage {
        // No finer than the output's own lines.
        let pairs = max(min(270, Int(bounds.height / 2)), 1)
        let dark = CIImage(color: .black).cropped(to: bounds)
        let lines = spreadMap(columns: 1, rows: 2 * pairs, isSmooth: false, in: bounds) { _, row in row.isMultiple(of: 2) ? (0.75 * amount, 0) : (0, 0) }
        return reveal(dark, over: image, mask: grayed(lines))
    }

    /// Red as a gray in every channel, opaque.
    private static func grayed(_ image: CIImage) -> CIImage {
        let red = CIVector(x: 1, y: 0, z: 0, w: 0)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": red, "inputGVector": red, "inputBVector": red,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    /// Static over the picture, from a place in the noise that `place`
    /// (0 to 1 each way) says.
    private static func noisy(_ image: CIImage, by amount: Double, at place: (Double, Double), in bounds: CGRect) -> CIImage {
        let speck = max(1, bounds.width / 640)
        let specks = grayed(CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(translationX: -(place.0 * 4096).rounded(), y: -(place.1 * 4096).rounded()))
            .premultiplyingAlpha())
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: speck, y: speck).concatenating(CGAffineTransform(translationX: bounds.minX, y: bounds.minY)))
            .cropped(to: bounds)
        return mix(image, specks, 0.85 * amount)
    }
}
