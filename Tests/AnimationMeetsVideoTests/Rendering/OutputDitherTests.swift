import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Dithering a timeline's finished frames (`OutputDither`; docs/timeline.md,
/// "Dithering"): the kernel by its numbers, then exports and the viewer.
@Suite struct OutputDitherTests {
    static let width = 320, height = 180
    private static let context = CIContext(options: [
        .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf,
    ])

    /// A half-float picture, `value(x, y)` in each color, `alpha` throughout.
    private static func picture(alpha: Float = 1, _ value: (Int, Int) -> Float) throws -> CIImage {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, nil, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = (base + y * stride).assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
                for c in 0..<3 { row[x * 4 + c] = Float16(value(x, y)) }
                row[x * 4 + 3] = Float16(alpha)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    /// `image`'s values as floats, RGBA by row.
    private static func values(_ image: CIImage) -> [Float] {
        var out = [Float](repeating: 0, count: width * height * 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: width * 16,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAf, colorSpace: nil)
        }
        return out
    }

    private static func ramp(_ x: Int) -> Double { 0.40 + 0.04 * Double(x) / Double(width - 1) }

    /// How far the 8-bit picture's tone is from the ramp's, in levels, at
    /// worst: over blocks 8 pixels wide, a quarter of a band, as an eye
    /// takes them in. `green(x, y)` is rounded to 8 bits here.
    private static func offFromTheRamp(scaled: Double = 1, _ green: (Int, Int) -> Double) -> Double {
        var worst = 0.0
        for block in stride(from: 0, to: width, by: 8) {
            var shown = 0.0, wanted = 0.0
            for x in block..<block + 8 {
                for y in 0..<height { shown += (green(x, y) * 255).rounded() }
                wanted += ramp(x) * scaled * 255 * Double(height)
            }
            worst = max(worst, abs(shown - wanted) / Double(8 * height))
        }
        return worst
    }

    // MARK: The kernel

    @Test func aRampKeepsTheTonesBetweenTwoLevels() throws {
        let ramp = try Self.picture { x, _ in Float(Self.ramp(x)) }
        let before = Self.values(ramp), after = Self.values(OutputDither.apply(to: ramp, in: .rec709))
        // Rounded alone it bands, half a level off in the middle of a tone.
        #expect(Self.offFromTheRamp { x, y in Double(before[(y * Self.width + x) * 4 + 1]) } > 0.3)
        let off = Self.offFromTheRamp { x, y in Double(after[(y * Self.width + x) * 4 + 1]) }
        #expect(off < 0.12, "\(off) levels off")
        // Every value on a level, one of the two beside it.
        for index in after.indices where index % 4 < 3 {
            let level = after[index] * 255
            #expect(abs(level - level.rounded()) < 1e-3)
            #expect(abs(level - before[index] * 255) < 1.1)
        }
    }

    /// Black, white and every tone on a level already, held in half floats:
    /// flat color and letterbox bars take no noise.
    @Test func whatIsOnALevelStaysThere() throws {
        let levels = try Self.picture { x, _ in Float(min(x, 255)) / 255 }
        let after = Self.values(OutputDither.apply(to: levels, in: .rec709))
        var moved: Set<Int> = []
        for y in 0..<Self.height {
            for x in 0..<Self.width where Int((after[(y * Self.width + x) * 4] * 255).rounded()) != min(x, 255) { moved.insert(min(x, 255)) }
        }
        #expect(moved.isEmpty, "\(moved.sorted())")
    }

    /// So a render played in a timeline that dithers isn't made noisier.
    @Test func aDitheredFrameIsLeftAsItIs() throws {
        let ramp = try Self.picture { x, _ in Float(Self.ramp(x)) }
        let once = OutputDither.apply(to: ramp, in: .rec709)
        let first = Self.values(once)
        #expect(first == Self.values(once))
        let held = try Self.picture { x, y in first[(y * Self.width + x) * 4] }
        let second = Self.values(OutputDither.apply(to: held, in: .rec709))
        var largest: Float = 0
        for y in 0..<Self.height {
            for x in 0..<Self.width { largest = max(largest, abs(second[(y * Self.width + x) * 4] - first[(y * Self.width + x) * 4])) }
        }
        #expect(largest < 1e-3)
    }

