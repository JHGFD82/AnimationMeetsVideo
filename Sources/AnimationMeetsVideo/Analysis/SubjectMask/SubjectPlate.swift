import Foundation

/// A shot's background as a still camera sees it (docs/subject-mask.md,
/// "The background plate"): each pixel's color where Vision is sure it is
/// the background, and how much it varies. Where it hardly varies, the
/// camera and that part of the set are still, and a pixel of a frame
/// matching it, it and all round it, is the background, whatever the
/// subject's colors say: furniture as dark as the subject's hair stays out.
/// Under a moving camera no pixel stays the same, and the plate takes
/// nothing out.
struct SubjectPlate: Sendable {
    /// How far from Vision's matte a pixel is surely the background, for a
    /// frame 1080 high: Vision's edge is a few pixels off.
    static let margin = 16
    /// The most a steady pixel's channels vary, as a standard deviation.
    static let steady: Float = 6
    /// The least a frame's channel must differ from a steady pixel's to be
    /// something else: more than the grain, at three deviations.
    static let tolerance: Float = 12

    let width: Int
    let height: Int
    private var sums: [Float]
    private var squares: [Float]
    private var seen: [UInt16]
    private var looked = 0
    /// Each pixel's color and how much it varies, once `finish`ed; the
    /// spread is infinite where the pixel was seen too seldom.
    private var means: [Float] = []
    private var spread: [Float] = []

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        sums = Array(repeating: 0, count: width * height * 3)
        squares = sums
        seen = Array(repeating: 0, count: width * height)
    }

    /// Counts what `picture` shows outside `found`, Vision's matte of it.
    /// A frame Vision found nothing in says nothing: the subject may be
    /// anywhere in it.
    mutating func add(_ picture: SubjectPicture, found: SubjectMatte?) {
        guard picture.width == width, picture.height == height, let found, found.width == width, found.height == height else { return }
        looked += 1
        let near = found.grown(by: picture.scaled(Self.margin)).values
        picture.pixels.withUnsafeBufferPointer { pixels in
            sums.withUnsafeMutableBufferPointer { sums in
                squares.withUnsafeMutableBufferPointer { squares in
                    for i in 0..<near.count where near[i] <= 127 {
                        seen[i] += 1
                        for channel in 0..<3 {
                            let value = Float(pixels[i * 4 + channel])
                            sums[i * 3 + channel] += value
                            squares[i * 3 + channel] += value * value
                        }
                    }
                }
            }
        }
    }

    /// Settles which pixels are steady: seen as the background in a fifth
    /// of the frames looked at, and at least 10, varying little.
    mutating func finish() {
        let least = max(10, looked / 5)
        means = Array(repeating: 0, count: sums.count)
        spread = Array(repeating: .infinity, count: seen.count)
        for i in seen.indices where Int(seen[i]) >= least {
            var most: Float = 0
            for channel in 0..<3 {
                let mean = sums[i * 3 + channel] / Float(seen[i])
                means[i * 3 + channel] = mean
                most = max(most, max(0, squares[i * 3 + channel] / Float(seen[i]) - mean * mean).squareRoot())
            }
            spread[i] = most
        }
        sums = []
        squares = []
    }

    /// `matte` with the subject taken out wherever `picture` shows the
    /// steady background, at a pixel and all round it.
    func removing(from matte: SubjectMatte, picture: SubjectPicture) -> SubjectMatte {
        guard !means.isEmpty, picture.width == width, picture.height == height, matte.width == width, matte.height == height else {
            return matte
        }
        var differs = [UInt8](repeating: 255, count: width * height)
        picture.pixels.withUnsafeBufferPointer { pixels in
            for i in differs.indices where spread[i] <= Self.steady {
                var most: Float = 0
                for channel in 0..<3 { most = max(most, abs(Float(pixels[i * 4 + channel]) - means[i * 3 + channel])) }
                if most <= max(Self.tolerance, 3 * spread[i]) { differs[i] = 0 }
            }
        }
        let around = PlaneFilter.highest(differs, width: width, height: height, reach: picture.scaled(2))
        var removed = matte
        for i in removed.values.indices where around[i] == 0 { removed.values[i] = 0 }
        return removed
    }
}
