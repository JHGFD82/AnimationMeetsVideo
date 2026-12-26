import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Whether a build's frames are ever the wrong ones of their footage, now
/// and then (code-review-notes.md, F237): one CI run drew whole builds
/// differently from others of the same project, by about what a frame's
/// shift makes, and the next run of the same commit didn't.
///
/// Several workers side by side each write the transitions' movies (H.264
/// with B-frames), build their timeline without transitions, with them and
/// for the viewer, read every frame outside the transitions, and check the
/// number in its barcode. For a build with a wrong one it prints the
/// numbers, the same build read again, its tracks read without the
/// compositor, the files read by themselves, and what is on the tracks:
/// so whether the build, the reading or the drawing was off.
///
///     FRAME_SHIFT=<seconds> swift test --filter FrameShiftProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FRAME_SHIFT"] != nil))
struct FrameShiftProbe {
    static let seconds = Double(ProcessInfo.processInfo.environment["FRAME_SHIFT"] ?? "") ?? 60
    static let workers = Int(ProcessInfo.processInfo.environment["FRAME_SHIFT_WORKERS"] ?? "") ?? 6

    /// The number of the source frame each timeline frame should show.
    static func expected(_ frame: Int) -> Int { frame < 24 ? 24 + frame : frame }

    /// The number in `buffer`'s barcode, -1 for a frame of another size.
    /// Only the bars are read, so more builds are in the same time.
    static func number(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetWidth(buffer) == ReviewFixtures.width, CVPixelBufferGetHeight(buffer) == ReviewFixtures.height,
              let base = CVPixelBufferGetBaseAddress(buffer)
        else { return -1 }
        let row = base + ReviewFixtures.barHeight / 2 * CVPixelBufferGetBytesPerRow(buffer)
        let half = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_64RGBAHalf
        var number = 0
        for bar in 0..<ReviewFixtures.bars {
            let x = Int((Double(bar) + 0.5) * Double(ReviewFixtures.width / ReviewFixtures.bars))
            let isOn = half ? Float(row.assumingMemoryBound(to: Float16.self)[x * 4 + 1]) > 0.5
                : row.assumingMemoryBound(to: UInt8.self)[x * 4 + 1] > 128
            number = number << 1 | (isOn ? 1 : 0)
        }
        return number
    }

    private static func numbers(_ asset: AVAsset, _ output: AVAssetReaderOutput) async throws -> [Int] {
        let reader = try AVAssetReader(asset: asset)
        reader.add(output)
        #expect(reader.startReading())
        var out: [Int] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                out.append(number(buffer))
            }
        }
        return out
    }

    static func drawn(_ composed: ComposedTimeline, viewer: Bool) async throws -> [Int] {
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: viewer ? composed.viewerPixelFormat : kCVPixelFormatType_64RGBAHalf]
        )
        output.videoComposition = composed.videoComposition
        return try await numbers(composed.composition, output)
    }

    private static func decoded(_ asset: AVAsset, _ track: AVAssetTrack) async throws -> [Int] {
        try await numbers(asset, AVAssetReaderTrackOutput(
            track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        ))
    }

    @MainActor
    private static func round(_ worker: Int, _ index: Int) async throws -> (builds: Int, wrong: [String]) {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-shift-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (outlines, disc) = try await TransitionsProbe.movies(in: root, codec: .h264) // compressed: the frames lost were H.264's
        var wrong: [String] = []
        let cases: [(name: String, kind: TransitionKind?, viewer: Bool)] = [("plain", nil, false), ("glitch", .glitch, false), ("viewer", nil, true)]
        for test in cases {
            let project = try TransitionsProbe.project(test.kind, outlines: outlines, disc: disc)
            let composed = test.viewer
                ? try await CompositionExporter.buildComposedTimeline(
                    for: project, timelineID: project.rootTimelineID, forPreview: true, options: DrawingOptions(liveValues: LiveValues())
                )
                : try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
            let found = try await drawn(composed, viewer: test.viewer)
            let inside = test.kind == nil ? [] : Set(TransitionsProbe.spans.flatMap { $0.start..<$0.end })
            let off = found.indices.filter { !inside.contains($0) && found[$0] != expected($0) }
            guard !off.isEmpty || found.count != TransitionsProbe.length else { continue }
            var lines = ["FrameShift WRONG worker \(worker) round \(index) \(test.name): \(off.count) of \(found.count) frames, at \(off)"]
            lines.append("  shown       \(found)")
            lines.append("  read again  \(try await drawn(composed, viewer: test.viewer))")
            for track in composed.composition.tracks(withMediaType: .video) {
                lines.append("  track \(track.trackID) alone \(try await decoded(composed.composition, track))")
                for segment in track.segments where !segment.isEmpty {
                    let map = segment.timeMapping
                    lines.append("    \(segment.sourceURL?.lastPathComponent ?? "?") from \(map.source.start.seconds) for \(map.source.duration.seconds) at \(map.target.start.seconds)")
                }
            }
            for url in [outlines, disc] {
                let asset = AVURLAsset(url: url)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { continue }
                lines.append("  \(url.lastPathComponent) alone \(try await decoded(asset, track))")
            }
            wrong.append(lines.joined(separator: "\n"))
        }
        return (cases.count, wrong)
    }

    @MainActor
    private static func work(_ worker: Int, until end: Date) async throws -> (builds: Int, wrong: Int) {
        var builds = 0, wrong = 0, index = 0
        while Date.now < end {
            let one = try await round(worker, index)
            // "Measured:" is what the runner's log shows of a passing run.
            for line in one.wrong.joined(separator: "\n").split(separator: "\n") { print("Measured: \(line)") }
            builds += one.builds; wrong += one.wrong.count; index += 1
            // Said as it goes, and past the pipe's buffer: a run that ends
            // early still tells how far it came, and isn't taken to hang.
            print("FrameShift worker \(worker): \(wrong) of \(builds) builds so far")
            fflush(stdout)
        }
        return (builds, wrong)
    }

    @Test @MainActor func everyBuildShowsItsOwnFrames() async throws {
        let end = Date.now.addingTimeInterval(Self.seconds)
        let workers = (0..<Self.workers).map { worker in
            Task { @MainActor in try await Self.work(worker, until: end) }
        }
        var builds = 0, wrong = 0
        for worker in workers {
            let found = try await worker.value
            builds += found.builds; wrong += found.wrong
        }
        print("Measured: FrameShift: \(wrong) of \(builds) builds showed a wrong frame")
        #expect(builds > 0)
        #expect(wrong == 0)
    }
}
