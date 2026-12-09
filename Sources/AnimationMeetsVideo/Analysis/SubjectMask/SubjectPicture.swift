import Accelerate
import CoreGraphics
import Foundation

/// A frame of footage as a subject mask reads it: 8-bit BGRA in the
/// footage's own values, row by row from the top, rows touching.
struct SubjectPicture: Sendable {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// `image` at its own size, its values left as they are.
    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// A length given for a frame 1080 pixels high, at this one's size.
    func scaled(_ length: Int) -> Int { SubjectMatte.scaled(length, height: height) }
}

/// What of a frame is the subject: 255 inside, 0 outside, row by row from
/// the top.
struct SubjectMatte: Equatable, Sendable {
    let width: Int
    let height: Int
    var values: [UInt8]

    init(width: Int, height: Int, values: [UInt8]) {
        precondition(values.count == width * height)
        self.width = width
        self.height = height
        self.values = values
    }

    static func scaled(_ length: Int, height: Int) -> Int {
        max(1, Int((Double(length * height) / 1080).rounded()))
    }

    /// The area both cover over the area either does; 1 when both are empty.
    func overlap(with other: SubjectMatte) -> Double {
        precondition(width == other.width && height == other.height)
        var both = 0, either = 0
        for (a, b) in zip(values, other.values) {
            if a > 127 || b > 127 { either += 1 }
            if a > 127 && b > 127 { both += 1 }
        }
        return either == 0 ? 1 : Double(both) / Double(either)
    }

    /// The highest value within `reach` pixels each way: the matte grown.
    func grown(by reach: Int) -> SubjectMatte {
        SubjectMatte(width: width, height: height, values: PlaneFilter.highest(values, width: width, height: height, reach: reach))
    }

    /// The lowest: the matte shrunk. What touches the frame's edge stays.
    func shrunk(by reach: Int) -> SubjectMatte {
        SubjectMatte(width: width, height: height, values: PlaneFilter.lowest(values, width: width, height: height, reach: reach))
    }
}

/// vImage's filters over a plane of bytes, edges ignoring what is outside.
enum PlaneFilter {
    static func highest(_ plane: [UInt8], width: Int, height: Int, reach: Int) -> [UInt8] {
        run(plane, width, height) { source, target in
            let size = vImagePixelCount(2 * reach + 1)
            return vImageMax_Planar8(source, target, nil, 0, 0, size, size, vImage_Flags(kvImageNoFlags))
        }
    }

    static func lowest(_ plane: [UInt8], width: Int, height: Int, reach: Int) -> [UInt8] {
        run(plane, width, height) { source, target in
            let size = vImagePixelCount(2 * reach + 1)
            return vImageMin_Planar8(source, target, nil, 0, 0, size, size, vImage_Flags(kvImageNoFlags))
        }
    }

    static func mean(_ plane: [UInt8], width: Int, height: Int, reach: Int) -> [UInt8] {
        run(plane, width, height) { source, target in
            let size = UInt32(2 * reach + 1)
            return vImageBoxConvolve_Planar8(source, target, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend))
        }
    }

    private static func run(
        _ plane: [UInt8], _ width: Int, _ height: Int,
        _ filter: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>) -> vImage_Error
    ) -> [UInt8] {
        var input = plane
        var output = [UInt8](repeating: 0, count: plane.count)
        let error = input.withUnsafeMutableBytes { from in
            output.withUnsafeMutableBytes { to in
                var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var target = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                return filter(&source, &target)
            }
        }
        precondition(error == kvImageNoError, "vImage error \(error)")
        return output
    }
}
