import AVFoundation
import CoreMedia
import ImageIO
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Every picture kind of transition in a real build (phase 7,
/// "Transitions", code-review-plan.md): a 48-frame timeline of the outlines
/// movie (frames 0–24) cut to the moving disc (`ReviewFixtures`, 24–48),
/// with the kind at its defaults three times: in from nothing at the
/// timeline's start (frames 0–8), across the cut, joined (20–28), and out
/// to nothing at the end (40–48). For each it prints, in 8-bit levels:
/// - outside: frames outside the transitions against the same timeline
///   without them (should be 0);
/// - seek: each frame in and beside a transition drawn alone, against the
///   same drawn in playback order (should be 0);
/// - a second build of the project, and the SDR viewer's build at Full,
///   against the first (0, and the viewer's 8-bit decode);
/// - steps: the change from each frame to the next through each
///   transition, with the frame either side, so a jump where one starts or
///   ends stands out against the steps between;
/// - export: a ProRes 4444 export against the compositor's frames, inside
///   the transitions and outside them, and its length against the
///   timeline's;
/// - renders: a ProRes 422 export reusing a background render of every
///   stretch, against the same;
/// - the codec alone: the compositor's own frames written through ProRes
///   4444 (`throughProRes`) and read back, which is what the export is to
///   be measured against. That writer's frames carry no color tags, which
///   costs about 3 levels everywhere (red −3.4, blue +3.4) the export
///   doesn't.
/// `TRANSITIONS_DUMP=<folder>` (with `TRANSITIONS_FRAMES=4,21`) writes the
/// compositor's and the export's frames as PNGs. The kinds run one at a
/// time: run side by side, 25 readers of exported files at once stalled
/// for good in AVFoundation's shared data-ready queue.
///
/// `f154AgainstTheCodecAlone` and `f157AgainstTheCodecAlone` measure those
/// findings' projects the same way (F154: the export is the codec's loss;
/// F157: the color tags the export file takes).
///
///     TRANSITIONS_PROBE=1 swift test --filter TransitionsProbe/eachKind
///     TRANSITIONS_PROBE=1 TRANSITIONS_KIND=morph,glitch swift test --filter TransitionsProbe/eachKind
///     TRANSITIONS_PROBE=1 swift test --filter "TransitionsProbe/f15"
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TRANSITIONS_PROBE"] != nil))
struct TransitionsProbe {
    static let frames = 72
    static let length = 48
    /// The transitions' frames, start to end.
    static let spans = [(name: "in", start: 0, end: 8), (name: "cut", start: 20, end: 28), (name: "out", start: 40, end: 48)]

    static var kinds: [TransitionKind] {
        let all = TransitionKind.allCases.filter { !$0.isAudio }
        guard let only = ProcessInfo.processInfo.environment["TRANSITIONS_KIND"] else { return all }
        let names = only.split(separator: ",").map(String.init)
        return all.filter { names.contains($0.rawValue) }
    }

    static func movies(in root: URL, codec: AVVideoCodecType = .proRes422) async throws -> (outlines: URL, disc: URL) {
        let outlines = root.appending(path: "outlines.mov"), disc = root.appending(path: "disc.mov")
        try await ReviewFixtures.writeMovie(to: outlines, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: frames, codec: codec)
        try await ReviewFixtures.writeMovie(to: disc, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: frames, codec: codec)
        return (outlines, disc)
    }

    /// The timeline, with `kind` at both ends and the cut, or with none.
    @MainActor
    static func project(_ kind: TransitionKind?, outlines: URL, disc: URL) throws -> EditingProject {
        func media(_ url: URL) -> MediaClip {
            MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(frames), timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        }
        func at(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: 24) }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let a = media(outlines), b = media(disc)
        let imported = project.importClip(a, intoTimeline: t)
        let placed = try #require(imported)
        project.addMedia(b)
        // Each with footage to spare either side, for the joint.
        project.editClip(placed.clipID, in: t) { clip in
            clip.startOffset = .zero
            clip.trimStart = at(24)
            clip.trimEnd = at(48)
        }
        let second = TimelineClip(source: .media(b.id), startOffset: at(24), trimStart: at(24), trimEnd: at(48))
        let index = try #require(project.timelines.firstIndex { $0.id == t })
        project.timelines[index].layers[0].clips.append(second)
        guard let kind else { return project }
        project.setTransition(kind, at: .leading, of: placed.clipID, in: t, layer: placed.layerID)
        project.setTransitionDuration(at(8), at: .leading, of: placed.clipID, in: t, layer: placed.layerID)
        project.setTransition(kind, at: .leading, of: second.id, in: t, layer: placed.layerID)
        project.applyJointEdit(.place(duration: at(8), lead: at(4)), at: second.id, in: t, layer: placed.layerID)
        project.setTransition(kind, at: .trailing, of: second.id, in: t, layer: placed.layerID)
        project.setTransitionDuration(at(8), at: .trailing, of: second.id, in: t, layer: placed.layerID)
        return project
    }

    /// Every frame of the movie at `url`, as 8-bit RGB.
    static func decoded(_ url: URL) async throws -> [[UInt8]] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
        reader.add(output)
        #expect(reader.startReading())
        var out: [[UInt8]] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) {
                out.append(try ViewerAgainstExportProbe.rgb(buffer))
            }
        }
        return out
    }

    /// Writes 8-bit RGB of the fixtures' size as a PNG.
    static func png(_ rgb: [UInt8], to url: URL) throws {
        let width = ReviewFixtures.width, height = rgb.count / 3 / width
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            rgba[index * 4] = rgb[index * 3]; rgba[index * 4 + 1] = rgb[index * 3 + 1]; rgba[index * 4 + 2] = rgb[index * 3 + 2]
        }
        let image = try rgba.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            return try #require(context.makeImage())
        }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// `frames` (8-bit RGB) written through ProRes 4444 at 24 fps and
    /// read back: the codec's own loss on those pictures. Tagged with
    /// `colors` (`AVVideoColorPropertiesKey`'s), or Rec. 709 with
    /// `tagged709`, or not at all.
    static func throughProRes(
        _ frames: [[UInt8]], at url: URL, tagged709: Bool = false, colors: [String: String]? = nil
    ) async throws -> [[UInt8]] {
        let width = ReviewFixtures.width, height = (frames.first?.count ?? 0) / 3 / width
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let tags = tagged709 ? ColorConversionProbe.Tags.rec709.properties : colors
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ].merging(tags.map { [AVVideoColorPropertiesKey: $0] } ?? [:]) { $1 })
        input.mediaTimeScale = 24
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for (index, rgb) in frames.enumerated() {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2)) // real time: the writer's input has no wait to await
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<height {
                for x in 0..<width {
                    let from = (y * width + x) * 3, to = y * stride + x * 4
                    base[to] = rgb[from + 2]; base[to + 1] = rgb[from + 1]; base[to + 2] = rgb[from]; base[to + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 24))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return try await decoded(url)
    }

    static func mean(_ a: [UInt8], _ b: [UInt8]) -> Double { MomentsProbe.difference(a, b).mean }

    /// F154's project (the outlines movie at half opacity over the
    /// gradient, with `effect`): its compositor's frames through ProRes 4444
    /// alone, against the export's loss.
    @Test(arguments: ["none", "chromaticAberration", "gradientMap", "posterize", "twirl"])
    @MainActor func f154AgainstTheCodecAlone(_ effect: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-f154-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let count = ViewerAgainstExportProbe.frames + 6
        let gradient = root.appending(path: "gradient.mov"), outlines = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeMovie(to: gradient, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: count)
        try await ReviewFixtures.writeMovie(to: outlines, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: count)
        func media(_ url: URL) -> MediaClip {
            MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(count), timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        _ = project.importClip(media(gradient), intoTimeline: t)
        let placedTop = project.importClip(media(outlines), intoTimeline: t)
        let top = try #require(placedTop)
        project.setOpacity(50, ofClip: top.clipID, in: t)
        if let kind = EffectKind(rawValue: effect) { #expect(project.addEffect(kind, toClip: top.clipID, in: t) != nil) }
        let reference = try await ViewerAgainstExportProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))
        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let exportedFrames = Array(try await Self.decoded(exported).prefix(reference.count))
        let alone = try await Self.throughProRes(reference, at: root.appending(path: "codec.mov"))
        func worst(_ frames: [[UInt8]]) -> String {
            let found = zip(frames, reference).map { MomentsProbe.difference($0, $1) }
            return String(format: "largest %d, worst mean %.2f", found.map(\.largest).max() ?? -1, found.map(\.mean).max() ?? -1)
        }
        print("TransitionsProbe: F154 \(effect): export \(worst(exportedFrames)); the compositor's frames through ProRes 4444 alone \(worst(alone))")
    }

    /// F157's cases (`MomentsProbe`'s Trails and same-movie Morph): how
    /// many pixels the compositor leaves translucent, the export's loss, and
    /// the compositor's frames through ProRes 4444 alone.
    @Test(arguments: ["none", "trails", "morph", "none-709", "trails-709", "morph-709"])
    @MainActor func f157AgainstTheCodecAlone(_ name: String) async throws {
        let kind = name.replacingOccurrences(of: "-709", with: "")
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-f157-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var movie = try await MomentsProbe.movie(in: root)
        if name.hasSuffix("-709") {
            // The same movie, tagged Rec. 709 throughout.
            let tagged = root.appending(path: "outlines-709.mov")
            _ = try await Self.throughProRes(try await Self.decoded(movie), at: tagged, tagged709: true)
            movie = tagged
        }
        let project = try MomentsProbe.project(kind, movie: movie)
        let t = project.rootTimelineID
        ViewerAgainstExportProbe.translucent.withLock { $0 = 0 }
        let reference = try await MomentsProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t), from: 0, count: 24)
        let translucent = ViewerAgainstExportProbe.translucent.withLock { $0 }
        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let exportedFrames = Array(try await Self.decoded(exported).prefix(reference.count))
        let alone = try await Self.throughProRes(reference, at: root.appending(path: "codec.mov"))
        func worst(_ frames: [[UInt8]]) -> String {
            let found = zip(frames, reference).map { MomentsProbe.difference($0, $1) }
            guard let index = found.indices.max(by: { found[$0].mean < found[$1].mean }) else { return "-" }
            return String(format: "worst mean %.2f at %d (r %+.1f g %+.1f b %+.1f)", found[index].mean, index,
                          found[index].signed[0], found[index].signed[1], found[index].signed[2])
        }
        do {
            let keys = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionExtension_YCbCrMatrix]
            func tags(_ description: CMFormatDescription) -> String {
                keys.map { (CMFormatDescriptionGetExtension(description, extensionKey: $0) as? String) ?? "-" }.joined(separator: "/")
            }
            let exportedAsset = AVURLAsset(url: exported)
            let track = try #require(try await exportedAsset.loadTracks(withMediaType: .video).first)
            let file = try await track.load(.formatDescriptions).map(tags)
            let reader = try AVAssetReader(asset: exportedAsset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            #expect(reader.startReading())
            var descriptions: [CMFormatDescription] = []
            try await OffPool.run {
                while let sample = output.copyNextSampleBuffer() {
                    guard CMSampleBufferGetNumSamples(sample) > 0, let description = CMSampleBufferGetFormatDescription(sample) else { continue }
                    descriptions.append(description)
                }
            }
            let perFrame = descriptions.map(tags)
            let source = try #require(try await AVURLAsset(url: movie).loadTracks(withMediaType: .video).first)
            let sourceTags = try await source.load(.formatDescriptions).map(tags)
            print("TransitionsProbe: F157 \(name): source movie \(sourceTags); export file \(file); its frames' \(Set(perFrame))")
        }
        print("TransitionsProbe: F157 \(name): \(translucent) translucent pixels over \(reference.count) frames; export \(worst(exportedFrames)); "
              + "the compositor's frames through ProRes 4444 alone \(worst(alone))")
    }

    @Test(arguments: kinds)
    @MainActor func eachKindInARealBuild(_ kind: TransitionKind) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-transitions-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (outlines, disc) = try await Self.movies(in: root)
        let project = try Self.project(kind, outlines: outlines, disc: disc)
        let plainProject = try Self.project(nil, outlines: outlines, disc: disc)
        let t = project.rootTimelineID
        let clips = project.timeline(id: t)?.layers.first?.clips ?? []
        let placedSpans = clips.flatMap { clip in
            [clip.transition(at: .leading), clip.transition(at: .trailing)].compactMap { $0 }.map { "\($0.kind.rawValue) \($0.duration.seconds * 24)" }
        }

        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let inOrder = try await MomentsProbe.drawn(composed, from: 0, count: Self.length)
        let plain = try await MomentsProbe.drawn(
            try await CompositionExporter.buildComposedTimeline(for: plainProject, timelineID: plainProject.rootTimelineID), from: 0, count: Self.length
        )
        try #require(inOrder.count == Self.length && plain.count == Self.length, "drew \(inOrder.count) and \(plain.count)")

        let inside = Set(Self.spans.flatMap { $0.start..<$0.end })
        let outside = (0..<Self.length).filter { !inside.contains($0) }.map { MomentsProbe.difference(inOrder[$0], plain[$0]).largest }.max() ?? 0

        var seekLargest = 0
        for frame in Self.spans.flatMap({ max($0.start - 1, 0)...min($0.end, Self.length - 1) }) {
            let alone = try #require(try await MomentsProbe.drawn(composed, from: frame, count: 1).first)
            seekLargest = max(seekLargest, MomentsProbe.difference(alone, inOrder[frame]).largest)
        }
        // A second build of the same project, drawn the same way: whether a
        // build draws what another does, apart from any export.
        let rebuilt = try await MomentsProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t), from: 0, count: Self.length)
        let rebuiltWorst = zip(rebuilt, inOrder).map { MomentsProbe.difference($0, $1).mean }.max() ?? -1
        // The viewer's build (for preview, at Full), as `RenderingChecksTests`
        // does for the SDR viewer.
        let viewer = try await ViewerAgainstExportProbe.drawn(try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues())
        ))
        let viewerWorst = zip(viewer, inOrder).enumerated().filter { inside.contains($0.offset) }.map { MomentsProbe.difference($0.element.0, $0.element.1).mean }.max() ?? -1
        print("TransitionsProbe: \(kind.rawValue): a second build's worst mean \(String(format: "%.2f", rebuiltWorst)); "
              + "the viewer's at Full, inside, worst mean \(String(format: "%.2f", viewerWorst)) over \(viewer.count) frames")

        let steps = Self.spans.map { span -> String in
            let range = max(span.start - 1, 0)..<min(span.end + 1, Self.length)
            let values = zip(range.dropLast(), range.dropFirst()).map { Self.mean(inOrder[$0.0], inOrder[$0.1]) }
            return "\(span.name) " + values.map { String(format: "%.1f", $0) }.joined(separator: " ")
        }

        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let exportedFrames = try await Self.decoded(exported)
        let exportedLength = try await AVURLAsset(url: exported).load(.duration)
        // TRANSITIONS_DUMP=<folder> writes the compositor's and the
        // export's frames (TRANSITIONS_FRAMES, default 21) as PNGs.
        if let folder = ProcessInfo.processInfo.environment["TRANSITIONS_DUMP"] {
            let wanted = (ProcessInfo.processInfo.environment["TRANSITIONS_FRAMES"] ?? "21").split(separator: ",").compactMap { Int($0) }
            for frame in wanted where frame < inOrder.count && frame < exportedFrames.count {
                try Self.png(inOrder[frame], to: URL(filePath: folder).appending(path: "\(kind.rawValue)-\(frame)-compositor.png"))
                try Self.png(exportedFrames[frame], to: URL(filePath: folder).appending(path: "\(kind.rawValue)-\(frame)-export.png"))
            }
        }

        let package = root.appending(path: "Probe.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)
        let cache = RenderCache(packageURL: package)
        for segment in composed.segments where segment.needsRender {
            try await SegmentRenderer.render(segment, from: composed, into: cache)
        }
        let fromRenders = root.appending(path: "422.mov")
        let reused = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: fromRenders, cache: cache)
        let renderedFrames = try await Self.decoded(fromRenders)

        /// Against the compositor's frames, inside the transitions and
        /// outside them (the codec's own loss on the same pictures).
        func against(_ frames: [[UInt8]]) -> String {
            func worst(_ which: [Int]) -> String {
                var largest = 0, worstMean = 0.0, worstFrame = -1, signed = [0.0, 0.0, 0.0]
                for index in which where index < frames.count {
                    let found = MomentsProbe.difference(frames[index], inOrder[index])
                    largest = max(largest, found.largest)
                    if found.mean > worstMean { worstMean = found.mean; worstFrame = index; signed = found.signed }
                }
                return String(format: "largest %d, worst mean %.2f at %d (r %+.1f g %+.1f b %+.1f)",
                              largest, worstMean, worstFrame, signed[0], signed[1], signed[2])
            }
            let all = Array(0..<Self.length)
            return "\(frames.count) frames; inside \(worst(all.filter { inside.contains($0) })), outside \(worst(all.filter { !inside.contains($0) }))"
        }
        let codecAlone = try await Self.throughProRes(inOrder, at: root.appending(path: "codec.mov"))
        print("TransitionsProbe: \(kind.rawValue): the compositor's frames through ProRes 4444 alone: \(against(codecAlone)); the export against them: "
              + String(format: "worst mean %.2f", zip(exportedFrames, codecAlone).map { Self.mean($0, $1) }.max() ?? -1))
        print("TransitionsProbe: \(kind.rawValue): placed \(placedSpans); outside largest \(outside); seek largest \(seekLargest); "
              + "export \(Int((exportedLength.seconds * 24).rounded())) frames long: \(against(exportedFrames)); "
              + "\(reused) render(s) reused: \(against(renderedFrames))")
        print("TransitionsProbe: \(kind.rawValue): steps \(steps.joined(separator: " | ")); "
              + String(format: "levels: first %.0f, last %.0f",
                       Double(inOrder[0].reduce(0) { $0 + Int($1) }) / Double(inOrder[0].count),
                       Double(inOrder[Self.length - 1].reduce(0) { $0 + Int($1) }) / Double(inOrder[Self.length - 1].count)))
    }
}
