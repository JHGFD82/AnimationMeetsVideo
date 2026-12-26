import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What a ProRes 422 export loses by playing a stretch from its render,
/// encoded a second time, against compositing it again: the outlines
/// movie at half opacity over the gradient one (`ReviewFixtures`), every
/// stretch rendered first, exported as ProRes 4444 (which never reuses
/// renders, so the reference) and as ProRes 422 with and without the
/// renders. Each frame is read back as 8-bit BGRA and compared with the
/// reference's: the largest and mean difference of any channel, and PSNR.
/// Phase 7, "Background renders in export" (code-review-plan.md).
///
///     REUSE_QUALITY=1 swift test --filter RenderReuseQualityProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["REUSE_QUALITY"] != nil))
struct RenderReuseQualityProbe {
    static let frames = 48

    struct Difference: CustomStringConvertible {
        var largest = 0
        var sum = 0.0
        var squares = 0.0
        var count = 0

        var mean: Double { sum / Double(max(count, 1)) }
        var psnr: Double {
            let mse = squares / Double(max(count, 1))
            return mse == 0 ? .infinity : 10 * log10(255 * 255 / mse)
        }

        var description: String {
            String(format: "largest %d, mean %.3f, PSNR %.1f dB over %d values", largest, mean, psnr, count)
        }
    }

    private static func pixels(of url: URL) async throws -> [[UInt8]] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        var frames: [[UInt8]] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
                let row = CVPixelBufferGetBytesPerRow(buffer)
                guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw CocoaError(.fileReadCorruptFile) }
                let base = address.assumingMemoryBound(to: UInt8.self)
                var frame: [UInt8] = []
                frame.reserveCapacity(width * height * 3)
                for y in 0..<height {
                    for x in 0..<width {
                        let pixel = base + y * row + x * 4
                        frame.append(pixel[0]); frame.append(pixel[1]); frame.append(pixel[2])
                    }
                }
                frames.append(frame)
            }
        }
        return frames
    }

    private static func compare(_ a: [[UInt8]], _ b: [[UInt8]]) -> Difference {
        var difference = Difference()
        for (frameA, frameB) in zip(a, b) {
            for (x, y) in zip(frameA, frameB) {
                let d = abs(Int(x) - Int(y))
                difference.largest = max(difference.largest, d)
                difference.sum += Double(d)
                difference.squares += Double(d * d)
                difference.count += 1
            }
        }
        return difference
    }

    @Test func aReusedRenderAgainstCompositingAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-reuse-quality-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appending(path: "Probe.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)

        let frameDuration = CMTime(value: 1, timescale: 24)
        let gradient = root.appending(path: "gradient.mov"), outlines = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeMovie(to: gradient, picture: .gradient, timing: .constant(frameDuration), count: Self.frames)
        try await ReviewFixtures.writeMovie(to: outlines, picture: .outlines, timing: .constant(frameDuration), count: Self.frames)
        func media(_ url: URL) -> MediaClip {
            MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(Self.frames), timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let placedBottom = project.importClip(media(gradient), intoTimeline: t)
        let placedTop = project.importClip(media(outlines), intoTimeline: t)
        _ = try #require(placedBottom)
        let top = try #require(placedTop)
        project.setOpacity(50, ofClip: top.clipID, in: t)

        let cache = RenderCache(packageURL: package)
        let built = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let needed = built.segments.filter(\.needsRender)
        #expect(!needed.isEmpty)
        for segment in needed { try await SegmentRenderer.render(segment, from: built, into: cache) }

        let reference = root.appending(path: "4444.mov"), live = root.appending(path: "422-live.mov"), reused = root.appending(path: "422-reused.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: reference, cache: cache)
        let reusedCount = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: reused, cache: cache)
        let liveCount = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: live, cache: nil)
        #expect(reusedCount == needed.count)
        #expect(liveCount == 0)

        let (r, l, u) = (try await Self.pixels(of: reference), try await Self.pixels(of: live), try await Self.pixels(of: reused))
        #expect(r.count == Self.frames && l.count == Self.frames && u.count == Self.frames)
        print("RenderReuseQualityProbe: \(needed.count) stretches rendered, \(r.count) frames at \(ReviewFixtures.width)x\(ReviewFixtures.height)")
        print("RenderReuseQualityProbe: 422 composited again against 4444: \(Self.compare(l, r))")
        print("RenderReuseQualityProbe: 422 from renders against 4444:      \(Self.compare(u, r))")
        print("RenderReuseQualityProbe: 422 from renders against composited: \(Self.compare(u, l))")
    }
}
