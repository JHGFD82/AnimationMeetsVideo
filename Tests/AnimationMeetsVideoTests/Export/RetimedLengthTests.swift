import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A retimed clip lasts a whole number of its timeline's frames, exactly,
/// and an export of it writes that many (code-review-notes.md, F140). At
/// 37.5% a clip of 112 frames came out 4666666667 ns long, 0.3 ns past its
/// last frame, and a ProRes export wrote 113. The clips are placed as the
/// app places them, on whole frames (`alignClipLengthsToFrames`), over
/// `FrameIdentityTests`' numbered footage, one at a time as its fixtures
/// are written once for each source. `F140_KEEP` names a folder to keep
/// the exported movies in, for a look with other tools.
@Suite(.serialized) struct RetimedLengthTests {
    struct Clip: Sendable, CustomTestStringConvertible {
        var name: String
        var source = "24"
        var speed: AnimatedValue<Double>
        var trimEnd = CMTime(value: 2, timescale: 1)
        var frames: Int

        var testDescription: String { name }
    }

    static let ramp = AnimatedValue(100.0, keyframes: [
        Keyframe(time: CMTime(value: 1, timescale: 4), value: 50),
        Keyframe(time: CMTime(value: 2, timescale: 1), value: 200),
    ])

    static let clips: [Clip] = [
        Clip(name: "112 frames at 37.5%", speed: AnimatedValue(37.5), frames: 112),
        Clip(name: "112 frames at -37.5%", speed: AnimatedValue(-37.5), frames: 112),
        Clip(name: "42 frames at -100%", speed: AnimatedValue(-100), frames: 42),
        // 41 source frames at 37.5% are 109⅓ timeline frames: placed, 109.
        Clip(name: "41 source frames at 37.5%", speed: AnimatedValue(37.5), trimEnd: CMTime(value: 47, timescale: 24), frames: 109),
        // 1.75 s ramped from 50% to 200% lasts 1.75 ln 4 / 1.5 s, 38.8
        // frames: placed, 38, as the footage runs out before a 39th.
        Clip(name: "a ramp from 50% to 200%", speed: ramp, frames: 38),
    ]

    @Test(arguments: clips) func anExportWritesTheFramesTheTimelineHolds(_ clip: Clip) async throws {
        let frame = CMTime(value: 1, timescale: 24)
        let source = try #require(FrameIdentityTests.sources[clip.source])
        let movie = try await FrameIdentityTests.Fixtures.shared.movie(clip.source, source)
        let file = try await FrameIdentityTests.FileFacts.read(movie)
        let testCase = FrameIdentityTests.Case(source: clip.source, timeline: frame, speed: clip.speed, trimEnd: clip.trimEnd)
        var project = try FrameIdentityTests.project(for: testCase, movie: movie, file: file)
        project.alignClipLengthsToFrames()
        let length = CMTimeMultiply(frame, multiplier: Int32(clip.frames))

        // The timeline, the composition and a player of it agree, exactly.
        let timelineLength = try #require(project.timeline(id: project.rootTimelineID)?.duration)
        #expect(CMTimeCompare(timelineLength, length) == 0, "the timeline lasts \(Self.exact(timelineLength))")
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        #expect(CMTimeCompare(composed.composition.duration, length) == 0, "the composition lasts \(Self.exact(composed.composition.duration))")
        let (status, played) = try await Self.played(Unchecked(value: composed.composition))
        #expect(status == AVPlayerItem.Status.readyToPlay)
        #expect(CMTimeCompare(played, length) == 0, "the player item lasts \(Self.exact(played))")

        // The export writes those frames, the last showing what the
        // composition's last does.
        let folder = ProcessInfo.processInfo.environment["F140_KEEP"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let name = "f140 \(clip.name) \(UUID().uuidString.prefix(8)).mov"
        let exported = folder.appending(path: name)
        defer { if ProcessInfo.processInfo.environment["F140_KEEP"] == nil { try? FileManager.default.removeItem(at: exported) } }
        try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: exported)
        let written = try await Self.frames(of: AVURLAsset(url: exported), videoComposition: nil)
        #expect(written.count == clip.frames, "the export wrote \(written.count) frames")
        let composedFrames = try await Self.frames(of: composed.composition, videoComposition: composed.videoComposition)
        #expect(composedFrames.count == clip.frames, "the composition gives \(composedFrames.count) frames")
        #expect(written.last != nil && written.last == composedFrames.last, "the export ends on \(String(describing: written.last)), the composition on \(String(describing: composedFrames.last))")
    }

    /// The number shown on each frame `asset` gives, in order.
    static func frames(of asset: AVAsset, videoComposition: AVVideoComposition?) async throws -> [Int?] {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let output: AVAssetReaderOutput
        if let videoComposition {
            let composed = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: settings)
            composed.videoComposition = videoComposition
            output = composed
        } else {
            output = AVAssetReaderTrackOutput(track: try #require(tracks.first), outputSettings: settings)
        }
        reader.add(output)
        try #require(reader.startReading())
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        // Read off the cooperative pool: the read blocks its thread.
        let handed = Unchecked(value: (reader, output, context))
        return try await SampleReading.run { _ in
            let (_, output, context) = handed.value
            var numbers: [Int?] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                let image = CIImage(cvPixelBuffer: pixels)
                numbers.append(context.createCGImage(image, from: image.extent).flatMap(FrameIdentityTests.numbered))
            }
            return numbers
        }
    }

    static func exact(_ time: CMTime) -> String { "\(time.value)/\(time.timescale) s" }

    /// A player item of `composition`, once ready: its status and duration.
    @MainActor private static func played(_ composition: Unchecked<AVComposition>) async throws -> (AVPlayerItem.Status, CMTime) {
        let item = AVPlayerItem(asset: composition.value)
        let player = AVPlayer(playerItem: item)
        for _ in 0..<100 where item.status == .unknown {
            try await Task.sleep(for: .milliseconds(50))
        }
        withExtendedLifetime(player) {}
        return (item.status, item.duration)
    }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}
