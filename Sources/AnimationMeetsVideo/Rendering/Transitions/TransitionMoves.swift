import CoreImage
import Foundation

/// How the transitions with more to them than a line or two are drawn
/// (docs/transitions.md).
extension TransitionRenderer {
    /// A straight edge moving across, leaning by its Tilt, soft, and with a
    /// line of its color along it.
    static func wiped(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1)
        guard p > 0, p < 1 else { return p <= 0 ? a : b }
        let step = frame.options.direction.step, tilt = -frame.value(.tilt) * .pi / 180
        // The way it moves, upward positive.
        let way = CGVector(dx: step.dx * cos(tilt) + step.dy * sin(tilt), dy: step.dx * sin(tilt) - step.dy * cos(tilt))
        let half = (abs(way.dx) * bounds.width + abs(way.dy) * bounds.height) / 2
        let soft = max(frame.value(.softness) * half, 1), line = frame.value(.border) * 0.05 * bounds.width
        /// White where the edge, `behind` its front, has passed.
        func passed(_ behind: Double) -> CIImage {
            let front = -half - soft + (2 * half + 2 * soft + line) * p - behind
            func at(_ distance: Double) -> CIVector { CIVector(x: bounds.midX + way.dx * distance, y: bounds.midY + way.dy * distance) }
            return CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": at(front), "inputPoint1": at(front + soft), "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])!.outputImage!.cropped(to: bounds)
        }
        guard line > 0 else { return reveal(b, over: a, mask: passed(0)) }
        let color = frame.options.color
        let edge = CIImage(color: CIColor(red: color.red, green: color.green, blue: color.blue)).cropped(to: bounds)
        return reveal(b, over: reveal(edge, over: a, mask: passed(0)), mask: passed(line))
    }

    /// A zoom that blurs, or moves the other picture too: the clip grows
    /// from its center over the other, or shrinks to it.
    static func zoomed(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1)
        let (moving, other, v) = frame.entering ? (b, a, p) : (a, b, 1 - p)
        guard v > 0, v < 1 else { return v <= 0 ? other : moving }
        let center = point(frame.options.center, in: bounds)
        let place = EdgeTransitions.growing(frame.kind, frame.options, visibility: v, entering: frame.entering)
        let blur = frame.value(.blur) * 0.08 * bounds.width * sin(.pi * v), fade = frame.value(.fade)
        let clear = CIImage(color: .clear).cropped(to: bounds)
        func blurred(_ image: CIImage) -> CIImage { zoomBlurred(image.composited(over: clear), amount: blur, center: center, in: bounds) }
        // The frame measures y downward, so clockwise is the other way here.
        let turned = moving.transformed(by: CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: -place.angle))
            .concatenating(CGAffineTransform(scaleX: place.scale, y: place.scale))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
        let shown = blurred(turned).applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1 - fade * (1 - v)),
        ])
        let grown = 1 + 2 * frame.value(.beforeZoom) * v
        return shown.composited(over: grown == 1 ? other : blurred(scaled(other, by: grown, about: center))).cropped(to: bounds)
    }

    /// The camera whips round to the next picture: each goes by at speed,
    /// repeated past its edges, and they change where it is quickest.
    static func whipped(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1)
        guard p > 0, p < 1 else { return p <= 0 ? a : b }
        let travel = offset(frame.options.direction, in: bounds)
        func moved(_ image: CIImage, _ way: Double) -> CIImage {
            mirrored(image, in: bounds).transformed(by: CGAffineTransform(translationX: travel.dx * way, y: travel.dy * way)).cropped(to: bounds)
        }
        // Two screens in all by the change, gathering speed.
        let crossing = smoothstep(ramp(p, from: 0.44, to: 0.56))
        let leaving = crossing < 1 ? moved(a, 8 * p * p * p * 2) : a
        let arriving = crossing > 0 ? moved(b, -8 * pow(1 - p, 3) * 2) : b
        return streaked(mix(leaving, arriving, crossing), by: 1.5 * frame.value(.blur) * sin(.pi * p), along: travel, in: bounds)
    }

    /// The picture before cut in slices along the way they move, which
    /// slide off the next one.
    static func sliced(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1)
        guard p > 0, p < 1 else { return p <= 0 ? a : b }
        let options = frame.options, count = max(options.count, 1), travel = offset(options.direction, in: bounds)
        let wait = 0.7 * frame.value(.stagger), alternates = frame.value(.alternate) > 0.5
        var output = b
        for index in 0..<count {
            let start = count > 1 ? wait * Double(index) / Double(count - 1) : 0
            let gone = ramp(p, from: start, to: start + 1 - wait)
            guard gone < 1 else { continue }
            let way = gone * (alternates && !index.isMultiple(of: 2) ? -1 : 1)
            var slice = bounds
            // From the top, or from the left, on whole pixels, or lines show
            // where slices meet partway through one.
            func edge(_ index: Int, of length: CGFloat) -> CGFloat { (length * CGFloat(index) / CGFloat(count)).rounded() }
            if options.direction.isHorizontal {
                slice.size.height = edge(index + 1, of: bounds.height) - edge(index, of: bounds.height)
                slice.origin.y = bounds.maxY - edge(index + 1, of: bounds.height)
            } else {
                slice.size.width = edge(index + 1, of: bounds.width) - edge(index, of: bounds.width)
                slice.origin.x += edge(index, of: bounds.width)
            }
            output = a.cropped(to: slice).transformed(by: CGAffineTransform(translationX: travel.dx * way, y: travel.dy * way)).composited(over: output)
        }
        return output.cropped(to: bounds)
    }

    /// How far away the camera is, in the frame's longer side: 2 halfway
    /// along Perspective, from 4 to 1.
    static func camera(_ frame: TransitionFrame) -> Double { pow(2, 2 - 2 * frame.value(.depth)) }

    /// `image` farther off in the middle, as Pull back says: half its size
    /// at most.
    static func pulledBack(_ image: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let away = 0.5 * frame.value(.pullBack) * sin(.pi * frame.progress.clamped(between: 0, and: 1))
        return away > 0 ? scaled(image, by: 1 - away, about: CGPoint(x: bounds.midX, y: bounds.midY)) : image
    }

    /// The picture before as two doors that open away from us onto the
    /// next one, hung at the sides, or at the top and bottom; reversed, the
    /// next one's close over the one before.
    static func opened(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let closes = frame.value(.reversed) > 0.5, p = frame.progress.clamped(between: 0, and: 1), open = closes ? 1 - p : p
        let doors = closes ? b : a, behind = closes ? a : b
        guard open > 0, open < 1 else { return open <= 0 ? doors : behind }
        let sideways = frame.options.direction.isHorizontal
        // Left and up open toward us instead.
        let sign = frame.options.direction == .left || frame.options.direction == .up ? -1.0 : 1.0
        let camera = camera(frame) * max(bounds.width, bounds.height), angle = open * .pi / 2
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        let length = Double(sideways ? bounds.width : bounds.height) / 2, width = Double(sideways ? bounds.height : bounds.width) / 2
        var output = behind
        for side in [-1.0, 1] {
            /// A place on a door, `along` it from its hinge and `across`.
            func place(_ along: Double, _ across: Double) -> CIVector {
                let from = side * (length - along * cos(angle)), scale = camera / (camera + sign * along * sin(angle))
                return sideways
                    ? CIVector(x: middle.x + from * scale, y: middle.y + across * scale)
                    : CIVector(x: middle.x + across * scale, y: middle.y + from * scale)
            }
            var half = bounds
            if sideways {
                half.size.width /= 2
                if side > 0 { half.origin.x = middle.x }
            } else {
                half.size.height /= 2
                if side > 0 { half.origin.y = middle.y }
            }
            /// Where a corner of the half goes, from its place in the frame.
            func corner(_ x: Double, _ y: Double) -> CIVector {
                sideways ? place(length - abs(x), y) : place(length - abs(y), x)
            }
            let (left, right) = sideways ? (side < 0 ? (-length, 0.0) : (0.0, length)) : (-width, width)
            let (low, high) = sideways ? (-width, width) : (side < 0 ? (-length, 0.0) : (0.0, length))
            let door = opaque(doors, in: bounds).cropped(to: half).applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": corner(left, high), "inputTopRight": corner(right, high),
                "inputBottomRight": corner(right, low), "inputBottomLeft": corner(left, low),
            ])
            // Darker as it turns from the light.
            let light = 1 - 0.5 * sin(angle)
            output = scaled(door, red: light, green: light, blue: light).composited(over: output)
        }
        return output.cropped(to: bounds)
    }

    /// The pictures cut from one to the other under lines of speed that
    /// rush in from the edges and out again, other lines each twelfth of a
    /// transition. The picture under them bulges and all of it blurs toward
    /// the center, most in the middle, when set to.
    static func rushed(
        _ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect, mattes: MatteMapSet = MatteMapSet()
    ) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1), cover = 1 - abs(2 * p - 1)
        let picture = p < 0.5 ? a : b
        guard cover > 0.001 else { return picture }
        let center = point(frame.options.center, in: bounds)
        let mask = TransitionMasks.speedLines(
            center: center, count: Int(frame.value(.lines)), cover: cover * (0.3 + 0.9 * frame.options.amount),
            pattern: Int(frame.value(.seed)) * 1009 + Int(p * 12), in: bounds
        )
        let ink = switch frame.options.fill {
        case .color: flat(frame.options.color, in: bounds)
        case .gradient: gradient(frame, center: center, in: bounds)
        case .otherPicture: opaque(p < 0.5 ? b : a, in: bounds)
        // The color until a video is picked, or for one that can't be read.
        case .footage: footage(frame, in: bounds, mattes: mattes) ?? flat(frame.options.color, in: bounds)
        }
        let under = bulged(scaled(picture, by: 1 + 0.2 * cover * cover, about: center), by: frame.options.bulge * cover, center: center, in: bounds)
        let drawn = reveal(ink, over: under.cropped(to: bounds), mask: mask)
        let blur = frame.value(.blur)
        return blur > 0 ? zoomBlurred(drawn, amount: blur * 0.08 * bounds.width * cover, center: center, in: bounds) : drawn
    }

    private static func ciColor(_ color: TransitionColor) -> CIColor { CIColor(red: color.red, green: color.green, blue: color.blue) }

    private static func flat(_ color: TransitionColor, in bounds: CGRect) -> CIImage {
        CIImage(color: ciColor(color)).cropped(to: bounds)
    }

    /// From the transition's color to its second: out from `center` to the
    /// farthest corner, or from corner to corner at its angle.
    private static func gradient(_ frame: TransitionFrame, center: CGPoint, in bounds: CGRect) -> CIImage {
        let colors: [String: Any] = ["inputColor0": ciColor(frame.options.color), "inputColor1": ciColor(frame.options.secondColor)]
        let filter: CIFilter?
        switch frame.options.gradientRun {
        case .outward:
            let reach = [bounds.minX, bounds.maxX].flatMap { x in [bounds.minY, bounds.maxY].map { hypot(x - center.x, $0 - center.y) } }.max() ?? 1
            // The lines hardly come nearer the center than this.
            filter = CIFilter(name: "CIRadialGradient", parameters: colors.merging([
                kCIInputCenterKey: CIVector(x: center.x, y: center.y), "inputRadius0": 0.15 * reach, "inputRadius1": reach,
            ]) { $1 })
        case .across:
            // Clockwise as seen, where Core Image measures up.
            let angle = -frame.value(.gradientAngle) * .pi / 180
            let half = (abs(cos(angle)) * bounds.width + abs(sin(angle)) * bounds.height) / 2
            filter = CIFilter(name: "CILinearGradient", parameters: colors.merging([
                "inputPoint0": CIVector(x: bounds.midX - half * cos(angle), y: bounds.midY - half * sin(angle)),
                "inputPoint1": CIVector(x: bounds.midX + half * cos(angle), y: bounds.midY + half * sin(angle)),
            ]) { $1 })
        }
        return filter?.outputImage?.cropped(to: bounds) ?? flat(frame.options.color, in: bounds)
    }

    /// The video filling the lines as it is by now, over the whole frame
    /// and cut to its shape.
    private static func footage(_ frame: TransitionFrame, in bounds: CGRect, mattes: MatteMapSet) -> CIImage? {
        guard let source = frame.options.fillFootage(on: frame.kind), let picture = mattes.footage[source]?.frame(at: frame.seconds),
              picture.extent.width > 0, picture.extent.height > 0 else { return nil }
        let extent = picture.extent, scale = max(bounds.width / extent.width, bounds.height / extent.height)
        return opaque(picture.transformed(by: CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY))).cropped(to: bounds), in: bounds)
    }

    /// Light spilling over the film: glows of its color sweep across while
    /// one picture dissolves into the other behind them.
    static func leaked(_ a: CIImage, _ b: CIImage, _ frame: TransitionFrame, in bounds: CGRect) -> CIImage {
        let p = frame.progress.clamped(between: 0, and: 1), options = frame.options
        guard p > 0, p < 1 else { return p <= 0 ? a : b }
        let travel = offset(options.direction, in: bounds), strength = min(1, 1.6 * options.amount * sin(.pi * p))
        let across = CGVector(dx: -travel.dy / max(abs(travel.dy), 1) * bounds.width, dy: travel.dx / max(abs(travel.dx), 1) * bounds.height)
        var output = opaque(mix(a, b, smoothstep(ramp(p, from: 0.25, to: 0.75))), in: bounds)
        for index in 0..<4 {
            func random(_ salt: Int) -> Double { TransitionMasks.unitRandom(Int(frame.value(.seed)) * 977 + index * 8 + salt) }
            // Each at a pace of its own, from past one side to past the other.
            let along = -0.8 + 1.6 * p + 0.5 * (random(0) - 0.5) * (1 - abs(2 * p - 1)), aside = random(1) - 0.5
            let center = CIVector(x: bounds.midX + travel.dx * along + across.dx * aside, y: bounds.midY + travel.dy * along + across.dy * aside)
            let radius = bounds.width * (0.35 + 0.45 * random(2))
            // Some hotter, toward white.
            let hot = 0.25 * random(3), level = strength * (0.6 + 0.4 * random(4))
            func lit(_ value: Double) -> Double { (value + (1 - value) * hot) * level }
            let glow = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: center, "inputRadius0": radius * 0.35 * (1 - frame.value(.softness)), "inputRadius1": radius * (1 + frame.value(.softness)),
                "inputColor0": CIColor(red: lit(options.color.red), green: lit(options.color.green), blue: lit(options.color.blue)),
                "inputColor1": CIColor.black,
            ])!.outputImage!.cropped(to: bounds)
            output = glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: output])
        }
        return output.cropped(to: bounds)
    }
}
