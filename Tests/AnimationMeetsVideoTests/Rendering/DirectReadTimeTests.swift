import AppKit
import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Pictures read straight from a file show the frame the timeline does,
/// in files that stamp frames on a coarser timescale than their rate's (a
/// Matroska file remuxed to MP4, MPEG-TS): many of their frames start a
/// hair after their time, where the frame before still shows
/// (`MediaTrackInfo.videoReadNudge`; code-review-notes.md, F227).
@Suite(.serialized) struct DirectReadTimeTests {
    private static let frame = CMTime(value: 1001, timescale: 24000)

    private func movie(_ timescale: CMTimeScale) async throws -> (URL, MediaClip) {
        let url = FileManager.default.temporaryDirectory.appending(path: "rounded-\(UUID().uuidString).mov")
        try await ReviewFixtures.writeCompressedMovie(to: url, picture: .held(hold: 1), timing: .constant(Self.frame), count: 40, mediaTimeScale: timescale)
        return (url, MediaClip(
            name: "Rounded", kind: .video, url: url, duration: CMTimeMultiply(Self.frame, multiplier: 40), frameRate: 24000 / 1001,
            colorSpace: .rec709, codecName: "H.264"
        ))
    }

    /// The number in a picture, drawn at 8 bits a channel first: a freeze
    /// frame has 16.
    private func number(_ image: CGImage?) -> Int? {
        guard let image, let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage().flatMap(ReviewFixtures.frameNumber)
    }

    @Test(arguments: [CMTimeScale(1000), 90_000, 600])
    @MainActor func eachReadShowsTheFrameAskedFor(_ timescale: CMTimeScale) async throws {
        let (url, media) = try await movie(timescale)
        defer { try? FileManager.default.removeItem(at: url) }
        let png = url.deletingPathExtension().appendingPathExtension("png")
        defer { try? FileManager.default.removeItem(at: png) }
        for index in 10..<17 {
            let time = CMTimeMultiply(Self.frame, multiplier: Int32(index))
            try await FreezeFrameCapture.write(media, at: time, to: png)
            #expect(number(CGImageSourceCreateWithURL(png as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }) == index, "freeze frame \(index)")
            let thumbnail = await FrameThumbnails.image(url: url, time: time, height: 180)
            #expect(number(thumbnail?.cgImage(forProposedRect: nil, context: nil, hints: nil)) == index, "thumbnail \(index)")
            let trim = TrimPreviewModel()
            trim.show(.file(url), first: time, last: time, labelFirst: time, labelLast: time)
            try await waitUntil("the trim preview") { trim.lastFrame != nil }
            #expect(number(trim.firstFrame) == index, "trim preview \(index)")
        }
    }
}
