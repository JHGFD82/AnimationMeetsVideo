import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the compositor hands on for a source of known colors, read from its
/// own output (the pixels export encodes, before any display): a solid
/// movie of white and a color per case, written with the color tags given,
/// in a timeline of the color space given. Phase 7, "Color"
/// (code-review-plan.md): each source's matrix, transfer function and range
/// converted exactly once. Each case is read passed through (a lone clip),
/// drawn (at 99% opacity, so the compositor draws it), and exported as
/// ProRes 4444 both ways, the file's tags and values read back. A clip in
/// another color space than its timeline's isn't converted (F153,
/// code-review-notes.md).
///
///     COLOR_PROBE=1 swift test --filter ColorConversionProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["COLOR_PROBE"] != nil))
struct ColorConversionProbe {
    static let side = 64

    enum Tags {
        case rec709, rec601, rec2020PQ

        var properties: [String: String] {
            switch self {
            case .rec709:
                [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
            case .rec601:
                [AVVideoColorPrimariesKey: AVVideoColorPrimaries_SMPTE_C, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_601_4]
            case .rec2020PQ:
                [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
            }
        }

        var attachments: [CFString: CFString] {
            switch self {
            case .rec709:
                [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
                 kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                 kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
            case .rec601:
                [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_SMPTE_C,
                 kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                 kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_601_4]
            case .rec2020PQ:
                [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_2020,
                 kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
                 kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_2020]
            }
        }

        var clipColorSpace: ProjectColorSpace { self == .rec2020PQ ? .rec2020PQ : .rec709 }
    }

    /// A movie whose left half is `white` and right half `color` (code
    /// values, as stored), tagged `tags`: H.264 from 8-bit BGRA for SDR,
    /// ProRes 4444 from half floats for PQ.
    static func writeMovie(to url: URL, tags: Tags, white: [Float], color: [Float]) async throws {
        let hdr = tags == .rec2020PQ
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hdr ? AVVideoCodecType.proRes4444 : AVVideoCodecType.h264,
            AVVideoWidthKey: side, AVVideoHeightKey: side,
            AVVideoColorPropertiesKey: tags.properties,
        ])
        let format = hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<12 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, side, side, format, nil, &buffer)
            let pixels = try #require(buffer)
            for (key, value) in tags.attachments { CVBufferSetAttachment(pixels, key, value, .shouldPropagate) }
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = try #require(CVPixelBufferGetBaseAddress(pixels)), row = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<side {
                for x in 0..<side {
                    let value = x < side / 2 ? white : color
                    if hdr {
                        let p = (base + y * row).assumingMemoryBound(to: Float16.self) + x * 4
                        p[0] = Float16(value[0]); p[1] = Float16(value[1]); p[2] = Float16(value[2]); p[3] = 1
                    } else {
                        let p = (base + y * row).assumingMemoryBound(to: UInt8.self) + x * 4
                        p[0] = UInt8((value[2] * 255).rounded()); p[1] = UInt8((value[1] * 255).rounded())
                        p[2] = UInt8((value[0] * 255).rounded()); p[3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) } // real time: the writer has no callback here.
            #expect(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
    }

