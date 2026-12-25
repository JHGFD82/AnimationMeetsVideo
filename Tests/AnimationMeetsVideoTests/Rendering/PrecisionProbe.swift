import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How finely a shallow gradient comes through (phase 7, "Precision",
/// code-review-plan.md): a ramp from 0.40 to 0.44 across 320 pixels, about
/// ten 8-bit levels but some 160 at 12 bits, written as ProRes 4444 from
/// half floats, in a Rec. 709 timeline at 99% opacity (so the compositor
/// draws it). Along the middle row, at 12-bit resolution, the distinct
/// levels and the largest step between neighbors of: the source decoded, the
/// export's compositor read directly, ProRes 4444 and 422 exports, and the
/// SDR viewer, which draws in 8 bits by design. Few levels and wide steps
/// are banding.
///
///     PRECISION_PROBE=1 swift test --filter PrecisionProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PRECISION_PROBE"] != nil))
struct PrecisionProbe {
    static let width = 320, height = 180, frames = 6
    static let low = 0.40, high = 0.44

    /// The middle row's green values at 12-bit resolution.
    static func row(_ buffer: CVPixelBuffer) throws -> [Int] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        let y = CVPixelBufferGetHeight(buffer) / 2
        return (0..<CVPixelBufferGetWidth(buffer)).map { x in
            switch CVPixelBufferGetPixelFormatType(buffer) {
            case kCVPixelFormatType_64RGBAHalf:
                let p = (base + y * stride).assumingMemoryBound(to: Float16.self) + x * 4
                return Int((Float(p[1]) * 4095).rounded())
            default:
                let p = (base + y * stride).assumingMemoryBound(to: UInt8.self) + x * 4
                return Int((Float(p[1]) / 255 * 4095).rounded())
            }
        }
    }

    static func describe(_ row: [Int]) -> String {
        let levels = Set(row).count
        let steps = zip(row, row.dropFirst()).map { abs($1 - $0) }
        return "\(levels) levels, largest step \(steps.max() ?? 0) of 4095, from \(row.first ?? 0) to \(row.last ?? 0)"
    }

    /// The ramp as half floats, tagged Rec. 709.
    static func ramp() throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, nil, &made)
        let buffer = try #require(made)
        ProjectColorSpace.rec709.attach(to: buffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let p = (base + y * stride).assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
                let value = Float16(low + (high - low) * Double(x) / Double(width - 1))
                p[4 * x] = value; p[4 * x + 1] = value; p[4 * x + 2] = value; p[4 * x + 3] = 1
            }
        }
        return buffer
    }

    static func writeRamp(to url: URL) async throws {
        try await write(try ramp(), to: url)
    }

    /// Writes `buffer`, of half floats, as every frame of a ProRes 4444
    /// movie.
    static func write(_ buffer: CVPixelBuffer, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) } // real time: the writer has no callback here.
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    static func decodedRow(_ url: URL) async throws -> [Int] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        return try row(try #require(CMSampleBufferGetImageBuffer(sample)))
    }

    static func drawnRow(_ composed: ComposedTimeline) async throws -> [Int] {
        try row(try await drawnFrame(composed))
    }

    /// The first frame `composed`'s compositor draws, in its own format.
    static func drawnFrame(_ composed: ComposedTimeline) async throws -> CVPixelBuffer {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: composed.viewerPixelFormat]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 24))
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        return try #require(CMSampleBufferGetImageBuffer(sample))
    }

    @Test @MainActor func aShallowGradientThroughEachPath() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-precision-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ramp = root.appending(path: "ramp.mov")
        try await Self.writeRamp(to: ramp)

        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: Self.width, height: Self.height)
        let media = MediaClip(name: "ramp", kind: .video, url: ramp, duration: CMTime(value: CMTimeValue(Self.frames), timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        let placed = project.importClip(media, intoTimeline: t)
        let clip = try #require(placed)
        project.setOpacity(99, ofClip: clip.clipID, in: t)

        let exported4444 = root.appending(path: "4444.mov"), exported422 = root.appending(path: "422.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported4444)
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: exported422)

        print("PrecisionProbe: source decoded:            \(Self.describe(try await Self.decodedRow(ramp)))")
        print("PrecisionProbe: export's compositor:       \(Self.describe(try await Self.drawnRow(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))))")
        print("PrecisionProbe: ProRes 4444 export:        \(Self.describe(try await Self.decodedRow(exported4444)))")
        print("PrecisionProbe: ProRes 422 export:         \(Self.describe(try await Self.decodedRow(exported422)))")
        print("PrecisionProbe: SDR viewer (8 bits):       \(Self.describe(try await Self.drawnRow(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues())))))")
    }
}
