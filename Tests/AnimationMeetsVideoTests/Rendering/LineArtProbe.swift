import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Ringing and halos around line art (phase 7, "Line art",
/// code-review-plan.md): the outlines movie (`ReviewFixtures`, black lines
/// one pixel wide on a flat orange, 230, 170, 120), drawn by the export's
/// compositor as it is, scaled up and down, and with Sharpen and Unsharp
/// Mask at their defaults. Read in its half floats below the frame-number
/// bar: how far the brightest red rises above the flat orange's (a light
/// halo or ring), how far any channel falls below black (clamped away in
/// the export, so lost detail rather than seen), and how many pixels of the
/// middle row are brighter than the flat orange by more than 2 levels.
///
///     LINE_ART_PROBE=1 swift test --filter LineArtProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LINE_ART_PROBE"] != nil))
struct LineArtProbe {
    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var scale: Double?
        var effect: String?
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "as it is"),
        Case(name: "scaled to 150%", scale: 150),
        Case(name: "scaled to 67%", scale: 67),
        Case(name: "Sharpen at its defaults", effect: "sharpen"),
        Case(name: "Unsharp Mask at its defaults", effect: "unsharpMask"),
    ]

    /// How far the brightest red rises above the flat orange, the lowest
    /// value, and the halo's pixels in the middle row, in 8-bit levels.
    @MainActor
    static func measure(_ test: Case) async throws -> (rise: Float, lowest: Float, halo: Int) {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-line-art-\(UUID().uuidString)", directoryHint: .isDirectory)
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
        // Something drawn, so it isn't passed through untouched.
        var transform = Effect(kind: .transform, controls: [EffectControl(kind: .opacity), EffectControl(kind: .scale)])
        transform.controls[0].number = AnimatedValue(ComponentValue(values: [99.9]))
        transform.controls[1].number = AnimatedValue(ComponentValue(values: [test.scale ?? 100, test.scale ?? 100]))
        project.editClip(clip.clipID, in: t) { $0.effects = [transform] }
        if let name = test.effect {
            let kind = try #require(EffectKind(rawValue: name))
            #expect(project.addEffect(kind, toClip: clip.clipID, in: t) != nil)
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 24))
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        let buffer = try #require(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let flatRed: Float = 230.0 / 255
        var brightest: Float = 0, lowest: Float = 1, haloPixels = 0
        // Below the frame-number bar, and inside the frame's edges, where a
        // scaled picture's own border would count.
        let top = ReviewFixtures.barHeight + 16
        for y in top..<(height - 16) {
            let p = (base + y * row).assumingMemoryBound(to: Float16.self)
            for x in 16..<(width - 16) {
                let r = Float(p[4 * x]), g = Float(p[4 * x + 1]), b = Float(p[4 * x + 2])
                brightest = max(brightest, r)
                lowest = min(lowest, r, g, b)
                if y == height / 2, r > flatRed + 2.0 / 255 { haloPixels += 1 }
            }
        }
        return ((brightest - flatRed) * 255, lowest * 255, haloPixels)
    }

    @Test(arguments: cases)
    @MainActor func ringingAndHalos(_ test: Case) async throws {
        let found = try await Self.measure(test)
        print(String(format: "LineArtProbe: %@: red rises %+.1f levels above the flat orange; lowest value %.1f levels; %d pixels of the middle row brighter by over 2",
                     test.name, found.rise, found.lowest, found.halo))
    }
}
