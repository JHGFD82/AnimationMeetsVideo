import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The kernels that color, grade and blend read their pictures by where
/// Core Image has put them (`KernelPlace`; F234 in
/// docs/code-review-notes.md): a small picture in a larger frame, whole or
/// a part of it at a time, is the picture drawn alone, moved.
@Suite struct KernelPlaceTests {
    private static let width = 60, height = 44
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    @Test func anInputIsFoundByItsRegion() {
        let same = CGRect(x: 0, y: 0, width: 60, height: 44)
        #expect(KernelPlace(of: same, in: same).offset == SIMD2(0, 0))
        // A pixel more all round: the output's first is outside the input.
        #expect(KernelPlace(of: same, in: same.insetBy(dx: -1, dy: -1)).offset == SIMD2(-1, -1))
        // A tile, counted from the top.
        let tile = KernelPlace(of: same, in: CGRect(x: 20, y: 4, width: 10, height: 10))
        #expect(tile.offset == SIMD2(20, 30))
        #expect(tile.size == SIMD2(60, 44))
    }

    /// Every pixel its own color, opaque.
    private static func picture() throws -> CIImage {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ] as CFDictionary, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let p = (base + y * row).assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
                p[x * 4] = 0.2 + 0.6 * Float16(x) / Float16(width)
                p[x * 4 + 1] = 0.2 + 0.6 * Float16(y) / Float16(height)
                p[x * 4 + 2] = Float16((x + y) % 5) * 0.1 + 0.3
                p[x * 4 + 3] = 1
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    /// RGBA by row from the top.
    private static func values(_ image: CIImage, _ rect: CGRect) -> [Float] {
        var out = [Float](repeating: -1, count: Int(rect.width) * Int(rect.height) * 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: Int(rect.width) * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
        }
        return out
    }

    @Test(arguments: ["conform", "grade", "blend"])
    func aPictureInALargerFrameIsThePictureMoved(_ kernel: String) throws {
        let picture = try Self.picture(), extent = picture.extent
        let worked: CIImage = switch kernel {
        case "conform":
            ColorConform.conform(picture, from: SourceColors(primaries: .smpteC, transfer: .rec709), to: .rec709)
        case "grade":
            try #require(ColorProcessor.grade(picture, [ColorOp(kind: .exposure, value: SIMD4(0.5, 0, 0, 0))], in: .rec709, over: extent))
        default:
            try #require(BlendProcessor.blend(
                picture, with: picture.transformed(by: CGAffineTransform(translationX: 7, y: 3)), mode: .multiply, amount: 1,
                keepsBackdrop: false, over: extent
            ))
        }
        let alone = Self.values(worked, extent)
        #expect(alone != Self.values(picture, extent), "the kernel ran")

        let frame = CGRect(x: 0, y: 0, width: 100, height: 60), moved = CGPoint(x: 20, y: 8)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: frame)
        // Placed as the compositor places a clip, over black.
        let placed = worked.transformed(by: CGAffineTransform(translationX: moved.x, y: moved.y)).composited(over: black)
        // The whole frame, then parts of it: the left bar and some of the
        // picture, the middle, the bottom right.
        for rect in [frame, CGRect(x: 0, y: 0, width: 40, height: 60), CGRect(x: 33, y: 17, width: 31, height: 22), CGRect(x: 50, y: 0, width: 50, height: 30)] {
            let found = Self.values(placed, rect)
            var worst: Float = 0, where_ = ""
            for y in 0..<Int(rect.height) {
                for x in 0..<Int(rect.width) {
                    // In the picture's rows, from its top.
                    let px = x + Int(rect.minX - moved.x), py = y + Int((moved.y + extent.height) - rect.maxY)
                    let inside = px >= 0 && px < Self.width && py >= 0 && py < Self.height
                    for c in 0..<3 {
                        let wanted = inside ? alone[(py * Self.width + px) * 4 + c] : 0
                        let off = abs(found[(y * Int(rect.width) + x) * 4 + c] - wanted)
                        if off > worst { (worst, where_) = (off, "\(x),\(y)") }
                    }
                }
            }
            #expect(worst < 0.002, "\(kernel) in \(rect): \(worst) off at \(where_)")
        }
    }
}
