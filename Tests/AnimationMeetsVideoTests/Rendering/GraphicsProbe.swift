import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Whether graphics stay sharp at every scale and look the same exported
/// (phase 7, "Graphics", code-review-plan.md). Each case is white on black
/// in a 320×180 timeline, drawn by the export's compositor at Full and at
/// Half, and as a ProRes 4444 export, then measured along the middle row:
/// how many pixels are part way between the two (neither below 5% nor
/// above 95%), which is about one an edge when it is drawn at the size it
/// ends up and about the scale an edge when a small picture is enlarged.
/// Each case is drawn small and scaled 400%, against the same made that
/// big, so a case that holds has as many soft pixels either way.
///
///     GRAPHICS_PROBE=1 swift test --filter GraphicsProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GRAPHICS_PROBE"] != nil), .serialized)
struct GraphicsProbe {
    static let size = CGSize(width: 320, height: 180)
    static let second = CMTime(value: 1, timescale: 24)

    /// The middle row's green values, 0...1, of the first frame `composed`
    /// draws at `scale`.
    static func row(_ composed: ComposedTimeline, scale: Double) async throws -> [Float] {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        )
        output.videoComposition = composed.videoComposition(scaledBy: scale)
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: second)
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        return try middleRow(try #require(CMSampleBufferGetImageBuffer(sample)))
    }

    /// The middle row of an exported movie's first frame.
    static func exportedRow(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: second)
        #expect(reader.startReading())
        let sample = try #require(try await OffPool.run { output.copyNextSampleBuffer() })
        defer { reader.cancelReading() }
        return try middleRow(try #require(CMSampleBufferGetImageBuffer(sample)))
    }

    static func middleRow(_ buffer: CVPixelBuffer) throws -> [Float] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        let p = (base + (height / 2) * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: Float16.self)
        return (0..<width).map { Float(p[4 * $0 + 1]) }
    }

    /// Pixels part way between black and white, and how many edges.
    static func soft(_ row: [Float]) -> (soft: Int, edges: Int) {
        let soft = row.filter { $0 > 0.05 && $0 < 0.95 }.count
        let edges = zip(row, row.dropFirst()).filter { ($0 < 0.5) != ($1 < 0.5) }.count
        return (soft, edges)
    }

    enum Case: String, CaseIterable {
        case rectangle, path, text, nested, nestedBlurred, still
    }

    /// A project drawing `kind` white on black, made `factor` times smaller
    /// and scaled up by as much, or made at its size when `factor` is 1.
    @MainActor
    static func project(_ kind: Case, factor: Double, in folder: URL) throws -> (EditingProject, UUID) {
        var project = EditingProject.empty
        let root = project.rootTimelineID
        project.timelines[0].frameSize = size
        // Edges off the pixel grid, as most are.
        let width = 162.6 / factor, height = 81.3 / factor
        func scaled(_ effects: inout [Effect]) {
            guard factor != 1 else { return }
            var scale = EffectControl(kind: .scale)
            scale.number = AnimatedValue(ComponentValue(values: [factor * 100, factor * 100]))
            effects.append(Effect(kind: .transform, controls: [scale]))
        }
        func shapeClip(_ kind: EffectKind, in timeline: UUID, configure: (inout Effect) -> Void) throws -> UUID {
            let made = project.addShapeLayer(kind, to: timeline, duration: CMTime(seconds: 2, preferredTimescale: 600))
            let added = try #require(made)
            project.editClip(added.clipID, in: timeline) { clip in
                configure(&clip.effects[0])
                clip.effects[0].changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [1, 1, 1, 1])) }
            }
            return added.clipID
        }
        func box(_ effect: inout Effect) {
            effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [width, height])) }
        }
        switch kind {
        case .rectangle:
            let clip = try shapeClip(.rectangle, in: root, configure: box)
            project.editClip(clip, in: root) { scaled(&$0.effects) }
        case .path:
            let clip = try shapeClip(.path, in: root) { effect in
                let path = FreePath(vertices: [
                    .init(CGPoint(x: -width / 2, y: -height / 2)), .init(CGPoint(x: width / 2, y: -height / 2)),
                    .init(CGPoint(x: width / 2, y: height / 2)), .init(CGPoint(x: -width / 2, y: height / 2)),
                ], closed: true)
                effect.changeControl(.path) { control in
                    control.number = AnimatedValue(ComponentValue(values: path.values))
                    control.closed = true
                }
            }
            project.editClip(clip, in: root) { scaled(&$0.effects) }
        case .text:
            let clip = try shapeClip(.text, in: root) { effect in
                effect.text?.string = "IHI"
                effect.changeControl(.fontSize) { $0.number = AnimatedValue(ComponentValue(values: [120 / factor])) }
            }
            project.editClip(clip, in: root) { scaled(&$0.effects) }
        case .nested, .nestedBlurred:
            let inner = project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
            let clip = try shapeClip(.rectangle, in: inner, configure: box)
            if kind == .nestedBlurred {
                // An effect measured in pixels keeps the group's move off
                // its layers: the group is drawn, then moved.
                project.editClip(clip, in: inner) { $0.effects.append(look(EffectKind(package: "gaussianBlur"), ["blurRadius": [0]])) }
            }
            let embedded = project.embedTimeline(inner, intoTimeline: root)
            let placed = try #require(embedded)
            project.editClip(placed.clipID, in: root) { scaled(&$0.effects) }
        case .still:
            // A white box drawn into a PNG at its size, fitted to the frame.
            let url = folder.appending(path: "box-\(factor).png")
            try writeBox(to: url, frame: CGSize(width: size.width / factor, height: size.height / factor), box: CGSize(width: width, height: height))
            let media = MediaClip(name: "box", kind: .image, url: url, duration: CMTime(seconds: 5, preferredTimescale: 600),
                                  frameRate: 0, colorSpace: .rec709, codecName: "PNG")
            // Fitted to the frame, a PNG `factor` times smaller is enlarged
            // by as much.
            let placed = project.importClip(media, intoTimeline: root)
            #expect(placed != nil)
        }
        return (project, root)
    }

    static func writeBox(to url: URL, frame: CGSize, box: CGSize) throws {
        let w = Int(frame.width.rounded()), h = Int(frame.height.rounded())
        let context = try #require(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: (Double(w) - box.width) / 2, y: (Double(h) - box.height) / 2, width: box.width, height: box.height))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test(arguments: Case.allCases)
    @MainActor func scaledUpAgainstMadeBig(_ kind: Case) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-graphics-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var lines: [String] = []
        for factor in [1.0, 4.0] {
            let (project, t) = try Self.project(kind, factor: factor, in: folder)
            let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
            let full = Self.soft(try await Self.row(composed, scale: 1))
            let half = Self.soft(try await Self.row(composed, scale: 0.5))
            let exported = folder.appending(path: "\(kind)-\(factor).mov")
            _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
            let export = Self.soft(try await Self.exportedRow(exported))
            lines.append(String(
                format: "%@ ×%.0f: Full %d soft over %d edges, Half %d over %d, export %d over %d",
                factor == 1 ? "made big" : "scaled", factor, full.soft, full.edges, half.soft, half.edges, export.soft, export.edges
            ))
        }
        print("GraphicsProbe: \(kind): " + lines.joined(separator: "; "))
    }
}
