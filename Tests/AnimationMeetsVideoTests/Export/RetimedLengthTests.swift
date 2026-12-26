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
        /// The source frames the export's frames must stay within: none
        /// before the in-point, none past the out-point.
        var firstSourceFrame = 0
        var lastSourceFrame = Int.max

        var testDescription: String { name }
    }

    static let ramp = AnimatedValue(100.0, keyframes: [
        Keyframe(time: CMTime(value: 1, timescale: 4), value: 50),
        Keyframe(time: CMTime(value: 2, timescale: 1), value: 200),
    ])

    /// A source frame of 1/24 s at 0.25 s (frame 6), the in-point all but
    /// one of the clips start their trim at, as on a scene cut.
    static let inPointFrame = 6

    /// 109.6 frames at 37.5%: 1.7125 s of source.
    static let pastHalf = CMTime(value: 157, timescale: 80)

    static let clips: [Clip] = [
        Clip(name: "112 frames at 37.5%", speed: AnimatedValue(37.5), frames: 112, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
        Clip(name: "112 frames at -37.5%", speed: AnimatedValue(-37.5), frames: 112, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
        Clip(name: "42 frames at -100%", speed: AnimatedValue(-100), frames: 42, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
        // 41 source frames at 37.5% are 109⅓ timeline frames: placed, 109.
        Clip(name: "41 source frames at 37.5%", speed: AnimatedValue(37.5), trimEnd: CMTime(value: 47, timescale: 24), frames: 109, firstSourceFrame: inPointFrame),
        // A third, 100/3 as a Double: 1.75 s of source over 5.25 s.
        Clip(name: "126 frames at 33.333…%", speed: AnimatedValue(100.0 / 3), frames: 126, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
        // 1.75 s ramped from 50% to 200% lasts 1.75 ln 4 / 1.5 s, 38.8
        // frames: placed, the nearest, 39.
        Clip(name: "a ramp from 50% to 200%", speed: ramp, frames: 39, firstSourceFrame: inPointFrame),
        // 45 frames of a 29.97 source are 36.04 frames at 24: placed, 36.
        Clip(name: "45 frames of 29.97 at 100%", source: "29.97", speed: AnimatedValue(100.0),
             trimEnd: CMTimeAdd(CMTime(value: 1, timescale: 4), CMTime(value: 45 * 1001, timescale: 30000)), frames: 36),
        // The 113-frame movie F140 exported for 112, as a clip of its own.
        Clip(name: "2825/600 s at 100%", speed: AnimatedValue(100.0),
             trimEnd: CMTimeAdd(CMTime(value: 1, timescale: 4), CMTime(value: 2825, timescale: 600)), frames: 113, firstSourceFrame: inPointFrame),
        // 109.6 frames: forwards the nearest, 110, its last frame still
        // before the out-point; backwards, 109, as a 110th would show the
        // frame before the in-point.
        Clip(name: "109.6 frames at 37.5%", speed: AnimatedValue(37.5), trimEnd: pastHalf, frames: 110, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
        Clip(name: "109.6 frames at -37.5% from a cut", speed: AnimatedValue(-37.5), trimEnd: pastHalf, frames: 109, firstSourceFrame: inPointFrame, lastSourceFrame: 47),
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
        let name = "f140 \(clip.name.replacingOccurrences(of: "/", with: " over ")) \(UUID().uuidString.prefix(8)).mov"
        let exported = folder.appending(path: name)
        defer { if ProcessInfo.processInfo.environment["F140_KEEP"] == nil { try? FileManager.default.removeItem(at: exported) } }
        try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: exported)
        let output = AVURLAsset(url: exported)
        let outputLength = try await output.load(.duration)
        #expect(CMTimeCompare(outputLength, length) == 0, "the movie lasts \(Self.exact(outputLength))")
        let written = try await Self.frames(of: output, videoComposition: nil)
        #expect(written.count == clip.frames, "the export wrote \(written.count) frames")
        let shown = written.compactMap { $0 }
        #expect(shown.count == written.count, "\(written.count - shown.count) frames unread")
        let lowest = shown.min() ?? -1, highest = shown.max() ?? -1
        let within = shown.allSatisfy { $0 >= clip.firstSourceFrame && $0 <= clip.lastSourceFrame }
        #expect(within, "frames \(lowest) to \(highest) shown, of \(clip.firstSourceFrame) to \(clip.lastSourceFrame)")
        let composedFrames = try await Self.frames(of: composed.composition, videoComposition: composed.videoComposition)
        #expect(composedFrames.count == clip.frames, "the composition gives \(composedFrames.count) frames")
        #expect(written.last != nil && written.last == composedFrames.last, "the export ends on \(String(describing: written.last)), the composition on \(String(describing: composedFrames.last))")
    }

    /// Opening a project goes through `alignClipLengthsToFrames`, which
    /// puts a clip saved off its frames onto them and reports by how much,
    /// for the log; a clip already on them is left out.
    @Test func openingPutsAClipSavedOffItsFramesOnThemAndSaysByHowMuch() throws {
        let media = MediaClip(
            name: "m", kind: .video, url: URL(fileURLWithPath: "/tmp/none.mov"), duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.timelines[0].frameRate = 24
        project.addMedia(media)
        var off = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: CMTime(value: 1, timescale: 4), trimEnd: Self.pastHalf)
        off.time.speed = AnimatedValue(37.5)
        var whole = TimelineClip(source: .media(media.id), startOffset: CMTime(value: 5, timescale: 1), trimStart: CMTime(value: 1, timescale: 4), trimEnd: CMTime(value: 2, timescale: 1))
        whole.time.speed = AnimatedValue(37.5)
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [off, whole])]

        let changed = project.alignClipLengthsToFrames()
        try #require(changed.count == 1)
        #expect(changed[0].clipID == off.id)
        #expect(abs(changed[0].before.seconds * 24 - 109.6) < 1e-9)
        #expect(CMTimeCompare(changed[0].after, CMTime(value: 110, timescale: 24)) == 0)
        let placed = try #require(project.timelines[0].layers[0].clips.first { $0.id == off.id })
        #expect(CMTimeCompare(placed.placedDuration, CMTime(value: 110, timescale: 24)) == 0)
        #expect(project.alignClipLengthsToFrames().isEmpty)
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
            try await Task.sleep(for: .milliseconds(50)) // real time: polls the item's status
        }
        withExtendedLifetime(player) {}
        return (item.status, item.duration)
    }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}
