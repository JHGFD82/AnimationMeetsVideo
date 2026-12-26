import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// The viewer's picture at Full quality against the export's, in SDR
/// (phase 7, "Viewer against export", code-review-plan.md). What is compared:
/// the compositors' own output buffers, not what a display shows; Rec. 709
/// RGB as stored (gamma-encoded), alpha opaque, as 8-bit values (the SDR
/// viewer draws in 8-bit BGRA, export in half floats, which are rounded to
/// 8 bits). The reference is the export's build drawn by its compositor;
/// against it, the viewer's build from the original files, the viewer's
/// build from ProRes 422 viewer copies (as `ViewerCopies` makes), and a
/// ProRes 4444 export, for what the codec alone loses. The outlines movie
/// at half opacity, with an effect, over the gradient one
/// (`ReviewFixtures`), 24 frames at 320×180.
///
///     VIEWER_EXPORT=1 swift test --filter ViewerAgainstExportProbe
///
/// `VIEWER_EXPORT_EFFECT=<kind>` puts another effect on the top clip in
/// place of Chromatic Aberration (`twirl`, `gradientMap`, `posterize`...),
/// and `VIEWER_EXPORT_PLAIN=1` none. It also exports twice, decodes the
/// source both as the viewer and as export do, and counts half-float values
/// outside 0 to 1 in the export's compositor output. With several package
/// effects the export file differs from its own compositor's output and
/// the viewer's, deterministically (F154, code-review-notes.md).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VIEWER_EXPORT"] != nil))
struct ViewerAgainstExportProbe {
    static let frames = 24

    /// Half-float values read outside 0 to 1, and pixels not opaque, since
    /// the last reset: what an 8-bit picture clamps and an encoder may not.
    static let outOfRange = OSAllocatedUnfairLock(initialState: 0)
    static let translucent = OSAllocatedUnfairLock(initialState: 0)

