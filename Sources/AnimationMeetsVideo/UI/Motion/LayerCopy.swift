import QuartzCore

/// Copies what layers show without drawing any of it again: new layers
/// that share the pixels the old ones already have, which the system's
/// render server draws as it drew those. It costs a little for each layer,
/// however many pixels they have, where a picture (`MotionStage.picture`)
/// has every view draw itself while the click waits.
///
/// It copies what layers are made of in SwiftUI's and AppKit's panels: their
/// contents, colors, borders, corners, shadows, masks, shapes and gradients.
/// A blur of what is behind, and video, are the system's to draw and come
/// out empty, so it isn't for a part of the window with those.
@MainActor
enum LayerCopy {
    /// `rect` of what is in `root`, both in `root`'s own coordinates, as a
    /// layer `rect` large, without those in `left` and what is in them. `isFlipped`
    /// says whether what it is put in counts y from the top.
    static func copy(of root: CALayer, in rect: CGRect, leavingOut left: [CALayer], into isFlipped: Bool) -> CALayer {
        // Its inside is `root`'s own space, turned the way `root`'s is: the
        // pixels are kept the way up they were drawn for.
        let window = CALayer()
        window.isGeometryFlipped = root.contentsAreFlipped() != isFlipped
        window.bounds = rect
        window.masksToBounds = true
        if let whole = copy(root, showing: rect, leavingOut: left) {
            whole.isGeometryFlipped = false
            whole.anchorPoint = .zero
            whole.transform = CATransform3DIdentity
            whole.position = root.bounds.origin
            window.addSublayer(whole)
        }
        return window
    }

    /// A copy of `layer` and what is in it; nil for one that shows nothing
    /// of `rect`, in its own coordinates. Without a `rect`, all of it.
    private static func copy(_ layer: CALayer, showing rect: CGRect?, leavingOut left: [CALayer]) -> CALayer? {
        guard !left.contains(where: { $0 === layer }), !layer.isHidden, layer.opacity > 0 else { return nil }
        let isInSight = rect.map { layer.bounds.intersects($0) } ?? true
        if layer.masksToBounds, !isInSight { return nil }
        let inside = (layer.sublayers ?? []).compactMap { sublayer in
            copy(sublayer, showing: rect.map { layer.convert($0, to: sublayer) }, leavingOut: left)
        }
        // A shadow reaches past its layer, and a shape may.
        guard !inside.isEmpty || isInSight || layer.shadowOpacity > 0 || layer is CAShapeLayer else { return nil }

        let copy = sameKind(as: layer)
        copy.anchorPoint = layer.anchorPoint
        copy.anchorPointZ = layer.anchorPointZ
        copy.bounds = layer.bounds
        copy.position = layer.position
        copy.zPosition = layer.zPosition
        copy.transform = layer.transform
        copy.sublayerTransform = layer.sublayerTransform
        copy.isGeometryFlipped = layer.isGeometryFlipped
        copy.isDoubleSided = layer.isDoubleSided
        copy.masksToBounds = layer.masksToBounds
        copy.opacity = layer.opacity
        copy.allowsGroupOpacity = layer.allowsGroupOpacity
        copy.isOpaque = layer.isOpaque
        copy.contentsScale = layer.contentsScale
        copy.contentsGravity = layer.contentsGravity
        copy.contentsRect = layer.contentsRect
        copy.contentsCenter = layer.contentsCenter
        copy.contentsFormat = layer.contentsFormat
        copy.minificationFilter = layer.minificationFilter
        copy.magnificationFilter = layer.magnificationFilter
        copy.contents = tinted(layer) ?? layer.contents
        copy.backgroundColor = layer.backgroundColor
        copy.cornerRadius = layer.cornerRadius
        copy.cornerCurve = layer.cornerCurve
        copy.maskedCorners = layer.maskedCorners
        copy.borderWidth = layer.borderWidth
        copy.borderColor = layer.borderColor
        copy.shadowColor = layer.shadowColor
        copy.shadowOffset = layer.shadowOffset
        copy.shadowOpacity = layer.shadowOpacity
        copy.shadowPath = layer.shadowPath
        copy.shadowRadius = layer.shadowRadius
        copy.filters = layer.filters
        copy.compositingFilter = layer.compositingFilter
        copy.mask = layer.mask.flatMap { self.copy($0, showing: nil, leavingOut: []) }
        for sublayer in inside { copy.addSublayer(sublayer) }
        return copy
    }

    /// The widest and tallest a layer of text or a symbol is.
    private static let largestTinted = CGSize(width: 600, height: 40)

    /// A small layer's contents drawn again, for one that may be colored as
    /// it is shown: SwiftUI's text and symbols are, by something a layer
    /// doesn't give away, and would come out black. Nil for the rest: what
    /// is large, has layers in it, or is a picture with nothing to see
    /// through.
    private static func tinted(_ layer: CALayer) -> CGImage? {
        let size = layer.bounds.size
        guard let contents = layer.contents, layer.sublayers?.isEmpty != false, size.width > 0, size.height > 0,
              size.width <= largestTinted.width, size.height <= largestTinted.height
        else { return nil }
        if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            switch (contents as! CGImage).alphaInfo {
            case .none, .noneSkipFirst, .noneSkipLast: return nil
            default: break
            }
        }
        let scale = layer.contentsScale
        guard let space = CGColorSpace(name: CGColorSpace.displayP3), let context = CGContext(
            data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        layer.render(in: context)
        return context.makeImage()
    }

    /// A new layer of `layer`'s kind, with what only that kind has. Any
    /// other draws into its contents, and a plain layer shows those.
    private static func sameKind(as layer: CALayer) -> CALayer {
        switch layer {
        case let shape as CAShapeLayer:
            let copy = CAShapeLayer()
            copy.path = shape.path
            copy.fillColor = shape.fillColor
            copy.fillRule = shape.fillRule
            copy.strokeColor = shape.strokeColor
            copy.strokeStart = shape.strokeStart
            copy.strokeEnd = shape.strokeEnd
            copy.lineWidth = shape.lineWidth
            copy.lineCap = shape.lineCap
            copy.lineJoin = shape.lineJoin
            copy.miterLimit = shape.miterLimit
            copy.lineDashPattern = shape.lineDashPattern
            copy.lineDashPhase = shape.lineDashPhase
            return copy
        case let gradient as CAGradientLayer:
            let copy = CAGradientLayer()
            copy.colors = gradient.colors
            copy.locations = gradient.locations
            copy.startPoint = gradient.startPoint
            copy.endPoint = gradient.endPoint
            copy.type = gradient.type
            return copy
        default: return CALayer()
        }
    }
}
