import CoreGraphics
import Foundation
import Vision

/// A person's fix to the subject of one frame (docs/subject-mask.md,
/// "Click to fix"), in the frame's own terms: where, from the top left as
/// fractions of its size, and what.
struct SubjectEdit: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable, CaseIterable {
        /// The flat area under the point is the background.
        case remove
        /// The flat area under the point, and its outline, is the subject.
        case add
        /// The whole thing under the point, as macOS's click to segment
        /// finds it, is the subject.
        case object
    }

    var x: Double
    var y: Double
    var kind: Kind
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
