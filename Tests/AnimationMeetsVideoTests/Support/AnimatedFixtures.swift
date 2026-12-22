import Foundation

/// GIF and animated PNG files written byte by byte, so they can hold what
/// ImageIO never writes: frames covering part of the picture, clear pixels
/// in them, and each way of disposing of the last.
enum AnimatedFixtures {
    /// A frame: a rectangle of palette indexes, 0 being clear.
    struct Frame {
        var x = 0, y = 0
        var width: Int, height: Int
        var pixels: [UInt8]
        /// In hundredths of a second.
        var delay = 10
        var disposal = Disposal.keep

        /// A rectangle of one color.
        static func fill(
            _ color: UInt8, x: Int = 0, y: Int = 0, width: Int = side, height: Int = side, delay: Int = 10, disposal: Disposal = .keep
        ) -> Frame {
            Frame(x: x, y: y, width: width, height: height, pixels: Array(repeating: color, count: width * height), delay: delay, disposal: disposal)
        }
    }

    /// What becomes of a frame before the next is drawn.
    enum Disposal: CaseIterable, Sendable {
        case keep, clear, previous
    }

    static let side = 24
    /// Clear, black, white, red, green, blue, gray, yellow.
    static let palette: [(UInt8, UInt8, UInt8)] = [
        (0, 0, 0), (0, 0, 0), (255, 255, 255), (255, 0, 0), (0, 255, 0), (0, 0, 255), (128, 128, 128), (255, 255, 0),
    ]

    /// What each frame shows, as palette indexes over the whole picture.
    static func shown(_ frames: [Frame]) -> [[UInt8]] {
        var canvas = [UInt8](repeating: 0, count: side * side)
        return frames.map { frame in
            let before = canvas
            for row in 0..<frame.height {
                for column in 0..<frame.width where frame.pixels[row * frame.width + column] != 0 {
                    canvas[(frame.y + row) * side + frame.x + column] = frame.pixels[row * frame.width + column]
                }
            }
            defer {
                switch frame.disposal {
                case .keep: break
                case .previous: canvas = before
                case .clear:
                    for row in 0..<frame.height {
                        for column in 0..<frame.width { canvas[(frame.y + row) * side + frame.x + column] = 0 }
                    }
                }
            }
            return canvas
        }
    }

    // MARK: GIF

    static func gif(_ frames: [Frame]) -> Data {
        var data = Data("GIF89a".utf8)
        func word(_ value: Int) { data.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)]) }
        word(side); word(side)
        data.append(contentsOf: [0xF2, 0, 0])
        for (r, g, b) in palette { data.append(contentsOf: [r, g, b]) }
        for frame in frames {
            let disposal: UInt8 = switch frame.disposal { case .keep: 1; case .clear: 2; case .previous: 3 }
            data.append(contentsOf: [0x21, 0xF9, 4, disposal << 2 | 1])
            word(frame.delay)
            data.append(contentsOf: [0, 0, 0x2C])
            word(frame.x); word(frame.y); word(frame.width); word(frame.height)
            data.append(contentsOf: [0, 3])
            // LZW that never builds on its table: a clear code before every
            // few pixels keeps each code four bits.
            var bits = 0, held = 0, packed = [UInt8]()
            func put(_ code: Int) {
                held |= code << bits
                bits += 4
                while bits >= 8 { packed.append(UInt8(held & 0xFF)); held >>= 8; bits -= 8 }
            }
            for (index, pixel) in frame.pixels.enumerated() {
                if index % 4 == 0 { put(8) }
                put(Int(pixel))
            }
            put(9)
            if bits > 0 { packed.append(UInt8(held & 0xFF)) }
            for start in stride(from: 0, to: packed.count, by: 255) {
                let block = packed[start..<min(start + 255, packed.count)]
                data.append(UInt8(block.count))
                data.append(contentsOf: block)
            }
            data.append(0)
        }
        data.append(0x3B)
        return data
    }

    // MARK: APNG

    static func apng(_ frames: [Frame]) throws -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func long(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) } }
        func short(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
        func chunk(_ name: String, _ content: [UInt8]) {
            let named = Array(name.utf8) + content
            data.append(contentsOf: long(content.count) + named + long(Int(crc(named))))
        }
        chunk("IHDR", long(side) + long(side) + [8, 6, 0, 0, 0])
        chunk("acTL", long(frames.count) + long(0))
        var sequence = 0
        for (index, frame) in frames.enumerated() {
            let disposal: UInt8 = switch frame.disposal { case .keep: 0; case .clear: 1; case .previous: 2 }
            chunk("fcTL", long(sequence) + long(frame.width) + long(frame.height) + long(frame.x) + long(frame.y)
                + short(frame.delay) + short(100) + [disposal, 1])
            sequence += 1
            var rows = [UInt8]()
            for row in 0..<frame.height {
                rows.append(0)
                for pixel in frame.pixels[(row * frame.width)..<((row + 1) * frame.width)] {
                    let (r, g, b) = palette[Int(pixel)]
                    rows += [r, g, b, pixel == 0 ? 0 : 255]
                }
            }
            let packed = [0x78, 0x9C] + Array(try (Data(rows) as NSData).compressed(using: .zlib) as Data) + long(Int(adler(rows)))
            if index == 0 {
                chunk("IDAT", packed)
            } else {
                chunk("fdAT", long(sequence) + packed)
                sequence += 1
            }
        }
        chunk("IEND", [])
        return data
    }

    private static func crc(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
        }
    }

    private static func adler(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        return b << 16 | a
    }
}
