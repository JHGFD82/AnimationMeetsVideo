import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where a source's picture lands in the export (phase 7, "Geometry",
/// code-review-plan.md): a grey movie with a red block at its stored top
/// left, written with a rotation in its track, non-square pixels or an odd
/// size, in a timeline of a given size, exported as ProRes 4444 and read
/// back. The red block's box and the box of everything not black say where
/// the picture went and what shape it is.
///
///     GEOMETRY_PROBE=1 swift test --filter GeometryProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GEOMETRY_PROBE"] != nil))
struct GeometryProbe {
    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var width: Int
        var height: Int
        /// Horizontal against vertical spacing of the stored pixels.
        var pixelAspect: (Int, Int) = (1, 1)
        var rotated = false
        var timeline: CGSize
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "square pixels, the timeline's size", width: 320, height: 180, timeline: CGSize(width: 320, height: 180)),
        Case(name: "turned a quarter clockwise in its track", width: 320, height: 180, rotated: true, timeline: CGSize(width: 180, height: 320)),
        Case(name: "pixels 4:3 wide, 240×180 stored, shown 320×180", width: 240, height: 180, pixelAspect: (4, 3), timeline: CGSize(width: 320, height: 180)),
        Case(name: "an odd size, 321×181, in 320×180", width: 321, height: 181, timeline: CGSize(width: 320, height: 180)),
        Case(name: "4:3 square pixels in a 16:9 timeline", width: 240, height: 180, timeline: CGSize(width: 320, height: 180)),
        // A DVD's 16:9: 720×480 stored, shown 853⅓×480.
        Case(name: "pixels 32:27 wide, 720×480 stored, in 640×360", width: 720, height: 480, pixelAspect: (32, 27), timeline: CGSize(width: 640, height: 360)),
        Case(name: "pixels 4:3 wide, turned a quarter clockwise", width: 240, height: 180, pixelAspect: (4, 3), rotated: true, timeline: CGSize(width: 180, height: 320)),
    ]

    static func writeMovie(_ test: Case, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: test.width, AVVideoHeightKey: test.height]
        if test.pixelAspect != (1, 1) {
            settings[AVVideoPixelAspectRatioKey] = [
                AVVideoPixelAspectRatioHorizontalSpacingKey: test.pixelAspect.0, AVVideoPixelAspectRatioVerticalSpacingKey: test.pixelAspect.1,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        if test.rotated {
            // A quarter turn clockwise, as a phone held upright records.
            input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(test.height), ty: 0)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: test.width, kCVPixelBufferHeightKey as String: test.height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<6 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, test.width, test.height, kCVPixelFormatType_32BGRA, nil, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = try #require(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<test.height {
                let p = (base + y * row).assumingMemoryBound(to: UInt8.self)
                for x in 0..<test.width {
                    let red = x >= 12 && x < 72 && y >= 12 && y < 72
                    p[4 * x] = red ? 20 : 128; p[4 * x + 1] = red ? 20 : 128; p[4 * x + 2] = red ? 230 : 128; p[4 * x + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) } // real time: the writer has no callback here.
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    /// The boxes of the red block and of everything not black, in the
    /// first frame of `url`, as "x y width×height".
    static func boxes(_ url: URL) async throws -> (red: String, picture: String, ratio: Double, redAt: CGPoint, pictureAt: CGRect) {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        let buffer = try #require(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
        var red = (minX: Int.max, minY: Int.max, maxX: -1, maxY: -1), picture = red
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            let p = (base + y * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<CVPixelBufferGetWidth(buffer) {
                let b = Int(p[4 * x]), g = Int(p[4 * x + 1]), r = Int(p[4 * x + 2])
                if r > 180 && g < 90 && b < 90 { red = (min(red.minX, x), min(red.minY, y), max(red.maxX, x), max(red.maxY, y)) }
                if r + g + b > 60 { picture = (min(picture.minX, x), min(picture.minY, y), max(picture.maxX, x), max(picture.maxY, y)) }
            }
        }
        func text(_ box: (minX: Int, minY: Int, maxX: Int, maxY: Int)) -> String {
            box.maxX < 0 ? "none" : "at \(box.minX),\(box.minY) \(box.maxX - box.minX + 1)×\(box.maxY - box.minY + 1)"
        }
        let ratio = red.maxX < 0 ? 0 : Double(red.maxX - red.minX + 1) / Double(red.maxY - red.minY + 1)
        return (text(red), text(picture), ratio, CGPoint(x: red.minX, y: red.minY),
                CGRect(x: picture.minX, y: picture.minY, width: picture.maxX - picture.minX + 1, height: picture.maxY - picture.minY + 1))
    }

    /// `test`'s movie in its timeline, exported as ProRes 4444, and where
    /// the red block and the picture landed.
    @MainActor
    static func land(_ test: Case) async throws -> (red: String, picture: String, ratio: Double, redAt: CGPoint, pictureAt: CGRect) {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-geometry-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "source.mov")
        try await writeMovie(test, to: source)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = test.timeline
        let media = MediaClip(name: "source", kind: .video, url: source, duration: CMTime(value: 6, timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        _ = try #require(project.importClip(media, intoTimeline: t).map { $0 })
        let exported = root.appending(path: "export.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        return try await boxes(exported)
    }

    @Test(arguments: cases)
    @MainActor func whereThePictureLands(_ test: Case) async throws {
        let found = try await Self.land(test)
        print(String(format: "GeometryProbe: %@: in %.0f×%.0f, picture %@, red block %@ (width over height %.2f)",
                     test.name, test.timeline.width, test.timeline.height, found.picture, found.red, found.ratio))
    }
}
