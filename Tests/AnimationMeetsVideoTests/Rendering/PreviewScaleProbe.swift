import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Whether effects measured in pixels look the same at Half quality as at
/// Full (phase 7, "Preview quality", code-review-plan.md): the outlines
/// movie (`ReviewFixtures`) with one effect, its first frame drawn by the
/// export's compositor at Full and at half the size, the Full one shrunk by
/// averaging 2×2 blocks and compared with the Half one, against the same
/// without an effect. An effect that ignored the preview's scale would draw
/// at Half twice as large as it should, and stand out from the rest.
///
///     PREVIEW_SCALE=1 swift test --filter PreviewScaleProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PREVIEW_SCALE"] != nil))
struct PreviewScaleProbe {
    static func frame(_ composed: ComposedTimeline, scale: Double) async throws -> (width: Int, values: [Float]) {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        )
        output.videoComposition = composed.videoComposition(scaledBy: scale)
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 24))
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        let buffer = try #require(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        var values: [Float] = []
        for y in 0..<height {
            let p = (base + y * row).assumingMemoryBound(to: Float16.self)
            for x in 0..<width { for c in 0..<3 { values.append(Float(p[4 * x + c])) } }
        }
        return (width, values)
    }

    /// Full shrunk to half by 2×2 averages, against Half: mean and largest
    /// difference in 8-bit levels.
    static func compare(full: (width: Int, values: [Float]), half: (width: Int, values: [Float])) -> String {
        let found = difference(full: full, half: half)
        return String(format: "mean %.2f, largest %.0f levels", found.mean, found.largest)
    }

    static func difference(full: (width: Int, values: [Float]), half: (width: Int, values: [Float])) -> (mean: Double, largest: Double) {
        let fullHeight = full.values.count / 3 / full.width, halfHeight = half.values.count / 3 / half.width
        var sum = 0.0, largest = 0.0, count = 0
        for y in 0..<min(halfHeight, fullHeight / 2) {
            for x in 0..<min(half.width, full.width / 2) {
                for c in 0..<3 {
                    func at(_ fx: Int, _ fy: Int) -> Float { full.values[(fy * full.width + fx) * 3 + c] }
                    let shrunk = (at(2 * x, 2 * y) + at(2 * x + 1, 2 * y) + at(2 * x, 2 * y + 1) + at(2 * x + 1, 2 * y + 1)) / 4
                    let d = Double(abs(shrunk - half.values[(y * half.width + x) * 3 + c])) * 255
                    sum += d; largest = max(largest, d); count += 1
                }
            }
        }
        return (sum / Double(max(count, 1)), largest)
    }

    /// A pattern's size against the frame: as many crossings of the middle
    /// row's mean along it at Half as at Full when it scales, twice as many
    /// when it doesn't.
    static func crossings(_ frame: (width: Int, values: [Float])) -> Int {
        let height = frame.values.count / 3 / frame.width, y = height / 2
        let row = (0..<frame.width).map { frame.values[(y * frame.width + $0) * 3 + 1] }
        let mean = row.reduce(0, +) / Float(row.count)
        return zip(row, row.dropFirst()).filter { ($0 < mean) != ($1 < mean) }.count
    }

    /// The outlines movie with `kind` (none for an empty name), drawn at Full
    /// and at Half.
    @MainActor
    static func fullAndHalf(_ kind: String) async throws -> (full: (width: Int, values: [Float]), half: (width: Int, values: [Float])) {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-preview-scale-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outlines = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeMovie(to: outlines, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: 6)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let media = MediaClip(name: "outlines", kind: .video, url: outlines, duration: CMTime(value: 6, timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let placed = project.importClip(media, intoTimeline: t)
        let clip = try #require(placed)
        if !kind.isEmpty {
            let effect = try #require(EffectKind(rawValue: kind), "no effect \(kind)")
            #expect(project.addEffect(effect, toClip: clip.clipID, in: t) != nil)
        } else {
            project.setOpacity(99, ofClip: clip.clipID, in: t)
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        return (try await frame(composed, scale: 1), try await frame(composed, scale: 0.5))
    }

    @Test(arguments: ["", "gaussianBlur", "pixelate", "halftone", "glow"])
    @MainActor func anEffectAtHalfAgainstFull(_ kind: String) async throws {
        let (full, half) = try await Self.fullAndHalf(kind)
        print("PreviewScaleProbe: \(kind.isEmpty ? "no effect" : kind): Half against Full shrunk, \(Self.compare(full: full, half: half)); crossings along the middle row, Full \(Self.crossings(full)), Half \(Self.crossings(half))")
    }
}
