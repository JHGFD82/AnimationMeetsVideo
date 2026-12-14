import Foundation

/// How many of a frame's pixels of each color are in its subject, and how
/// many outside. Drawn footage is painted from a few flat colors that stay
/// the same from drawing to drawing however far the character moves, so
/// the colors of good frames tell the subject in a bad one.
struct SubjectColors: Sendable {
    struct Count: Sendable {
        var bin: Int32
        var inside: Int32
        var outside: Int32
    }

    /// Only the colors the frame has, few of those there are.
    var counts: [Count]

    /// 32 steps of brightness by 64 of blueness by 64 of redness.
    static let binCount = 32 * 64 * 64

    @inline(__always)
    static func bin(blue: UInt8, green: UInt8, red: UInt8) -> Int {
        let b = Int(blue), r = Int(red)
        let luma = (r * 54 + Int(green) * 183 + b * 19) >> 8
        return (luma >> 3) << 12 | ((b - luma + 256) >> 3) << 6 | ((r - luma + 256) >> 3)
    }

    /// Counts `picture` against `matte`, leaving out the pixels near its
    /// edge, which may be on the wrong side of it.
    init(_ picture: SubjectPicture, matte: SubjectMatte) {
        let margin = picture.scaled(10)
        let surelyIn = matte.shrunk(by: margin).values, maybeIn = matte.grown(by: margin).values
        var inside = [Int32](repeating: 0, count: Self.binCount), outside = inside
        picture.pixels.withUnsafeBufferPointer { pixels in
            for i in 0..<surelyIn.count where surelyIn[i] != 0 || maybeIn[i] == 0 {
                let bin = Self.bin(blue: pixels[i * 4], green: pixels[i * 4 + 1], red: pixels[i * 4 + 2])
                if surelyIn[i] != 0 { inside[bin] += 1 } else { outside[bin] += 1 }
            }
        }
        counts = Self.counts(inside: inside, outside: outside)
    }

    /// Counts the pixels of `picture` that `inside` and `outside` mark,
    /// as they are, with no margin: for a small area, such as what a
    /// brush stroke painted in (`SubjectMasker.carried`), which a margin
    /// would leave nothing of.
    init(_ picture: SubjectPicture, inside isInside: [Bool], outside isOutside: [Bool]) {
        var inside = [Int32](repeating: 0, count: Self.binCount), outside = inside
        picture.pixels.withUnsafeBufferPointer { pixels in
            for i in 0..<min(isInside.count, isOutside.count) where isInside[i] || isOutside[i] {
                let bin = Self.bin(blue: pixels[i * 4], green: pixels[i * 4 + 1], red: pixels[i * 4 + 2])
                if isInside[i] { inside[bin] += 1 } else { outside[bin] += 1 }
            }
        }
        counts = Self.counts(inside: inside, outside: outside)
    }

    private static func counts(inside: [Int32], outside: [Int32]) -> [Count] {
        (0..<binCount).compactMap { bin in
            inside[bin] == 0 && outside[bin] == 0 ? nil : Count(bin: Int32(bin), inside: inside[bin], outside: outside[bin])
        }
    }
}

/// How likely each color is the subject's, from frames whose mattes are
/// trusted: 0 is the background's, 255 the subject's, and 128 a color in
/// neither, or as much in both.
struct SubjectPalette: Sendable {
    let likelihood: [UInt8]

    init(_ frames: some Sequence<SubjectColors>) {
        var inside = [Float](repeating: 0, count: SubjectColors.binCount), outside = inside
        for frame in frames {
            for count in frame.counts {
                inside[Int(count.bin)] += Float(count.inside)
                outside[Int(count.bin)] += Float(count.outside)
            }
        }
        // As shares of each side, so a small subject's colors count as much
        // as a large background's.
        inside = Self.shares(Self.smoothed(inside))
        outside = Self.shares(Self.smoothed(outside))
        let doubt: Float = 2e-6
        likelihood = zip(inside, outside).map { a, b in UInt8((255 * (a + doubt / 2) / (a + b + doubt)).rounded()) }
    }

    /// How far the palette agrees with the matte `frame` was counted by:
    /// the overlap of that matte and the one its colors alone would give.
    func agreement(with frame: SubjectColors) -> Double {
        var both = 0, either = 0
        for count in frame.counts {
            either += Int(count.inside)
            if likelihood[Int(count.bin)] > 128 {
                both += Int(count.inside)
                either += Int(count.outside)
            }
        }
        return either == 0 ? 0 : Double(both) / Double(either)
    }

    /// Each pixel's likelihood, averaged with those beside it against the
    /// noise of compression.
    func likelihoods(of picture: SubjectPicture) -> [UInt8] {
        var found = [UInt8](repeating: 0, count: picture.width * picture.height)
        picture.pixels.withUnsafeBufferPointer { pixels in
            likelihood.withUnsafeBufferPointer { likelihood in
                found.withUnsafeMutableBufferPointer { found in
                    for i in 0..<found.count {
                        found[i] = likelihood[SubjectColors.bin(blue: pixels[i * 4], green: pixels[i * 4 + 1], red: pixels[i * 4 + 2])]
                    }
                }
            }
        }
        return PlaneFilter.mean(found, width: picture.width, height: picture.height, reach: picture.scaled(2))
    }

    private static func shares(_ counts: [Float]) -> [Float] {
        let total = counts.reduce(0, +)
        return total > 0 ? counts.map { $0 / total } : counts
    }

    /// Spread a little into the neighboring colors, for shades in between.
    private static func smoothed(_ counts: [Float]) -> [Float] {
        var counts = counts
        for (step, size) in [(1, 64), (64, 64), (4096, 32)] {
            let from = counts
            for i in 0..<from.count {
                let place = i / step % size
                let before = place > 0 ? from[i - step] : 0, after = place < size - 1 ? from[i + step] : 0
                counts[i] = 0.5 * from[i] + 0.25 * (before + after)
            }
        }
        return counts
    }
}