    static func project(_ url: URL, clipSpace: ProjectColorSpace, timelineSpace: ProjectColorSpace, opacity: Double?) throws -> EditingProject {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: side, height: side)
        project.timelines[0].colorSpace = timelineSpace
        let media = MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: 12, timescale: 24),
                              frameRate: 24, colorSpace: clipSpace, codecName: "test")
        let placed = project.importClip(media, intoTimeline: t)
        let clip = try #require(placed)
        if let opacity { project.setOpacity(opacity, ofClip: clip.clipID, in: t) }
        return project
    }

    /// The white and color halves' middle pixels of a buffer, and its tags.
    static func read(_ buffer: CVPixelBuffer) throws -> (white: [Float], color: [Float], tags: String) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
        func pixel(_ x: Int) -> [Float] {
            let p = (base + (side / 2) * row).assumingMemoryBound(to: Float16.self) + x * 4
            return [Float(p[0]), Float(p[1]), Float(p[2])]
        }
        let tags = [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey].map {
            (CVBufferCopyAttachment(buffer, $0, nil) as? String) ?? "-"
        }.joined(separator: ", ")
        return (pixel(side / 4), pixel(3 * side / 4), tags)
    }

    /// `url` exported as ProRes 4444 from a timeline of `timelineSpace`:
    /// the file's tags and its frame `frame` decoded, without conversion.
    static func exported(_ project: EditingProject, in directory: URL, frame: Int = 0) async throws -> (white: [Float], color: [Float], tags: String) {
        let out = directory.appending(path: "export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes4444, to: out)
        let asset = AVURLAsset(url: out)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let description = try #require(try await track.load(.formatDescriptions).first)
        let fileTags = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction].map {
            (CMFormatDescriptionGetExtension(description, extensionKey: $0) as? String) ?? "-"
        }.joined(separator: ", ")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
        reader.add(output)
        #expect(reader.startReading())
        let buffer = try #require(try await Self.frame(frame, of: output))
        reader.cancelReading()
        let values = try read(buffer)
        return (values.white, values.color, "file " + fileTags)
    }

    /// Frame `index` that `output` gives, reading all before it.
    static func frame(_ index: Int, of output: AVAssetReaderOutput) async throws -> CVPixelBuffer? {
        try await OffPool.run {
            var found: CVPixelBuffer?
            for _ in 0...index { found = output.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) }
            return found
        }
    }

    /// The compositor's frame `frame` of `project`, read in order from the
    /// first: the white and color halves' middle pixels, and its tags.
    static func composited(_ project: EditingProject, frame: Int = 0) async throws -> (white: [Float], color: [Float], tags: String) {
        let t = project.rootTimelineID
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        )
        // Tried as a fix (`COLOR_CONFORM=1`): the video composition saying
        // the timeline's colors. AVFoundation doesn't conform the sources a
        // custom compositor draws: the values were the same, only frames
        // passed through were tagged the timeline's, wrongly (F153).
        var videoComposition = composed.videoComposition
        if ProcessInfo.processInfo.environment["COLOR_CONFORM"] != nil, let video = videoComposition {
            let timeline = try #require(project.timeline(id: t))
            videoComposition = video.changing { video in
                switch timeline.colorSpace {
                case .rec709:
                    video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                    video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                    video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
                case .rec2020PQ:
                    video.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
                    video.colorTransferFunction = AVVideoTransferFunction_SMPTE_ST_2084_PQ
                    video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
                case .rec2020HLG:
                    video.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
                    video.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
                    video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
                }
            }
        }
        output.videoComposition = videoComposition
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(frame) + 1, timescale: 24))
        #expect(reader.startReading())
        let buffer = try #require(try await Self.frame(frame, of: output))
        reader.cancelReading()
        return try read(buffer)
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var tags: Tags
        var timeline: ProjectColorSpace
        var white: [Float]
        var color: [Float]
        var testDescription: String { name }
    }

    // SDR white and a saturated orange, as stored; PQ white at 203 nits
    // (BT.2408's reference white, code 0.58) and an orange under it.
    static let cases: [Case] = [
        Case(name: "SDR 709 in a 709 timeline", tags: .rec709, timeline: .rec709, white: [1, 1, 1], color: [0.9, 0.45, 0.1]),
        Case(name: "SD 601 in a 709 timeline", tags: .rec601, timeline: .rec709, white: [1, 1, 1], color: [0.9, 0.45, 0.1]),
        Case(name: "SDR 709 in a PQ timeline", tags: .rec709, timeline: .rec2020PQ, white: [1, 1, 1], color: [0.9, 0.45, 0.1]),
        Case(name: "PQ in a 709 timeline", tags: .rec2020PQ, timeline: .rec709, white: [0.58, 0.58, 0.58], color: [0.55, 0.45, 0.3]),
        Case(name: "PQ in a PQ timeline", tags: .rec2020PQ, timeline: .rec2020PQ, white: [0.58, 0.58, 0.58], color: [0.55, 0.45, 0.3]),
    ]

    @Test(arguments: cases)
    func aSourceOfKnownColors(_ test: Case) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-color-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await Self.writeMovie(to: url, tags: test.tags, white: test.white, color: test.color)
        func show(_ v: [Float]) -> String { v.map { String(format: "%.3f", $0) }.joined(separator: " ") }
        func report(_ how: String, _ out: (white: [Float], color: [Float], tags: String)) {
            print("ColorConversionProbe: \(test.name), \(how): stored white \(show(test.white)) → \(show(out.white)); color \(show(test.color)) → \(show(out.color)); tags \(out.tags)")
        }
        let plain = try Self.project(url, clipSpace: test.tags.clipColorSpace, timelineSpace: test.timeline, opacity: nil)
        let drawn = try Self.project(url, clipSpace: test.tags.clipColorSpace, timelineSpace: test.timeline, opacity: 99)
        report("passed through", try await Self.composited(plain))
        report("drawn at 99%", try await Self.composited(drawn))
        report("exported 4444 as is", try await Self.exported(plain, in: FileManager.default.temporaryDirectory))
        report("exported 4444 drawn at 99%", try await Self.exported(drawn, in: FileManager.default.temporaryDirectory))
    }
}
