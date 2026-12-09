import CoreVideo
import Foundation
import Vision

/// Vision's guess at the subject of one frame. On drawn footage it finds
/// the character, with an edge a few pixels off and the gaps between hair
/// and arm filled in; person segmentation fails on drawn faces.
enum SubjectDetector {
    /// Nil where Vision finds no subject, or can't run.
    static func matte(of picture: SubjectPicture) -> SubjectMatte? {
        guard let buffer = pixelBuffer(of: picture) else { return nil }
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
            guard let found = request.results?.first, !found.allInstances.isEmpty else { return nil }
            return matte(from: try found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler))
        } catch {
            return nil
        }
    }

    private static func pixelBuffer(of picture: SubjectPicture) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        guard CVPixelBufferCreate(nil, picture.width, picture.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made) == kCVReturnSuccess,
              let buffer = made
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        picture.pixels.withUnsafeBytes { bytes in
            for y in 0..<picture.height {
                memcpy(base + y * rowBytes, bytes.baseAddress! + y * picture.width * 4, picture.width * 4)
            }
        }
        return buffer
    }

    private static func matte(from mask: CVPixelBuffer) -> SubjectMatte? {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        let rowBytes = CVPixelBufferGetBytesPerRow(mask)
        // Vision clears the frame's outermost pixels, so a subject cut by
        // the frame would seem to end before it: they repeat those inside.
        let margin = min(3, (min(width, height) - 1) / 2)
        var values = [UInt8](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            for y in 0..<height {
                let row = (base + min(max(y, margin), height - 1 - margin) * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width where row[min(max(x, margin), width - 1 - margin)] > 0.5 {
                    values[y * width + x] = 255
                }
            }
        }
        return SubjectMatte(width: width, height: height, values: values)
    }
}
