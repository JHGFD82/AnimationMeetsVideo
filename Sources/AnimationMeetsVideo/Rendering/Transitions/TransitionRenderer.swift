import CoreImage
import Foundation

/// Draws the transitions that need both whole pictures, the one before and
/// the one after (`TransitionKind.drawsTwoPictures`), for
/// `LayeredCompositor`.
///
/// Both pictures fill the output, in its coordinates: Core Image's, from
/// the bottom left. Settings measured in the timeline's frame (a center,
/// a direction) are turned over to match. Like the compositor, it works on
/// the frames' encoded values.
enum TransitionRenderer {
    static func draw(
        _ frame: TransitionFrame, from before: CIImage, to after: CIImage, in bounds: CGRect,
        mattes: MatteMapSet = MatteMapSet()
    ) -> CIImage {
        let a = before.cropped(to: bounds)
        let b = after.cropped(to: bounds)
        let p = frame.progress.clamped(between: 0, and: 1)
        let options = frame.options
        switch frame.kind {
        case .dipToColor:
            let color = CIImage(color: CIColor(red: options.color.red, green: options.color.green, blue: options.color.blue))
                .cropped(to: bounds)
            // Held, it is all color from this far in to as far from the end.
            let ways = 1 - frame.value(.hold)
            if p < 0.5 { return mix(a, color, p * 2 / ways) }
            return mix(color, b, 1 - (1 - p) * 2 / ways)
        case .additiveDissolve:
            // Each picture is at full strength through its half, so the
            // middle is both added together, as a film lab's.
            let out = min(1, 2 * (1 - p)), into = min(1, 2 * p)
            return glowing(add(scaled(opaque(a, in: bounds), red: out, green: out, blue: out),
                               scaled(opaque(b, in: bounds), red: into, green: into, blue: into)), by: frame.value(.glow) * sin(.pi * p))
        case .channelDissolve:
            // Red crosses first and blue last, or the other way round.
            let step = 0.4 * frame.value(.spread)
            let first = ramp(p, from: 0, to: 1 - 2 * step), green = ramp(p, from: step, to: 1 - step), last = ramp(p, from: 2 * step, to: 1)
            let (red, blue) = frame.value(.reversed) > 0.5 ? (last, first) : (first, last)
            return add(scaled(opaque(a, in: bounds), red: 1 - red, green: 1 - green, blue: 1 - blue),
                       scaled(opaque(b, in: bounds), red: red, green: green, blue: blue))
        case .blurDissolve:
            // Up to 6% of the width at full amount, at its most halfway.
            let radius = 0.06 * bounds.width * options.amount * sin(.pi * p)
            return glowing(
                mix(blurred(a, radius: radius, in: bounds), blurred(b, radius: radius, in: bounds), smoothstep(p)), by: frame.value(.glow) * sin(.pi * p)
            )
        case .lightLeak:
            return leaked(a, b, frame, in: bounds)
        case .wipe:
            return wiped(a, b, frame, in: bounds)
        case .iris:
            // Reversed, the shape closes on the picture before.
            let closes = frame.value(.reversed) > 0.5, open = closes ? 1 - p : p
            let mask = TransitionMasks.iris(
                options.shape, center: point(options.center, in: bounds), progress: open, turned: frame.value(.turns) * 2 * .pi * (1 - open),
                softness: frame.value(.softness), in: bounds
            )
            return closes ? reveal(a, over: b, mask: mask) : reveal(b, over: a, mask: mask)
        case .clockWipe:
            return reveal(b, over: a, mask: TransitionMasks.clock(
                center: point(options.center, in: bounds), progress: p, from: frame.value(.startAngle) * .pi / 180, hands: Int(frame.value(.hands)),
                backward: frame.value(.reversed) > 0.5, softness: frame.value(.softness), in: bounds
            ))
        case .blinds:
            return reveal(b, over: a, mask: TransitionMasks.blinds(
                options.direction, count: options.count, progress: p, stagger: frame.value(.stagger), softness: frame.value(.softness), in: bounds
            ))
        case .grid:
            return reveal(b, over: a, mask: TransitionMasks.grid(
                columns: options.count, order: options.order, progress: p, span: frame.value(.cellFade), seed: Int(frame.value(.seed)), in: bounds
            ))
        case .halftone:
            return reveal(b, over: a, mask: TransitionMasks.halftone(
                offset(options.direction, in: bounds), count: options.count, progress: p, stagger: frame.value(.stagger), in: bounds
            ))
        case .matteWipe:
            // Brightest parts of the map first, as a film dissolve keys on
            // the picture itself. The ends are exact even where the map is
            // at full brightness.
            guard p > 0, p < 1 else { return p <= 0 ? a : b }
            let map = matteMap(options.matte, grain: frame.value(.grain), seed: Int(frame.value(.seed)), in: bounds, mattes: mattes)
            return reveal(b, over: a, mask: LayeredCompositor.revealMask(of: map, LumaReveal(
                progress: p, keysIncoming: true, softness: LumaReveal.softness(frame.value(.softness)), darkestFirst: frame.value(.reversed) > 0.5
            )))
        case .push:
            // Both move together, the next picture pushing the other off.
            let travel = offset(options.direction, in: bounds)
            let leaving = a.transformed(by: CGAffineTransform(translationX: travel.dx * p, y: travel.dy * p))
            let arriving = b.transformed(by: CGAffineTransform(translationX: travel.dx * (p - 1), y: travel.dy * (p - 1)))
            return streaked(arriving.composited(over: leaving).cropped(to: bounds), by: frame.value(.blur) * sin(.pi * p), along: travel, in: bounds)
        case .split:
            // The picture before opens in two halves, sideways for left or
            // right, up and down for up or down.
            var first = bounds, second = bounds
            let shift: CGVector
            if options.direction.isHorizontal {
                first.size.width = bounds.width / 2
                second = first.offsetBy(dx: bounds.width / 2, dy: 0)
                shift = CGVector(dx: bounds.width / 2 * p, dy: 0)
            } else {
                first.size.height = bounds.height / 2
                second = first.offsetBy(dx: 0, dy: bounds.height / 2)
                shift = CGVector(dx: 0, dy: bounds.height / 2 * p)
            }
            let lower = a.cropped(to: first).transformed(by: CGAffineTransform(translationX: -shift.dx, y: -shift.dy))
            let upper = a.cropped(to: second).transformed(by: CGAffineTransform(translationX: shift.dx, y: shift.dy))
            let settling = 1 + frame.value(.settle) * (1 - p)
            let behind = settling == 1 ? b : scaled(b, by: settling, about: CGPoint(x: bounds.midX, y: bounds.midY))
            return upper.composited(over: lower).composited(over: behind).cropped(to: bounds)
        case .zoom:
            return zoomed(a, b, frame, in: bounds)
        case .whipPan:
            return whipped(a, b, frame, in: bounds)
        case .slices:
            return sliced(a, b, frame, in: bounds)
        case .crossZoom:
            return crossZoomed(a, b, progress: p, options: options, in: bounds)
        case .flip:
            // A card turned half over about its middle: the picture before
            // on its front, the next one on its back.
            let sign = options.direction == .left || options.direction == .down ? -1.0 : 1.0
            let angle = sign * .pi * p
            let card = abs(angle) < .pi / 2
                ? turned(a, by: angle, horizontally: options.direction.isHorizontal, depth: 0, camera: camera(frame), in: bounds)
                : turned(b, by: angle - sign * .pi, horizontally: options.direction.isHorizontal, depth: 0, camera: camera(frame), in: bounds)
            return over(options.color, pulledBack(card, frame, in: bounds), in: bounds)
        case .cube:
            // Two faces of a cube turning a quarter turn about its center,
            // half the frame's width (or height) behind the screen, so the
            // pictures travel in the direction set.
            let horizontal = options.direction.isHorizontal
            // Turning positively brings the next face in from the right,
            // or from the top.
            let sign = options.direction == .left || options.direction == .down ? 1.0 : -1.0
            let half = (horizontal ? bounds.width : bounds.height) / 2
            let angle = sign * .pi / 2 * p
            let leaving = turned(a, by: angle, horizontally: horizontal, depth: half, camera: camera(frame), in: bounds)
            let arriving = turned(b, by: angle - sign * .pi / 2, horizontally: horizontal, depth: half, camera: camera(frame), in: bounds)
            return over(options.color, pulledBack(leaving.composited(over: arriving), frame, in: bounds), in: bounds)
        case .doors:
            return opened(a, b, frame, in: bounds)
        case .pageCurl:
            // The picture before peels away like a page, toward the
            // direction set.
            let angle: Double
            switch options.direction {
            case .left: angle = 0
            case .right: angle = .pi
            case .up: angle = .pi / 2
            case .down: angle = -.pi / 2
            }
            let shading = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.25)).cropped(to: bounds)
            return a.applyingFilter("CIPageCurlTransition", parameters: [
                kCIInputTargetImageKey: b,
                "inputBacksideImage": a,
                kCIInputShadingImageKey: shading,
                kCIInputExtentKey: CIVector(cgRect: bounds),
                kCIInputTimeKey: p,
                // Measured counterclockwise.
                kCIInputAngleKey: angle - frame.value(.tilt) * .pi / 180,
                kCIInputRadiusKey: max(bounds.width, bounds.height) * max(0.24 * frame.value(.curl), 0.01),
            ]).cropped(to: bounds)
        case .pixelate:
            // Blocks grow to their largest halfway, where the pictures
            // change, then shrink away. Up to a tenth of the width at full
            // amount.
            let grown = min(1, (1 - abs(2 * p - 1)) / (1 - frame.value(.hold)))
            let block = 1 + options.amount * 0.1 * bounds.width * grown
            let picture = mix(a, b, smoothstep(ramp(p, from: 0.45, to: 0.55)))
            guard block >= 2 else { return picture }
            return picture.clampedToExtent()
                .applyingFilter("CIPixellate", parameters: [
                    kCIInputCenterKey: CIVector(x: bounds.midX, y: bounds.midY),
                    kCIInputScaleKey: block,
                ])
                .cropped(to: bounds)
        case .ripple:
            if p <= 0 { return a }
            if p >= 1 { return b }
            let center = point(options.center, in: bounds)
            // Core Image looks a wave's slope up in the shading, a lit ball;
            // one of a single color lay over still parts too. The pictures
            // go on past their edges, where the waves reach.
            return a.cropped(to: bounds).clampedToExtent().applyingFilter("CIRippleTransition", parameters: [
                kCIInputTargetImageKey: b.cropped(to: bounds).clampedToExtent(),
                kCIInputShadingImageKey: CIImage(color: .clear).cropped(to: bounds),
                kCIInputCenterKey: CIVector(x: center.x, y: center.y),
                kCIInputExtentKey: CIVector(cgRect: bounds),
                kCIInputTimeKey: p,
                kCIInputWidthKey: max(bounds.width, bounds.height) * max(0.3 * frame.value(.waveWidth), 0.01),
                kCIInputScaleKey: options.amount * 0.1 * bounds.width,
            ]).cropped(to: bounds)
        case .speedLines:
            return rushed(a, b, frame, in: bounds, mattes: mattes)
        case .glitch:
            return glitched(a, b, frame, in: bounds)
        case .morph:
            // Each picture is pulled part way along the motion between
            // them, the one before forward and the next one back, and they
            // dissolve. The amount scales how far they follow it. Without
            // a measured motion it is a plain dissolve.
            guard p > 0, p < 1 else { return p <= 0 ? a : b }
            if let field = BlockMatchFlow.field(from: a, to: b, progress: p, in: bounds),
               let leaving = MorphFlow.warped(a, along: field, by: -p * options.amount, in: bounds),
               let arriving = MorphFlow.warped(b, along: field, by: (1 - p) * options.amount, in: bounds) {
                return mix(leaving, arriving, p)
            }
            return mix(a, b, p)
        case .crossDissolve, .filmDissolve, .slide, .spin, .crossfade, .equalPowerCrossfade, .linearCrossfade:
            // Drawn on the clip alone by the compositor, or for sound not
            // drawn at all; never asked for.
            return mix(a, b, p)
        }
    }

    // MARK: - Helpers

    /// A cross zoom. In and out, the picture before rushes toward the
    /// camera and the next one settles out of the same rush. Forward and
    /// back, the camera goes on the same way through the cut: one picture
    /// is `zoomLarge` and the other `zoomSmall` where they change, and the
    /// small one is mirrored past its edges to fill the frame. The blur,
    /// bulge and fringing are strongest halfway. The bulge swells a picture
    /// that is enlarged and pinches one that is shrunk: swelling that one
    /// too would undo its zoom in the middle, where it is looked at.
    static func crossZoomed(_ a: CIImage, _ b: CIImage, progress p: Double, options: TransitionOptions, in bounds: CGRect) -> CIImage {
        let center = point(options.center, in: bounds)
        let strength = sin(.pi * p)
        let leavingScale: Double, arrivingScale: Double, crossing: Double
        // How far each picture is from rest, 1 where they change.
        let out = 4 * p * p, into = 4 * (1 - p) * (1 - p)
        switch options.zoomMotion {
        case .inAndOut:
            leavingScale = 1 + 3 * p * p
            arrivingScale = 1 + 3 * (1 - p) * (1 - p)
            crossing = smoothstep(ramp(p, from: 0.35, to: 0.65))
        case .forward, .back:
            let forward = options.zoomMotion == .forward
            leavingScale = pow(forward ? zoomLarge : zoomSmall, out)
            arrivingScale = pow(forward ? zoomSmall : zoomLarge, into)
            // Quicker, since pictures this different in size look doubled
            // while both show.
            crossing = smoothstep(ramp(p, from: 0.44, to: 0.56))
        }
        func zoomed(_ image: CIImage, by scale: Double) -> CIImage {
            let filled = scale < 1 ? mirrored(image, in: bounds) : image
            let lens = options.bulge * strength * (scale < 1 ? -1 : 1)
            return zoomBlurred(bulged(scaled(filled, by: scale, about: center), by: lens, center: center, in: bounds),
                               amount: options.amount * 0.08 * bounds.width * strength, center: center, in: bounds)
        }
        // Only the pictures that show are drawn: the other's scale runs
        // far past what it has at the change.
        let picture: CIImage
        if crossing <= 0 {
            picture = zoomed(a, by: leavingScale)
        } else if crossing >= 1 {
            picture = zoomed(b, by: arrivingScale)
        } else {
            picture = mix(zoomed(a, by: leavingScale), zoomed(b, by: arrivingScale), crossing)
        }
        return fringed(picture, by: options.fringing * strength, center: center, in: bounds)
    }

    private static let zoomLarge = 3.0
    private static let zoomSmall = 1.0 / 3

    /// `image`, filling `bounds`, with mirror images of itself carried out
    /// in every direction, so its edges meet without a seam.
    static func mirrored(_ image: CIImage, in bounds: CGRect) -> CIImage {
        let acrossRight = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * bounds.maxX, ty: 0)
        let acrossTop = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * bounds.maxY)
        let cell = CGRect(x: bounds.minX, y: bounds.minY, width: 2 * bounds.width, height: 2 * bounds.height)
        let picture = image.cropped(to: bounds)
        let row = picture.composited(over: picture.transformed(by: acrossRight))
        // Over a clear cell, so a picture that doesn't reach its edges
        // still repeats at the frame's size.
        return row.composited(over: row.transformed(by: acrossTop))
            .composited(over: CIImage(color: .clear).cropped(to: cell))
            .applyingFilter("CIAffineTile", parameters: [kCIInputTransformKey: NSAffineTransform()])
    }

    /// `image` swollen about `center` as through a lens, or pinched for an
    /// `amount` under 0, from -1 to 1. Not cut to `bounds`, which it is
    /// sized by.
    static func bulged(_ image: CIImage, by amount: Double, center: CGPoint, in bounds: CGRect) -> CIImage {
        guard abs(amount) > 0.001 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIBumpDistortion", parameters: [
                kCIInputCenterKey: CIVector(x: center.x, y: center.y),
                kCIInputRadiusKey: 0.6 * max(bounds.width, bounds.height),
                kCIInputScaleKey: 0.6 * amount,
            ])
    }

    /// `image` over black with its colors parted away from `center`, red
    /// farthest and blue not at all, by up to 6% at full `amount`. None is
    /// drawn smaller, which would leave an edge bare.
    static func fringed(_ image: CIImage, by amount: Double, center: CGPoint, in bounds: CGRect) -> CIImage {
        guard amount > 0.001 else { return image }
        let base = opaque(image, in: bounds)
        let red = scaled(scaled(base, red: 1, green: 0, blue: 0), by: 1 + 0.06 * amount, about: center).cropped(to: bounds)
        let green = scaled(scaled(base, red: 0, green: 1, blue: 0), by: 1 + 0.03 * amount, about: center).cropped(to: bounds)
        let blue = scaled(base, red: 0, green: 0, blue: 1)
        return add(add(green, red), blue).cropped(to: bounds)
    }

    /// `image`, filling `bounds`, turned by `angle` about the middle line
    /// running across the way it moves (an upright line when
    /// `horizontally`), that line `depth` behind the screen, then seen in
    /// perspective from in front, `camera` times the frame's longer side
    /// away. Nothing when it is edge on or facing
    /// away.
    static func turned(_ image: CIImage, by angle: Double, horizontally: Bool, depth: Double, camera distance: Double = 2, in bounds: CGRect) -> CIImage {
        let w = Double(bounds.width), h = Double(bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let camera = distance * max(w, h)
        // The picture faces the camera when the axis's normal does.
        guard cos(angle) > 0.01 else { return CIImage.empty() }
        func project(_ x: Double, _ y: Double) -> CIVector {
            // In the picture's own plane, measured from its middle, which
            // sits `depth` in front of the turning axis.
            var (px, py, pz) = (x, y, -depth)
            if horizontally {
                (px, pz) = (px * cos(angle) + pz * sin(angle), -px * sin(angle) + pz * cos(angle))
            } else {
                (py, pz) = (py * cos(angle) + pz * sin(angle), -py * sin(angle) + pz * cos(angle))
            }
            let scale = camera / (camera + pz + depth)
            return CIVector(x: center.x + px * scale, y: center.y + py * scale)
        }
        return image.cropped(to: bounds).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": project(-w / 2, h / 2),
            "inputTopRight": project(w / 2, h / 2),
            "inputBottomRight": project(w / 2, -h / 2),
            "inputBottomLeft": project(-w / 2, -h / 2),
        ])
    }

    /// A whole frame's travel in `direction`, in the output's coordinates.
    static func offset(_ direction: TransitionDirection, in bounds: CGRect) -> CGVector {
        let step = direction.step
        // The timeline's frame measures y downward, the output upward.
        return CGVector(dx: step.dx * bounds.width, dy: -step.dy * bounds.height)
    }

    /// `image` scaled by `factor` about `center`.
    static func scaled(_ image: CIImage, by factor: Double, about center: CGPoint) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(scaleX: factor, y: factor))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
    }

    /// `image` with a zoom blur of `amount` toward `center`, cut to `bounds`.
    static func zoomBlurred(_ image: CIImage, amount: Double, center: CGPoint, in bounds: CGRect) -> CIImage {
        let framed = image.cropped(to: bounds)
        guard amount > 0.5 else { return framed }
        return framed.clampedToExtent()
            .applyingFilter("CIZoomBlur", parameters: [
                kCIInputCenterKey: CIVector(x: center.x, y: center.y),
                kCIInputAmountKey: amount,
            ])
            .cropped(to: bounds)
    }

    /// A matte wipe's map, filling the output: a video's frame from
    /// `mattes` stretched to it, or fixed noise in small blocks, gray in every channel.
    static func matteMap(_ source: MatteSource, grain: Double = 0.5, seed: Int = 0, in bounds: CGRect, mattes: MatteMapSet) -> CIImage {
        if case .clip(let id) = source, let frame = mattes.images[id], frame.extent.width > 0, frame.extent.height > 0 {
            let extent = frame.extent
            return frame
                .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
                    .concatenating(CGAffineTransform(scaleX: bounds.width / extent.width, y: bounds.height / extent.height))
                    .concatenating(CGAffineTransform(translationX: bounds.minX, y: bounds.minY)))
                .cropped(to: bounds)
        }
        // From an eighth of the usual size to eight times it.
        let block = max(2, bounds.width / 160 * (grain == 0.5 ? 1 : pow(8, 2 * grain - 1)))
        let red = CIVector(x: 1, y: 0, z: 0, w: 0)
        // Its alpha is random as well, and the matrix divides by it: without
        // being multiplied by it first, half the blocks came out past white
        // and showed at once.
        return CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(translationX: -CGFloat(seed * 37 % 7919), y: -CGFloat(seed * 53 % 6007)))
            .premultiplyingAlpha()
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": red, "inputGVector": red, "inputBVector": red,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: block, y: block).concatenating(CGAffineTransform(translationX: bounds.minX, y: bounds.minY)))
            .cropped(to: bounds)
    }

    /// `b` where `mask` is white, `a` where it is black.
    static func reveal(_ b: CIImage, over a: CIImage, mask: CIImage) -> CIImage {
        b.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: a,
            kCIInputMaskImageKey: mask,
        ])
    }

    /// A point given as fractions of the frame from its top left, in the
    /// output's coordinates, which measure from the bottom left.
    static func point(_ fraction: CGPoint, in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + fraction.x * bounds.width, y: bounds.minY + (1 - fraction.y) * bounds.height)
    }

    /// `a` blended toward `b` by `t`.
    static func mix(_ a: CIImage, _ b: CIImage, _ t: Double) -> CIImage {
        if t <= 0 { return a }
        if t >= 1 { return b }
        return a.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: b,
            kCIInputTimeKey: t,
        ])
    }

    /// `image` over black, so it has no transparent parts for color math.
    static func opaque(_ image: CIImage, in bounds: CGRect) -> CIImage {
        image.composited(over: CIImage(color: .black).cropped(to: bounds))
    }

    /// An opaque image with its color channels scaled.
    static func scaled(_ image: CIImage, red: Double, green: Double, blue: Double) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: red, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: green, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: blue, w: 0),
        ])
    }

    /// Two opaque images added together.
    static func add(_ a: CIImage, _ b: CIImage) -> CIImage {
        b.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: a])
    }

    /// `image` over `color`, so it has no transparent parts.
    static func over(_ color: TransitionColor, _ image: CIImage, in bounds: CGRect) -> CIImage {
        image.composited(over: CIImage(color: CIColor(red: color.red, green: color.green, blue: color.blue)).cropped(to: bounds)).cropped(to: bounds)
    }

    /// `image` brightened, up to double for an `amount` of 1.
    static func glowing(_ image: CIImage, by amount: Double) -> CIImage {
        amount > 0.001 ? scaled(image, red: 1 + amount, green: 1 + amount, blue: 1 + amount) : image
    }

    /// `image`, filling `bounds`, blurred along `travel` as by moving, by up
    /// to a tenth of the width for an `amount` of 1.
    static func streaked(_ image: CIImage, by amount: Double, along travel: CGVector, in bounds: CGRect) -> CIImage {
        let radius = 0.1 * bounds.width * amount
        guard radius > 0.5 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: radius, kCIInputAngleKey: atan2(travel.dy, travel.dx)])
            .cropped(to: bounds)
    }

    /// `image` blurred by `radius`, its edges carried out so they don't
    /// darken.
    static func blurred(_ image: CIImage, radius: Double, in bounds: CGRect) -> CIImage {
        guard radius > 0.5 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: bounds)
    }

    /// 0 up to `from`, 1 from `to`, a straight line between.
    static func ramp(_ value: Double, from: Double, to: Double) -> Double {
        guard to > from else { return value >= to ? 1 : 0 }
        return ((value - from) / (to - from)).clamped(between: 0, and: 1)
    }

    /// An S-shaped 0 to 1, flat at both ends.
    static func smoothstep(_ t: Double) -> Double {
        let x = t.clamped(between: 0, and: 1)
        return x * x * (3 - 2 * x)
    }
}
