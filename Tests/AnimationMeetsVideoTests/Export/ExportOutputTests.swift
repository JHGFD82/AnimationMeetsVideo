import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Exports reopened (code-review-plan.md, phase 8, "Export"): a timeline
/// with blank stretches before, between and after its pictures and an
/// empty layer, exported as ProRes 422 and 4444, read back with
/// AVFoundation and with ffprobe, an independent prober, when the Mac has
/// it. Every frame is there, black where nothing is placed and the clip's
/// own elsewhere; rate, size and color tags are the timeline's; picture
/// and sound start together and end within one audio sample.
@Suite(.serialized) struct ExportOutputTests {
    static let ffprobe = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"].first { FileManager.default.isExecutableFile(atPath: $0) }
    static let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }

    /// 48 frames at 24 fps, 128×72: gray 200 over frames 6 to 17, gray 120
    /// over 30 to 41, nothing elsewhere; an empty layer; a tone throughout.
    /// What each frame should show, by gray level (0 for black).
    private static func timeline(in fixture: inout DrawingFixture) async throws -> (tone: URL, expected: [Int]) {
        let first = try await fixture.addClip(luma: 200, frames: 12)
        let second = try await fixture.addClip(luma: 120, frames: 12)
        let root = try #require(fixture.project.timelines.firstIndex(id: fixture.timelineID))
        for (placed, frame) in [(first, 6), (second, 30)] {
            let layer = try #require(fixture.project.timelines[root].layers.firstIndex(id: placed.layerID))
            fixture.project.timelines[root].layers[layer].clips[0].startOffset = CMTime(value: Int64(frame), timescale: 24)
        }
        fixture.project.timelines[root].layers.insert(TimelineLayer(customName: nil, kind: .video, clips: []), at: 1)
        let tone = try AudioMixSupport.tone(frequency: 440, seconds: 2)
        let sound = MediaClip(
            name: "Tone", kind: .audio, url: tone, duration: CMTime(seconds: 2, preferredTimescale: 48_000),
            frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
        )
        _ = fixture.project.importClip(sound, intoTimeline: fixture.timelineID)
        let expected = (0..<48).map { frame in
            (6..<18).contains(frame) ? 200 : (30..<42).contains(frame) ? 120 : 0
        }
        return (tone, expected)
    }

    /// The gray level at the middle of each frame of `url`, in order.
    private static func grays(of url: URL) async throws -> [Int] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        return try await OffPool.run {
            var grays: [Int] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                CVPixelBufferLockBaseAddress(pixels, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
                let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
                let offset = CVPixelBufferGetHeight(pixels) / 2 * CVPixelBufferGetBytesPerRow(pixels) + CVPixelBufferGetWidth(pixels) / 2 * 4
                grays.append((Int(base[offset]) + Int(base[offset + 1]) + Int(base[offset + 2])) / 3)
            }
            return grays
        }
    }

    /// ffprobe's streams for `url`, frames counted.
    private static func probe(_ url: URL) throws -> [[String: Any]] {
        let process = Process()
        process.executableURL = URL(filePath: try #require(ffprobe))
        process.arguments = ["-v", "error", "-count_frames", "-show_streams", "-of", "json", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["streams"] as? [[String: Any]])
    }

    @Test(arguments: [ProResPreset.proRes422, .proRes4444])
    func blankStretchesAndEveryFrameComeOutRight(_ preset: ProResPreset) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let (tone, expected) = try await Self.timeline(in: &fixture)
        defer { try? FileManager.default.removeItem(at: tone) }
        let url = fixture.directory.appending(path: "out.mov")
        try await CompositionExporter.export(project: fixture.project, timelineID: fixture.timelineID, preset: preset, to: url)

        let grays = try await Self.grays(of: url)
        #expect(grays.count == 48)
        let wrong = zip(expected, grays).enumerated().filter { abs($0.element.0 - $0.element.1) > 8 }.map(\.offset)
        #expect(wrong.isEmpty, "frames \(wrong) are \(wrong.map { grays[$0] }), not \(wrong.map { expected[$0] })")

        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let (videoRange, audioRange) = (try await video.load(.timeRange), try await audio.load(.timeRange))
        #expect(videoRange.start == .zero && audioRange.start == .zero)
        #expect(abs(videoRange.duration.seconds - 2) < 1e-6)
        #expect(abs(audioRange.duration.seconds - videoRange.duration.seconds) <= 1.0 / 48_000, "sound \(audioRange.duration.seconds) s, picture \(videoRange.duration.seconds) s")
        #expect(try await video.load(.naturalSize) == CGSize(width: 128, height: 72))
        #expect(abs(try await video.load(.nominalFrameRate) - 24) < 0.01)
    }

    /// ffprobe, which reads the file with its own demuxer and decoder.
    @Test(.enabled(if: ExportOutputTests.ffprobe != nil), arguments: [ProResPreset.proRes422, .proRes4444])
    func anIndependentProberAgrees(_ preset: ProResPreset) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let (tone, _) = try await Self.timeline(in: &fixture)
        defer { try? FileManager.default.removeItem(at: tone) }
        let url = fixture.directory.appending(path: "out.mov")
        try await CompositionExporter.export(project: fixture.project, timelineID: fixture.timelineID, preset: preset, to: url)

        let streams = try Self.probe(url)
        print("ExportOutputTests ffprobe \(preset.rawValue): \(streams.map { $0.filter { ["codec_name", "codec_tag_string", "profile", "width", "height", "pix_fmt", "r_frame_rate", "avg_frame_rate", "nb_read_frames", "nb_frames", "start_time", "duration", "duration_ts", "time_base", "color_range", "color_space", "color_transfer", "color_primaries", "sample_rate", "channels"].contains($0.key) } })")
        let video = try #require(streams.first { $0["codec_type"] as? String == "video" })
        let audio = try #require(streams.first { $0["codec_type"] as? String == "audio" })
        #expect(video["nb_read_frames"] as? String == "48")
        #expect(video["r_frame_rate"] as? String == "24/1")
        #expect(video["width"] as? Int == 128 && video["height"] as? Int == 72)
        #expect(video["color_primaries"] as? String == "bt709")
        #expect(video["color_transfer"] as? String == "bt709")
        #expect(video["color_space"] as? String == "bt709")
        let start = { (stream: [String: Any]) in Double(stream["start_time"] as? String ?? "") ?? -1 }
        let length = { (stream: [String: Any]) in Double(stream["duration"] as? String ?? "") ?? -1 }
        #expect(start(video) == 0 && start(audio) == 0)
        #expect(abs(length(audio) - length(video)) <= 1.0 / 48_000, "sound \(length(audio)) s, picture \(length(video)) s")
    }

    /// The first frame of an export of a gray picture (200) at half its
    /// size in the middle, at `opacity`, placed from `from` (a frame),
    /// read back with ffmpeg: RGBA in the middle and in a corner, which
    /// nothing covers.
    private static func pixels(
        _ preset: ProResPreset, transparency: Bool, opacity: Double, from: Int = 0
    ) async throws -> (middle: [UInt8], corner: [UInt8]) {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let picture = try await fixture.addClip(luma: 200, frames: 24)
        fixture.setTransform([(.scale, [50, 50])], ofClip: picture.clipID)
        // Its own stack: setting opacity replaces the Transform.
        if opacity < 100 { fixture.project.setOpacity(opacity, ofClip: picture.clipID, in: fixture.timelineID) }
        if from > 0 {
            let root = try #require(fixture.project.timelines.firstIndex(id: fixture.timelineID))
            let layer = try #require(fixture.project.timelines[root].layers.firstIndex(id: picture.layerID))
            fixture.project.timelines[root].layers[layer].clips[0].startOffset = CMTime(value: Int64(from), timescale: 24)
        }
        let url = fixture.directory.appending(path: "alpha.mov")
        try await CompositionExporter.export(
            project: fixture.project, timelineID: fixture.timelineID, preset: preset, transparency: transparency, to: url
        )
        let rgba = try firstFrameRGBA(url)
        let pixel = { (x: Int, y: Int) in Array(rgba[(y * 128 + x) * 4 ..< (y * 128 + x) * 4 + 4]) }
        let video = try probe(url).first { $0["codec_type"] as? String == "video" }?["pix_fmt"] ?? "?"
        print("ExportOutputTests \(preset.rawValue), transparency \(transparency), \(opacity)% from frame \(from): middle RGBA \(pixel(64, 36)), corner RGBA \(pixel(2, 2)), \(video)")
        return (pixel(64, 36), pixel(2, 2))
    }

    /// Transparency is kept if and only if the export is ProRes 4444 and
    /// keeping it was asked for (`CompositionExporter.keepsTransparency`).
    @Test func transparencyIsKeptOnlyIn4444WhenAsked() {
        #expect(CompositionExporter.keepsTransparency(preset: .proRes4444, asked: true))
        #expect(!CompositionExporter.keepsTransparency(preset: .proRes4444, asked: false))
        #expect(!CompositionExporter.keepsTransparency(preset: .proRes422, asked: true))
        #expect(!CompositionExporter.keepsTransparency(preset: .proRes422, asked: false))
    }

    /// Without being asked, a ProRes 4444 export is opaque, as the viewer
    /// shows the timeline: black where nothing is, half opacity blended
    /// onto black, alpha full throughout.
    @Test(.enabled(if: ExportOutputTests.ffmpeg != nil))
    func aProRes4444IsOpaqueUnlessAsked() async throws {
        let full = try await Self.pixels(.proRes4444, transparency: false, opacity: 100)
        let half = try await Self.pixels(.proRes4444, transparency: false, opacity: 50)
        #expect(full.corner == [0, 0, 0, 255], "nothing placed is opaque black")
        #expect(abs(Int(full.middle[0]) - 200) <= 4 && full.middle[3] == 255)
        #expect(abs(Int(half.middle[0]) - 100) <= 4 && half.middle[3] == 255, "half opacity is blended onto black")
    }

    /// Asked, a ProRes 4444 export keeps transparency: nothing placed,
    /// in a frame's margin or a whole gap, is clear, and a picture at half
    /// opacity is half alpha with its own color, straight (not
    /// premultiplied), as ProRes 4444 stores it and ffmpeg reads it.
    @Test(.enabled(if: ExportOutputTests.ffmpeg != nil))
    func aProRes4444KeepsTransparencyWhenAsked() async throws {
        let full = try await Self.pixels(.proRes4444, transparency: true, opacity: 100)
        let half = try await Self.pixels(.proRes4444, transparency: true, opacity: 50)
        let gap = try await Self.pixels(.proRes4444, transparency: true, opacity: 100, from: 6)
        #expect(full.corner[3] == 0, "nothing placed is transparent")
        #expect(abs(Int(full.middle[0]) - 200) <= 4 && full.middle[3] == 255)
        #expect(abs(Int(half.middle[3]) - 128) <= 3, "half opacity is half alpha")
        #expect(abs(Int(half.middle[0]) - 200) <= 6, "straight: the color isn't darkened by its alpha")
        #expect(gap.middle[3] == 0 && gap.corner[3] == 0, "a gap is transparent")
    }

    /// ProRes 422 has no alpha: asked to keep transparency, it is drawn
    /// over black all the same.
    @Test(.enabled(if: ExportOutputTests.ffmpeg != nil))
    func aProRes422IgnoresTransparency() async throws {
        let half = try await Self.pixels(.proRes422, transparency: true, opacity: 50)
        #expect(half.middle[3] == 255)
        #expect(abs(Int(half.middle[0]) - 100) <= 4, "half opacity is blended onto black")
    }

    /// The first frame as ffmpeg decodes it, 8-bit RGBA, 128×72.
    private static func firstFrameRGBA(_ url: URL) throws -> [UInt8] {
        let process = Process()
        process.executableURL = URL(filePath: try #require(ffmpeg))
        process.arguments = ["-v", "error", "-i", url.path, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(data.count == 128 * 72 * 4)
        return [UInt8](data)
    }
}
