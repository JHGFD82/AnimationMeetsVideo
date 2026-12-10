import CoreGraphics
import Foundation
import Vision

/// A person's fix to the subject of one frame (docs/subject-mask.md,
/// "Click to fix" and "The brush"), in the frame's own terms: where, from
/// the top left as fractions of its size, and what.
struct SubjectEdit: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable, CaseIterable {
        /// The flat area under the point is the background.
        case remove
        /// The flat area under the point, and its outline, is the subject.
        case add
        /// The whole thing under the point, as macOS's click to segment
        /// finds it, is the subject.
        case object
        /// What the brush's stroke covers is the background.
        case brushOut
        /// What the brush's stroke covers is the subject.
        case brushIn

        /// Painted with the brush, so with a stroke.
        var isBrush: Bool { self == .brushOut || self == .brushIn }
    }

    var x: Double
    var y: Double
    var kind: Kind
    /// The brush's stroke, for `brushOut` and `brushIn`: where `x` and `y`
    /// is its first point.
    var stroke: SubjectStroke?
}

/// A stroke of the brush on a frame (docs/subject-mask.md, "The brush"):
/// the points it went through, from the top left as fractions of the
/// frame's size, and how far round them it paints, as a fraction of the
/// frame's height. A single point is a dab.
struct SubjectStroke: Hashable, Sendable {
    var points: [SIMD2<Double>]
    var radius: Double

    /// The pixels of a `width` × `height` frame the stroke covers.
    func pixels(width: Int, height: Int) -> [Int] {
        guard !points.isEmpty, width > 0, height > 0 else { return [] }
        let r = max(0.5, radius * Double(height))
        let scaled = points.map { SIMD2($0.x * Double(width), $0.y * Double(height)) }
        let xs = scaled.map(\.x), ys = scaled.map(\.y)
        let minX = max(0, Int((xs.min()! - r).rounded(.down))), maxX = min(width - 1, Int((xs.max()! + r).rounded(.up)))
        let minY = max(0, Int((ys.min()! - r).rounded(.down))), maxY = min(height - 1, Int((ys.max()! + r).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return [] }
        let segments = scaled.count == 1 ? [(scaled[0], scaled[0])] : Array(zip(scaled, scaled.dropFirst()))
        var covered: [Int] = []
        for y in minY...maxY {
            for x in minX...maxX {
                let p = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
                if segments.contains(where: { Self.distanceSquared(p, $0.0, $0.1) <= r * r }) { covered.append(y * width + x) }
            }
        }
        return covered
    }

    /// The squared distance from `p` to the segment from `a` to `b`.
    static func distanceSquared(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a, ap = p - a
        let length = (ab * ab).sum()
        let t = length > 0 ? min(1, max(0, (ap * ab).sum() / length)) : 0
        let d = ap - ab * t
        return (d * d).sum()
    }
}

/// What the person's fixes make of a frame.
enum SubjectFixing {
    /// How high the barrier (`InkSnap.Lines`) may be inside one flat area:
    /// an outline, or a change of color, stops it.
    static let flat: UInt8 = 20

    /// Labels for `picture` saying what `edits` settle, `InkSnap.unknown`
    /// elsewhere. Later edits win where two meet.
    static func labels(
        _ edits: [SubjectEdit], picture: SubjectPicture, lines: InkSnap.Lines,
        segment: (SubjectPicture, CGPoint) -> SubjectMatte? = SubjectDetector.object
    ) -> [UInt8] {
        let width = picture.width, height = picture.height
        var labels = [UInt8](repeating: InkSnap.unknown, count: width * height)
        for edit in edits {
            let point = CGPoint(x: edit.x * Double(width), y: edit.y * Double(height))
            switch edit.kind {
            case .remove:
                for i in area(at: point, lines: lines, width: width, height: height) { labels[i] = InkSnap.background }
            case .add:
                let found = area(at: point, lines: lines, width: width, height: height)
                for i in withOutline(found, lines: lines, picture: picture) { labels[i] = InkSnap.subject }
            case .object:
                guard let object = segment(picture, point), object.width == width, object.height == height else { continue }
                for i in object.values.indices where object.values[i] != 0 { labels[i] = InkSnap.subject }
            case .brushOut, .brushIn:
                let label = edit.kind == .brushOut ? InkSnap.background : InkSnap.subject
                for i in (edit.stroke?.pixels(width: width, height: height) ?? []) { labels[i] = label }
            }
        }
        return labels
    }

