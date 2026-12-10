import AVFoundation
import CoreImage
import Foundation

/// The backdrops of the viewer's processing notice (`ProcessingNotice`):
/// each waiting clip's first frame, read once from the original, blurred
/// and darkened so it says which clip this is without passing for its
/// picture. Held in memory only while the clip waits; dropped as its copy
/// is made.
@MainActor @Observable final class ProcessingPosters {
    private(set) var images: [ProcessingSpan.Poster: CGImage] = [:]
    @ObservationIgnored private var reading: [ProcessingSpan.Poster: Task<Void, Never>] = [:]

    /// Wide enough for a blurred backdrop; a small read.
    nonisolated static let width: CGFloat = 640

    /// Reads the posters of `spans` not held yet, and drops the rest.
    func keep(_ spans: [ProcessingSpan]) {
        let wanted = Set(spans.compactMap(\.poster))
        for (poster, task) in reading where !wanted.contains(poster) {
            task.cancel()
            reading[poster] = nil
        }
        for poster in images.keys where !wanted.contains(poster) { images[poster] = nil }
        for poster in wanted where images[poster] == nil && reading[poster] == nil {
            reading[poster] = Task { [weak self] in
                let image = await Self.backdrop(poster)
                guard let self, !Task.isCancelled else { return }
                self.reading[poster] = nil
                if let image { self.images[poster] = image }
            }
        }
    }

    func image(for span: ProcessingSpan) -> CGImage? {
        span.poster.flatMap { images[$0] }
    }

    /// The frame at `poster`, blurred and darkened.
    nonisolated static func backdrop(_ poster: ProcessingSpan.Poster) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: poster.url))
        generator.appliesPreferredTrackTransform = true
        // Blurred, so a frame or two out is as good, and quicker to find.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
        generator.maximumSize = CGSize(width: width, height: width)
        guard let frame = try? await generator.image(at: poster.time).image, !Task.isCancelled else { return nil }
        return blurred(frame)
    }

    /// `frame` blurred by a fortieth of its width and darkened to 40%.
    nonisolated static func blurred(_ frame: CGImage) -> CGImage? {
        let image = CIImage(cgImage: frame)
        let extent = image.extent
        let dimmed = image.clampedToExtent()
            .applyingGaussianBlur(sigma: extent.width / 40)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.4, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.4, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.4, w: 0),
            ])
            .cropped(to: extent)
        // Worked in sRGB, not linear light, so 40% is as the eye sees it.
        let working = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CIContext(options: [.cacheIntermediates: false, .workingColorSpace: working]).createCGImage(dimmed, from: extent)
    }
}
