import AVFoundation
import CoreImage
import Foundation

/// The backdrops of the viewer's processing notice (`ProcessingNotice`):
/// a waiting clip's first frame, read from the original as the notice
/// comes to that clip, blurred and darkened so it says which clip this is
/// without passing for its picture. The last few are held in memory, for
/// scrubbing back and forth, while their clips wait.
///
/// Only the one shown is read. Reading every waiting clip's took each
/// thread Swift's tasks share, and a project of 400 files opened for the
/// first time waited seconds for its first build behind them (F196 in
/// docs/code-review-notes.md), with 370 MB of them held.
@MainActor @Observable final class ProcessingPosters {
    private(set) var images: [ProcessingSpan.Poster: CGImage] = [:]
    /// Those held, the last shown at the end.
    @ObservationIgnored private var recent: [ProcessingSpan.Poster] = []
    @ObservationIgnored private var reading: (poster: ProcessingSpan.Poster, task: Task<Void, Never>)?

    /// Wide enough for a blurred backdrop; a small read.
    nonisolated static let width: CGFloat = 640
    /// How many are held.
    static let limit = 8

    /// The clips waiting are `spans` now: drops the posters of others.
    func keep(_ spans: [ProcessingSpan]) {
        guard !recent.isEmpty || reading != nil else { return }
        let wanted = Set(spans.compactMap(\.poster))
        if let reading, !wanted.contains(reading.poster) {
            reading.task.cancel()
            self.reading = nil
        }
        recent.removeAll { !wanted.contains($0) }
        for poster in images.keys where !wanted.contains(poster) { images[poster] = nil }
    }

    /// The notice covers the viewer for `span`: reads its poster unless it
    /// is held, instead of the one being read for another.
    func show(_ span: ProcessingSpan) {
        guard let poster = span.poster, reading?.poster != poster else { return }
        reading?.task.cancel()
        reading = nil
        if images[poster] != nil {
            recent.removeAll { $0 == poster }
            recent.append(poster)
            return
        }
        reading = (poster, Task { [weak self] in
            let image = await Self.backdrop(poster)
            guard let self, !Task.isCancelled else { return }
            self.reading = nil
            guard let image else { return }
            self.images[poster] = image
            self.recent.append(poster)
            if self.recent.count > Self.limit { self.images[self.recent.removeFirst()] = nil }
        })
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
