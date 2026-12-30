import CoreGraphics
import CoreImage
import Foundation

/// The masks the wipes reveal the next picture through: white where it
/// shows, black where the picture before still does. Each is drawn with
/// Core Graphics, at most 640 points wide, and scaled up smoothly to the
/// output, which also softens its edges a little.
enum TransitionMasks {
    /// A shape growing from `center` until it covers the frame, `turned`
    /// clockwise.
    static func iris(
        _ shape: IrisShape, center: CGPoint, progress: Double, turned: Double = 0, softness: Double = 0, in bounds: CGRect
    ) -> CIImage {
        let corners = [
            CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY),
        ]
        let farthest = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
        // Soft, it goes on until its edge is past the corners too; so it
        // does turned, whatever part of it comes to them.
        let past = 1 + (softness > 0 ? 3 * softnessRadius(softness, in: bounds) / max(farthest, 1) : 0)
        let mask = draw(in: bounds) { context in
            if turned != 0 {
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: -turned)
                context.translateBy(x: -center.x, y: -center.y)
            }
            /// A shape of straight sides, its points at `radii` in turn from
            /// the top.
            func polygon(_ count: Int, _ radii: [Double]) {
                for index in 0..<count {
                    let angle = .pi / 2 - 2 * Double.pi * Double(index) / Double(count), r = radii[index % radii.count]
                    let place = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
                    if index == 0 { context.move(to: place) } else { context.addLine(to: place) }
                }
                context.closePath()
                context.fillPath()
            }
            switch shape {
            case .circle:
                let r = farthest * progress * past
                context.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            case .diamond:
                let reach = corners.map { abs($0.x - center.x) + abs($0.y - center.y) }.max() ?? 0
                let r = reach * progress * past * (turned == 0 ? 1 : 2.0.squareRoot())
                context.move(to: CGPoint(x: center.x, y: center.y + r))
                context.addLine(to: CGPoint(x: center.x + r, y: center.y))
                context.addLine(to: CGPoint(x: center.x, y: center.y - r))
                context.addLine(to: CGPoint(x: center.x - r, y: center.y))
                context.closePath()
                context.fillPath()
            case .box:
                let reach = corners.map { max(abs($0.x - center.x), abs($0.y - center.y)) }.max() ?? 0
                let r = reach * progress * past * (turned == 0 ? 1 : 2.0.squareRoot())
                context.fill(CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            case .hexagon:
                // As far as its sides' middles have to reach.
                polygon(6, [farthest * progress * past / cos(.pi / 6)])
            case .star, .heart:
                let outline = shape == .star ? star : heart
                let r = size(of: outline, covering: bounds, from: center) * progress * past
                context.translateBy(x: center.x, y: center.y)
                context.scaleBy(x: r, y: r)
                context.addPath(outline)
                context.fillPath()
            }
        }
        return softened(mask, by: softness, in: bounds)
    }

    /// A star and a heart about 0, their points up and down 1.
    private static var star: CGPath {
        let path = CGMutablePath()
        path.addLines(between: (0..<10).map { index in
            let angle = Double.pi / 2 - Double(index) * .pi / 5, r = index.isMultiple(of: 2) ? 1 : 0.5
            return CGPoint(x: r * cos(angle), y: r * sin(angle))
        })
        path.closeSubpath()
        return path
    }

    private static var heart: CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -1))
        path.addCurve(to: CGPoint(x: -1, y: 0.35), control1: CGPoint(x: -0.35, y: -0.7), control2: CGPoint(x: -1, y: -0.25))
        path.addCurve(to: CGPoint(x: 0, y: 0.6), control1: CGPoint(x: -1, y: 1.05), control2: CGPoint(x: -0.2, y: 1.1))
        path.addCurve(to: CGPoint(x: 1, y: 0.35), control1: CGPoint(x: 0.2, y: 1.1), control2: CGPoint(x: 1, y: 1.05))
        path.addCurve(to: CGPoint(x: 0, y: -1), control1: CGPoint(x: 1, y: -0.25), control2: CGPoint(x: 0.35, y: -0.7))
        path.closeSubpath()
        return path
    }

    /// How large `outline` has to be around `center` to cover `bounds`: as
    /// far as its notches need, which isn't what its points do.
    private static func size(of outline: CGPath, covering bounds: CGRect, from center: CGPoint) -> Double {
        let sides = (0...16).flatMap { step -> [CGPoint] in
            let x = bounds.minX + bounds.width * CGFloat(step) / 16, y = bounds.minY + bounds.height * CGFloat(step) / 16
            return [CGPoint(x: x, y: bounds.minY), CGPoint(x: x, y: bounds.maxY), CGPoint(x: bounds.minX, y: y), CGPoint(x: bounds.maxX, y: y)]
        }
        func covers(_ size: Double) -> Bool {
            sides.allSatisfy { outline.contains(CGPoint(x: ($0.x - center.x) / size, y: ($0.y - center.y) / size)) }
        }
        var low = 0.0, high = 4 * Double(max(bounds.width, bounds.height))
        for _ in 0..<14 {
            let middle = (low + high) / 2
            if covers(middle) { high = middle } else { low = middle }
        }
        return high * 1.01
    }

    /// How far a Soft edge of `amount` blurs a mask.
    private static func softnessRadius(_ amount: Double, in bounds: CGRect) -> Double { amount * 0.06 * max(bounds.width, bounds.height) }

    /// `mask` with its edges softened by `amount`, from 0 to 1, no wider
    /// than `widest` lets them be.
    private static func softened(_ mask: CIImage, by amount: Double, widest: Double = .infinity, in bounds: CGRect) -> CIImage {
        amount > 0 ? TransitionRenderer.blurred(mask, radius: min(softnessRadius(amount, in: bounds), widest * amount), in: bounds) : mask
    }

    /// Dots in staggered rows, growing until they meet, those the way
    /// `travel` starts from first.
    static func halftone(_ travel: CGVector, count: Int, progress: Double, stagger: Double, in bounds: CGRect) -> CIImage {
        draw(in: bounds) { context in
            guard progress > 0 else { return }
            let step = bounds.width / CGFloat(max(count, 1)), row = step * 3.0.squareRoot() / 2
            let length = hypot(travel.dx, travel.dy), wait = 0.8 * stagger
            // The last dots have met by here (0.577 of 0.6): nothing is left
            // between them but the rims of small ones.
            guard progress < 1 - 0.03 * (1 - wait) else {
                context.fill(bounds)
                return
            }
            for j in -1...Int(bounds.height / row) + 1 {
                for i in -1...Int(bounds.width / step) + 1 {
                    let x = bounds.minX + (CGFloat(i) + (j.isMultiple(of: 2) ? 0.25 : 0.75)) * step, y = bounds.minY + (CGFloat(j) + 0.5) * row
                    // How far along the way it is, 0 where it starts.
                    let along = Double(((x - bounds.midX) * travel.dx + (y - bounds.midY) * travel.dy) / (length * length)) + 0.5
                    let start = wait * along.clamped(between: 0, and: 1)
                    // Dots this far apart meet at 0.577 of the distance.
                    let r = 0.6 * step * TransitionRenderer.ramp(progress, from: start, to: start + 1 - wait)
                    if r > 0 { context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
                }
            }
        }
    }

    /// Lines of speed as a comic draws them: wedges from the edges toward
    /// `center`, `cover` (0 to 1) of the way in, `count` of them, others for
    /// another `pattern`.
    static func speedLines(center: CGPoint, count: Int, cover: Double, pattern: Int, in bounds: CGRect) -> CIImage {
        let reach = [bounds.minX, bounds.maxX].flatMap { x in [bounds.minY, bounds.maxY].map { hypot(x - center.x, $0 - center.y) } }.max() ?? 0
        return draw(in: bounds) { context in
            guard cover > 0 else { return }
            for index in 0..<count {
                func random(_ salt: Int) -> Double { unitRandom(pattern &* 7919 &+ index * 4 + salt) }
                let angle = (Double(index) + 0.9 * (random(0) - 0.5)) * 2 * .pi / Double(count)
                let inner = reach * max(0, 1 - cover * (0.6 + 0.7 * random(1)))
                let half = .pi / Double(count) * (0.25 + 1.1 * random(2)) * cover.squareRoot()
                context.move(to: CGPoint(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle)))
                for side in [-1.0, 1] {
                    context.addLine(to: CGPoint(x: center.x + 1.2 * reach * cos(angle + side * half), y: center.y + 1.2 * reach * sin(angle + side * half)))
                }
                context.closePath()
            }
            context.fillPath()
        }
    }

    /// Hands sweeping around `center`, evenly apart, the first starting at
    /// `start` clockwise from twelve o'clock: clockwise, or `backward`.
    static func clock(
        center: CGPoint, progress: Double, from start: Double = 0, hands: Int = 1, backward: Bool = false, softness: Double = 0, in bounds: CGRect
    ) -> CIImage {
        let mask = draw(in: bounds) { context in
            guard progress > 0 else { return }
            guard progress < 1 else {
                context.fill(bounds)
                return
            }
            let reach = 2 * hypot(bounds.width, bounds.height)
            let sweep = CGFloat(2 * Double.pi * progress) / CGFloat(max(hands, 1))
            for hand in 0..<max(hands, 1) {
                let top = CGFloat.pi / 2 - CGFloat(start) - CGFloat(hand) * 2 * .pi / CGFloat(max(hands, 1))
                context.move(to: center)
                context.addArc(center: center, radius: reach, startAngle: top, endAngle: backward ? top + sweep : top - sweep, clockwise: !backward)
                context.closePath()
            }
            context.fillPath()
        }
        // At the ends there is no edge to soften.
        return progress > 0 && progress < 1 ? softened(mask, by: softness, in: bounds) : mask
    }

    /// `count` strips across the way the wipe moves, each opening from the
    /// side it moves away from; with `stagger` one after another, that way.
    static func blinds(
        _ direction: TransitionDirection, count: Int, progress: Double, stagger: Double = 0, softness: Double = 0, in bounds: CGRect
    ) -> CIImage {
        let n = max(count, 1), wait = 0.8 * stagger
        let mask = draw(in: bounds) { context in
            for index in 0..<n {
                // Where it comes in the way the wipe moves.
                let turn = direction == .right || direction == .up ? index : n - 1 - index
                let start = n > 1 ? wait * Double(turn) / Double(n - 1) : 0
                let progress = wait > 0 ? TransitionRenderer.ramp(progress, from: start, to: start + 1 - wait) : progress
                let i = CGFloat(index), share = CGFloat(n)
                var strip: CGRect
                if direction.isHorizontal {
                    let width = bounds.width / share
                    strip = CGRect(x: bounds.minX + i * width, y: bounds.minY, width: width, height: bounds.height)
                    let open = width * progress
                    strip.origin.x += direction == .right ? 0 : width - open
                    strip.size.width = open
                } else {
                    let height = bounds.height / share
                    strip = CGRect(x: bounds.minX, y: bounds.minY + i * height, width: bounds.width, height: height)
                    let open = height * progress
                    // Up is toward the top of the frame, where y is larger.
                    strip.origin.y += direction == .up ? 0 : height - open
                    strip.size.height = open
                }
                context.fill(strip)
            }
        }
        return softened(mask, by: softness, widest: 0.25 * Double(direction.isHorizontal ? bounds.width : bounds.height) / Double(n), in: bounds)
    }

    /// Square-ish cells, `columns` across, each fading to the next picture
    /// over `span` of the transition at its own time, in an order that
    /// `seed` decides where it is random.
    static func grid(columns: Int, order: GridOrder, progress: Double, span: Double = 0.3, seed: Int = 0, in bounds: CGRect) -> CIImage {
        draw(in: bounds) { context in
            // Whole pixels, or lines show where cells meet partway through one.
            context.setShouldAntialias(false)
            let cols = max(columns, 1)
            let rows = max(1, Int((Double(cols) * bounds.height / max(bounds.width, 1)).rounded()))
            let width = bounds.width / CGFloat(cols), height = bounds.height / CGFloat(rows)
            for row in 0..<rows {
                for col in 0..<cols {
                    let start: Double
                    switch order {
                    case .random:
                        start = (1 - span) * unitRandom(row * cols + col + seed * 100_003)
                    case .diagonal:
                        let steps = max(cols + rows - 2, 1)
                        start = (1 - span) * Double(col + row) / Double(steps)
                    case .center:
                        let x = abs(Double(2 * col + 1 - cols)) / Double(cols), y = abs(Double(2 * row + 1 - rows)) / Double(rows)
                        start = (1 - span) * hypot(x, y) / 2.0.squareRoot()
                    }
                    let level = TransitionRenderer.ramp(progress, from: start, to: start + span)
                    guard level > 0 else { continue }
                    context.setFillColor(gray: level, alpha: 1)
                    // Rows count from the top of the frame.
                    let y = bounds.maxY - CGFloat(row + 1) * height
                    context.fill(CGRect(x: bounds.minX + CGFloat(col) * width, y: y, width: width, height: height))
                }
            }
        }
    }

    /// A fixed number from 0 up to 1 for `index`, the same every time.
    static func unitRandom(_ index: Int) -> Double {
        var z = UInt64(bitPattern: Int64(index)) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    /// A mask drawn in `bounds`' coordinates: black, with `body` filling in
    /// white (or the gray it sets).
    static func draw(in bounds: CGRect, _ body: (CGContext) -> Void) -> CIImage {
        let scale = min(1, 640 / max(bounds.width, 1))
        let width = max(1, Int((bounds.width * scale).rounded(.up)))
        let height = max(1, Int((bounds.height * scale).rounded(.up)))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return CIImage(color: .black).cropped(to: bounds)
        }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        body(context)
        guard let image = context.makeImage() else { return CIImage(color: .black).cropped(to: bounds) }
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            .samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
                .concatenating(CGAffineTransform(translationX: bounds.minX, y: bounds.minY)))
            .cropped(to: bounds)
    }
}
