import CoreImage
import CoreVideo

/// Pictures drawn into memory, so what reads one doesn't work out again
/// how it was made: what a repeated look is drawn on (`PackageLooks`), and
/// the clips the viewer keeps (`ClipPictureCache`).
enum DrawnPicture {
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false]
        return MetalDevice.shared.map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }()

    /// The bytes `picture` takes drawn over `canvas` (output pixels); nil
    /// when it has no size there to draw.
    static func bytes(of picture: CIImage, within canvas: CGRect) -> Int? {
        size(of: picture, within: canvas).map { Int($0.width) * Int($0.height) * 8 }
    }

    private static func size(of picture: CIImage, within canvas: CGRect) -> CGRect? {
        let extent = picture.extent.intersection(canvas).integral
        return extent.isNull || extent.isEmpty || extent.isInfinite ? nil : extent
    }

    /// `picture` drawn over `canvas` in half floats, Core Image's own
    /// working precision, and finished; nil when it couldn't be.
    static func drawn(_ picture: CIImage, within canvas: CGRect) -> CIImage? {
        guard let extent = size(of: picture, within: canvas) else { return nil }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(
            nil, Int(extent.width), Int(extent.height), kCVPixelFormatType_64RGBAHalf, attributes as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer else { return nil }
        // A picture made from a pixel buffer takes its first row as the
        // top, so the top is drawn into the first row; finished before
        // anything reads it.
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = nil
        destination.isFlipped = true
        let placed = picture.cropped(to: extent).transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        guard (try? context.startTask(toRender: placed, to: destination).waitUntilCompleted()) != nil else { return nil }
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }
}