    @Test func hdrIsDitheredTo10BitsAndTransparencyIsKept() throws {
        let faint = try Self.picture(alpha: 0.5) { x, _ in Float(Self.ramp(x)) / 2 }
        for space in [ProjectColorSpace.rec2020PQ, .rec2020HLG] {
            let after = Self.values(OutputDither.apply(to: faint, in: space))
            for index in after.indices {
                if index % 4 == 3 {
                    #expect(after[index] == 0.5)
                } else {
                    let level = after[index] * 1023
                    #expect(abs(level - level.rounded()) < 5e-3)
                }
            }
        }
    }

    // MARK: Exports and the viewer

    /// The first frame of `output`, its green, in 0...1.
    private static func green(_ output: AVAssetReaderOutput, _ reader: AVAssetReader) async throws -> [Double] {
        reader.add(output)
        #expect(reader.startReading())
        defer { reader.cancelReading() }
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        let buffer = try #require(CMSampleBufferGetImageBuffer(sample))
        try #require(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_64RGBAHalf)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        return (0..<height).flatMap { y in
            let row = (base + y * stride).assumingMemoryBound(to: Float16.self)
            return (0..<width).map { Double(row[$0 * 4 + 1]) }
        }
    }

    private static func drawn(_ composed: ComposedTimeline) async throws -> [Double] {
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: composed.viewerPixelFormat]
        )
        output.videoComposition = composed.videoComposition
        return try await green(output, try AVAssetReader(asset: composed.composition))
    }

    private static func decoded(_ url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        return try await green(
            AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]),
            try AVAssetReader(asset: asset)
        )
    }

    /// The ramp's movie as it is on a timeline that dithers: drawn, not
    /// passed through, and an export of it watched at 8 bits holds the tones
    /// that one without dithering rounds away.
    @Test(arguments: [ProResPreset.proRes422, .proRes4444])
    @MainActor func anExportWatchedAt8BitsDoesntBand(_ preset: ProResPreset) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-dither-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "ramp.mov")
        try await PrecisionProbe.writeRamp(to: movie)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.updateTimeline(t) { $0.frameSize = CGSize(width: Self.width, height: Self.height) }
        let media = MediaClip(name: "ramp", kind: .video, url: movie, duration: CMTime(value: CMTimeValue(PrecisionProbe.frames), timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        #expect(project.importClip(media, intoTimeline: t) != nil)

        func exported(_ name: String) async throws -> Double {
            let url = root.appending(path: name)
            _ = try await CompositionExporter.export(project: project, timelineID: t, preset: preset, to: url)
            let frame = try await Self.decoded(url)
            return Self.offFromTheRamp { x, y in frame[y * Self.width + x] }
        }
        let plain = try await exported("plain.mov")
        project.updateTimeline(t) { $0.dithers = true }
        let dithered = try await exported("dithered.mov")
        #expect(plain > 0.3, "\(plain) levels off without dithering")
        #expect(dithered < 0.2, "\(dithered) levels off, \(plain) without dithering")

        // The viewer shows the same frame the export is written from.
        let forExport = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let forViewer = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues())
        )
        #expect(forViewer.viewerPixelFormat == kCVPixelFormatType_64RGBAHalf)
        let written = try await Self.drawn(forExport), shown = try await Self.drawn(forViewer)
        #expect(written == shown)
        #expect(Self.offFromTheRamp { x, y in shown[y * Self.width + x] } < 0.12)
    }

    /// A render made before is drawn again, and one of a timeline that
    /// doesn't dither is keyed as it was.
    @Test @MainActor func ditheringIsPartOfARendersKey() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 40, frames: 24)
        _ = try fixture.addShape()
        let before = try await fixture.build().segments.filter(\.needsRender).map(\.key)
        fixture.project.updateTimeline(fixture.timelineID) { $0.dithers = true }
        let on = try await fixture.build().segments.filter(\.needsRender).map(\.key)
        fixture.project.updateTimeline(fixture.timelineID) { $0.dithers = false }
        #expect(!before.isEmpty && before.allSatisfy { !$0.isEmpty })
        #expect(Set(on).isDisjoint(with: before))
        #expect(try await fixture.build().segments.filter(\.needsRender).map(\.key) == before)
    }
}
