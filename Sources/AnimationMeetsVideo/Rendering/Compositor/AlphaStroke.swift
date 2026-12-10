import CoreImage
import Foundation

/// A Stroke with no shapes above it to follow strokes the edge of what
/// the picture covers (docs/effects.md, "Shapes"): the edge a Subject
/// Mask, a Path Mask, a Matte or a key cut, or the footage's own alpha.
/// It has no outline to work from, only pixels, so the ring is the alpha
/// grown and shrunk round every pixel (Core Image's morphology): its
/// corners are round whatever the Join, and Cap and Dash, which need a
/// line, do nothing.
enum AlphaStroke {
    /// `picture` with `style` stroked round its alpha, in output pixels,
    /// `scale` of them a frame pixel, and kept to `canvas`. `paint` gives
    /// the stroke's color or gradient over a rectangle of output pixels.
    static func stroke(_ picture: CIImage, _ style: ShapeStroke, scale: CGFloat, canvas: CGRect, paint: (CGRect) -> CIImage?) -> CIImage {
        let width = CGFloat(style.width) * scale, offset = CGFloat(style.offset) * scale
        let reach = width + abs(offset) + 2
        let region = picture.extent.insetBy(dx: -reach, dy: -reach).intersection(canvas)
        guard width > 0, !region.isNull, !region.isEmpty else { return picture }
        let limit = max(canvas.width, canvas.height)
        // The alpha as an opaque gray picture, which morphology grows and
        // shrinks alike in every channel. Outside the picture it is clear.
        let alphaOnly = CIVector(x: 0, y: 0, z: 0, w: 1)
        let alpha = picture.composited(over: CIImage(color: .clear).cropped(to: region))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": alphaOnly, "inputGVector": alphaOnly, "inputBVector": alphaOnly,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            .cropped(to: region)
        func grown(_ image: CIImage, by radius: CGFloat) -> CIImage {
            guard radius > 0 else { return image }
            return image.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: min(radius, limit)]).cropped(to: region)
        }
        func shrunk(_ image: CIImage, by radius: CGFloat) -> CIImage {
            guard radius > 0 else { return image }
            return image.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: min(radius, limit)]).cropped(to: region)
        }
        // Moved out (or in) first, as a shape's outline is.
        let outline = offset > 0 ? grown(alpha, by: offset) : shrunk(alpha, by: -offset)
        let outer: CIImage, inner: CIImage
        switch style.edge {
        case .center: (outer, inner) = (grown(outline, by: width / 2), shrunk(outline, by: width / 2))
        case .inside: (outer, inner) = (outline, shrunk(outline, by: width))
        case .outside: (outer, inner) = (grown(outline, by: width), outline)
        }
        // What the outer covers and the inner doesn't.
        let ring = outer.applyingFilter("CIMultiplyCompositing", parameters: [
            kCIInputBackgroundImageKey: inner.applyingFilter("CIColorInvert"),
        ]).cropped(to: region)
        guard let painted = paint(region) else { return picture }
        let stroke = painted.cropped(to: region).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: ring,
        ])
        return stroke.composited(over: picture)
    }
}