    /// `matte` with what `labels` (from `labels(_:…)`) settle.
    static func applying(_ labels: [UInt8], to matte: SubjectMatte) -> SubjectMatte {
        var values = matte.values
        for i in values.indices {
            if labels[i] == InkSnap.subject { values[i] = 255 } else if labels[i] == InkSnap.background { values[i] = 0 }
        }
        return SubjectMatte(width: matte.width, height: matte.height, values: values)
    }

    /// The flat area at `point`: the pixels joined to it without crossing
    /// an outline or a change of color. A point on a line takes the
    /// nearest flat pixel. Empty when there is none near.
    static func area(at point: CGPoint, lines: InkSnap.Lines, width: Int, height: Int) -> [Int] {
        let barrier = lines.barrier
        let px = min(max(Int(point.x), 0), width - 1), py = min(max(Int(point.y), 0), height - 1)
        var seed: Int?
        let reach = SubjectMatte.scaled(6, height: height)
        var best = Int.max
        for dy in -reach...reach {
            for dx in -reach...reach {
                let x = px + dx, y = py + dy
                guard x >= 0, y >= 0, x < width, y < height, barrier[y * width + x] < flat else { continue }
                let distance = dx * dx + dy * dy
                if distance < best {
                    best = distance
                    seed = y * width + x
                }
            }
        }
        guard let seed else { return [] }
        var seen = [Bool](repeating: false, count: width * height)
        var found = [seed]
        seen[seed] = true
        var next = 0
        while next < found.count {
            let i = found[next], x = i % width
            next += 1
            for j in [x > 0 ? i - 1 : -1, x < width - 1 ? i + 1 : -1, i - width, i + width]
            where j >= 0 && j < seen.count && !seen[j] && barrier[j] < flat {
                seen[j] = true
                found.append(j)
            }
        }
        return found
    }

    /// `area` and the ink round it, as far as an outline is thick: what
    /// the subject is grown into once settled (`InkSnap.settled`).
    private static func withOutline(_ area: [Int], lines: InkSnap.Lines, picture: SubjectPicture) -> [Int] {
        let width = picture.width, height = picture.height
        var inside = [UInt8](repeating: 0, count: width * height)
        for i in area { inside[i] = 255 }
        let grown = PlaneFilter.highest(inside, width: width, height: height, reach: picture.scaled(2))
        return grown.indices.filter { inside[$0] != 0 || (grown[$0] != 0 && lines.ink[$0] >= InkSnap.inked) }
    }
}

extension SubjectDetector {
    /// The thing under `point` (pixels from the top left), as macOS's click
    /// to segment finds it, at the picture's size; nil before macOS 27,
    /// or when its model can't be had. Waits for it on this thread, so
    /// only off Swift's cooperative pool (`SampleReading`).
    static func object(_ picture: SubjectPicture, at point: CGPoint) -> SubjectMatte? {
        guard #available(macOS 27, *), let image = picture.cgImage else { return nil }
        let seed = NormalizedPoint(x: point.x / Double(picture.width), y: 1 - point.y / Double(picture.height))
        let mask = SampleReading.waiting { () async throws -> CGImage? in
            let request = GenerateIterativeSegmentationRequest(seedPoint: seed)
            request.qualityLevel = .accurate
            if await request.assetStatus != .ready {
                let progress = ProgressManager(totalCount: 1)
                try await request.downloadAssets(progress: progress.subprogress(assigningCount: 1))
            }
            return try await ImageRequestHandler(image).perform(request).map { try $0.cgImage }
        }
        guard let mask = mask ?? nil else { return nil }
        return SubjectMatte(mask, width: picture.width, height: picture.height)
    }
}

extension SubjectPicture {
    /// As an image, for Vision.
    var cgImage: CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

extension SubjectMatte {
    /// `mask` drawn at `width`×`height`, half or more white the subject.
    init?(_ mask: CGImage, width: Int, height: Int) {
        var gray = [UInt8](repeating: 0, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, values: gray.map { $0 >= 128 ? 255 : 0 })
    }
}
