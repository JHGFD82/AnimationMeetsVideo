import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Rough seeks that stray: on a timeline whose top layer ends early, a seek
/// allowed to land near its target lands instead on that layer's last
/// frame, seconds outside its tolerance (docs/rendering.md, "Scrubbing").
@MainActor
@Suite(.serialized) struct RoughSeekStrayTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// Writes `frames` frames of `luma` as ProRes 422, as the viewer's
    /// copies are.
    private func writeProRes(to url: URL, luma: UInt8, frames: Int, width: Int = 128, height: Int = 72) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.mediaTimeScale = 24_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), Int32(luma), CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2)) // real time: polls the writer's input, ready again within milliseconds
            }
            adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(index) * 1001, timescale: 24_000))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    private func addProRes(to fixture: inout DrawingFixture, luma: UInt8, frames: Int) async throws {
        let url = fixture.directory.appending(path: "prores-\(UUID().uuidString).mov")
        try await writeProRes(to: url, luma: luma, frames: frames)
        let media = MediaClip(
            name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: Int64(frames) * 1001, timescale: 24_000),
            frameRate: 24_000.0 / 1001, colorSpace: .rec709, codecName: "Apple ProRes 422"
        )
        let placed = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        _ = try #require(placed)
    }

    /// A 60 s clip under an 11.6 s one, both ProRes at 23.976 fps, parked
    /// at `time`. Small H.264 clips didn't stray.
    private func parked(at time: Double) async throws -> (PlaybackModel, DrawingFixture) {
        var fixture = try DrawingFixture()
        try await addProRes(to: &fixture, luma: 60, frames: 1440)
        try await addProRes(to: &fixture, luma: 200, frames: 278)
        let composed = try await fixture.build(forPreview: true)
        let playback = PlaybackModel()
        // Not kept around the playhead: the drag seeks.
        playback.scrubCache.settleSeconds = 3600
        let swapped = await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24_000.0 / 1001, at: seconds(time))
        #expect(swapped)
        return (playback, fixture)
    }

    /// A fast drag over the long clip, past the top layer's end, shows
    /// only frames near where it is, and keeps up with it. Before, every
    /// rough seek landed on the top layer's last frame (11.55 s), which
    /// was shown: another clip, on every move.
    @Test func aFastDragPastTheTopLayerShowsOnlyFramesNearIt() async throws {
        let (playback, fixture) = try await parked(at: 28)
        defer { fixture.cleanUp() }
        // The drag's pace on a clock of the test's: fast, so its seeks
        // are rough, and never resting, so it doesn't land exactly.
        let clock = ManualClock()
        playback.paceClock = PaceClock(clock)
        var target = 28.0
        var far: [String] = []
        var lastShown = -1.0
        let original = playback.display.onOutputFrame
        playback.display.onOutputFrame = { buffer, time in
            original?(buffer, time)
            guard playback.display.buffer === buffer else { return }
            lastShown = time.seconds
            if abs(time.seconds - target) > ScrubPacing.farthest + 0.1 {
                far.append(String(format: "%.3f for %.2f", time.seconds, target))
            }
        }
        // A tenth of a second every 10 ms: ten times normal speed.
        for step in 1...40 {
            target = 28 + Double(step) / 10
            playback.seek(to: seconds(target))
            clock.advance(by: .milliseconds(10))
            try await waitUntil("a frame near \(target) s") { abs(lastShown - target) < 0.1 || !far.isEmpty }
            guard far.isEmpty else { break }
        }
        #expect(far.isEmpty, "frames shown from far off: \(far)")
    }
}