    /// Each frame as 8-bit RGB, from a buffer in either compositor's format.
    static func rgb(_ buffer: CVPixelBuffer) throws -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        var out: [UInt8] = []
        out.reserveCapacity(width * height * 3)
        let half = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_64RGBAHalf
        for y in 0..<height {
            for x in 0..<width {
                if half {
                    let p = (base + y * row).assumingMemoryBound(to: Float16.self) + x * 4
                    for c in 0..<3 {
                        let value = Float(p[c])
                        if value < -1e-3 || value > 1.001 { outOfRange.withLock { $0 += 1 } }
                        out.append(UInt8((value.clamped(between: 0, and: 1) * 255).rounded()))
                    }
                    if Float(p[3]) < 0.999 { translucent.withLock { $0 += 1 } }
                } else {
                    let p = (base + y * row).assumingMemoryBound(to: UInt8.self) + x * 4
                    out.append(p[2]); out.append(p[1]); out.append(p[0])
                }
            }
        }
        return out
    }

    /// The first `frames` frames `composed` draws, from its compositor, in
    /// the compositor's own format.
    static func drawn(_ composed: ComposedTimeline) async throws -> [[UInt8]] {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: composed.viewerPixelFormat]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(frames), timescale: 24))
        #expect(reader.startReading())
        var out: [[UInt8]] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) { out.append(try rgb(buffer)) }
        }
        return out
    }

    static func decoded(_ url: URL, as format: OSType = kCVPixelFormatType_64RGBAHalf) async throws -> [[UInt8]] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(frames), timescale: 24))
        #expect(reader.startReading())
        var out: [[UInt8]] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) { out.append(try rgb(buffer)) }
        }
        return out
    }

    static func proRes422Copy(of url: URL, to copy: URL) async throws {
        let session = try #require(AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetAppleProRes422LPCM))
        try await session.export(to: copy, as: .mov)
    }

    static func compare(_ a: [[UInt8]], _ b: [[UInt8]]) -> String {
        var largest = 0, sum = 0.0, squares = 0.0, count = 0, over2 = 0, over8 = 0
        var where8: [String] = []
        let width = ReviewFixtures.width
        for (frame, (x, y)) in zip(a, b).enumerated() {
            for (index, (p, q)) in zip(x, y).enumerated() {
                let d = abs(Int(p) - Int(q))
                largest = max(largest, d); sum += Double(d); squares += Double(d * d); count += 1
                if d > 2 { over2 += 1 }
                if d > 8 {
                    over8 += 1
                    if where8.count < 4 { where8.append("f\(frame) x\((index / 3) % width) y\((index / 3) / width) c\(index % 3) \(p)/\(q)") }
                }
            }
        }
        let mse = squares / Double(max(count, 1))
        return String(format: "largest %d, mean %.3f, %.2f%% over 2, %.3f%% over 8, PSNR %.1f dB, %d frames against %d", largest, sum / Double(max(count, 1)),
                      100 * Double(over2) / Double(max(count, 1)), 100 * Double(over8) / Double(max(count, 1)),
                      mse == 0 ? .infinity : 10 * log10(255 * 255 / mse), a.count, b.count) + "; over 8 at " + where8.joined(separator: ", ")
    }

    @Test @MainActor func theViewerAtFullQualityAgainstTheExport() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-viewer-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let duration = CMTime(value: 1, timescale: 24)
        let gradient = root.appending(path: "gradient.mov"), outlines = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeCompressedMovie(to: gradient, picture: .gradient, timing: .constant(duration), count: Self.frames + 6)
        try await ReviewFixtures.writeCompressedMovie(to: outlines, picture: .outlines, timing: .constant(duration), count: Self.frames + 6)
        func media(_ url: URL) -> MediaClip {
            MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(Self.frames + 6), timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "H.264")
        }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let placedBottom = project.importClip(media(gradient), intoTimeline: t)
        let placedTop = project.importClip(media(outlines), intoTimeline: t)
        _ = try #require(placedBottom)
        let top = try #require(placedTop)
        project.setOpacity(50, ofClip: top.clipID, in: t)
        if ProcessInfo.processInfo.environment["VIEWER_EXPORT_PLAIN"] == nil { _ = project.addEffect((EffectKind(rawValue: ProcessInfo.processInfo.environment["VIEWER_EXPORT_EFFECT"] ?? "") ?? .chromaticAberration), toClip: top.clipID, in: t) }

        let reference = try await Self.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))
        print("ViewerAgainstExportProbe: the export's compositor drew \(Self.outOfRange.withLock { $0 }) values outside 0 to 1, \(Self.translucent.withLock { $0 }) pixels not opaque")
        let viewer = try await Self.drawn(try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues())
        ))
        let gradientCopy = root.appending(path: "gradient-copy.mov"), outlinesCopy = root.appending(path: "outlines-copy.mov")
        try await Self.proRes422Copy(of: gradient, to: gradientCopy)
        try await Self.proRes422Copy(of: outlines, to: outlinesCopy)
        let range = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(Self.frames + 6), timescale: 24))
        let copies = ViewerCopyIndex(copies: [
            gradient.standardizedFileURL: [ViewerCopyIndex.Copy(range: range, url: gradientCopy, offset: .zero)],
            outlines.standardizedFileURL: [ViewerCopyIndex.Copy(range: range, url: outlinesCopy, offset: .zero)],
        ])
        let viewerFromCopies = try await Self.drawn(try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues()), viewerCopies: copies
        ))
        let exportURL = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exportURL)
        let exported = try await Self.decoded(exportURL)

        #expect(reference.count == Self.frames)
        print("ViewerAgainstExportProbe: viewer at Full, originals, against export's compositor: \(Self.compare(viewer, reference))")
        print("ViewerAgainstExportProbe: viewer at Full, ProRes 422 viewer copies, against it:  \(Self.compare(viewerFromCopies, reference))")
        print("ViewerAgainstExportProbe: ProRes 4444 export file against it:                    \(Self.compare(exported, reference))")
        // The same export again: whether it draws the same thing twice.
        let againURL = root.appending(path: "4444-again.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: againURL)
        print("ViewerAgainstExportProbe: the export file against the same exported again:   \(Self.compare(try await Self.decoded(againURL), exported))")
        // The source alone, decoded as the SDR viewer decodes it and as
        // export does: what differs before anything is drawn.
        let asViewer = try await Self.decoded(outlines, as: kCVPixelFormatType_32BGRA)
        let asExport = try await Self.decoded(outlines)
        print("ViewerAgainstExportProbe: the outlines movie decoded to BGRA against half floats: \(Self.compare(asViewer, asExport))")
        // A frame early or late would show as a shift: against the frames
        // either side.
        print("ViewerAgainstExportProbe: the export file against the frame after:            \(Self.compare(Array(exported.dropLast()), Array(reference.dropFirst())))")
        print("ViewerAgainstExportProbe: the export file against the frame before:           \(Self.compare(Array(exported.dropFirst()), Array(reference.dropLast())))")
        print("ViewerAgainstExportProbe: the viewer against the frame after:                 \(Self.compare(Array(viewer.dropLast()), Array(reference.dropFirst())))")
    }
}
