import Foundation

/// Settles the pixels of a frame not yet known to be the subject or the
/// background, from those that are: both spread into the unknown, over
/// plain color first and ink last, so they meet along the drawn outline
/// (a watershed), or where there is none, where the brightness steps. The
/// outline can't say which side of it is the character, and has gaps, but
/// says exactly where the edge is.
enum InkSnap {
    static let unknown: UInt8 = 0, background: UInt8 = 1, subject: UInt8 = 2
    /// The least ink that is a line and not noise.
    static let inked: UInt8 = 8

    struct Lines: Sendable {
        /// How much darker than what is either side each pixel is, where
        /// that is a thin line: 0 on flat color, however dark.
        var ink: [UInt8]
        /// How hard each pixel is to spread over: its ink, twice, and how
        /// much the brightness changes there.
        var barrier: [UInt8]
    }

    /// With `usesInk` off, for footage without outlines, there is no ink:
    /// only steps in brightness bar the watershed, and no outline is taken
    /// with the subject.
    static func lines(of picture: SubjectPicture, usesInk: Bool = true) -> Lines {
        let width = picture.width, height = picture.height
        var luma = [UInt8](repeating: 0, count: width * height)
        picture.pixels.withUnsafeBufferPointer { pixels in
            luma.withUnsafeMutableBufferPointer { luma in
                for i in 0..<luma.count {
                    let blue = Int(pixels[i * 4]), green = Int(pixels[i * 4 + 1]), red = Int(pixels[i * 4 + 2])
                    luma[i] = UInt8((red * 54 + green * 183 + blue * 19) >> 8)
                }
            }
        }
        let high = PlaneFilter.highest(luma, width: width, height: height, reach: 1)
        let low = PlaneFilter.lowest(luma, width: width, height: height, reach: 1)
        guard usesInk else {
            return Lines(ink: .init(repeating: 0, count: luma.count), barrier: luma.indices.map { high[$0] - low[$0] })
        }
        let reach = picture.scaled(3)
        var closed = PlaneFilter.highest(luma, width: width, height: height, reach: reach)
        closed = PlaneFilter.lowest(closed, width: width, height: height, reach: reach)
        closed.withUnsafeMutableBufferPointer { closed in
            luma.withUnsafeBufferPointer { luma in
                for i in 0..<closed.count { closed[i] = closed[i] > luma[i] ? closed[i] - luma[i] : 0 }
            }
        }
        let barrier = closed.indices.map { UInt8(min(255, 2 * Int(closed[$0]) + Int(high[$0]) - Int(low[$0]))) }
        return Lines(ink: closed, barrier: barrier)
    }

    /// `labels` with nothing left unknown, as a matte. The outline goes
    /// with the subject.
    static func settled(_ labels: [UInt8], lines: Lines, width: Int, height: Int) -> SubjectMatte {
        var labels = labels
        var queues = [[Int32]](repeating: [], count: 256)
        labels.withUnsafeMutableBufferPointer { labels in
            lines.barrier.withUnsafeBufferPointer { barrier in
                func spread(from i: Int, at level: Int) {
                    let x = i % width, y = i / width
                    for ny in max(0, y - 1)...min(height - 1, y + 1) {
                        for nx in max(0, x - 1)...min(width - 1, x + 1) {
                            let n = ny * width + nx
                            guard labels[n] == unknown else { continue }
                            labels[n] = labels[i]
                            queues[max(level, Int(barrier[n]))].append(Int32(n))
                        }
                    }
                }
                // Known pixels beside unknown ones start it. All are found
                // before any spreads, so what spreads doesn't start again.
                var edge: [Int] = []
                for y in 0..<height {
                    for x in 0..<width where labels[y * width + x] != unknown {
                        let i = y * width + x
                        if (x > 0 && labels[i - 1] == unknown) || (x < width - 1 && labels[i + 1] == unknown)
                            || (y > 0 && labels[i - width] == unknown) || (y < height - 1 && labels[i + width] == unknown) {
                            edge.append(i)
                        }
                    }
                }
                for i in edge { spread(from: i, at: 0) }
                for level in 0..<256 {
                    var next = 0
                    while next < queues[level].count {
                        spread(from: Int(queues[level][next]), at: level)
                        next += 1
                    }
                    queues[level] = []
                }
            }
        }
        var matte = SubjectMatte(width: width, height: height, values: labels.map { $0 == subject ? 255 : 0 })
        // The sides met along the middle of the line; its outer half is
        // the subject's too.
        let reach = SubjectMatte.scaled(2, height: height)
        for _ in 0..<reach {
            let grown = matte.grown(by: 1).values
            for i in 0..<grown.count where grown[i] != 0 && lines.ink[i] >= inked { matte.values[i] = 255 }
        }
        // Faint ink leaves the line dashed: its breaks are closed.
        return matte.grown(by: reach).shrunk(by: reach)
    }
}
