import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import os
import Testing
import VideoToolbox
@testable import AnimationMeetsVideo

/// Which step makes a frame or a tone come out otherwise on one Mac than on
/// another: the decoder, its conversion to RGB, or Core Image.
///
///     DECODER_PROBE=1 swift test --filter DecoderProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DECODER_PROBE"] != nil))
struct DecoderProbe {
    static let formats: [(name: String, type: OSType)] = [
        ("native", 0), ("half RGBA", kCVPixelFormatType_64RGBAHalf), ("8-bit BGRA", kCVPixelFormatType_32BGRA),
    ]

    private static func at(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: 24) }

    private static func name(_ type: OSType) -> String {
        var letters = ""
        for shift in [24, 16, 8, 0] {
            let code = UInt8((type >> OSType(shift)) & 0xff)
            letters += code >= 32 && code < 127 ? String(UnicodeScalar(code)) : ""
        }
        return "\(letters) \(type)"
    }

    /// Every byte of `buffer`'s pixels, without the padding of its rows.
    private static func bytes(_ buffer: CVPixelBuffer) -> [[UInt8]] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        func rows(_ base: UnsafeMutableRawPointer?, _ height: Int, _ stride: Int, _ used: Int) -> [UInt8] {
            guard let base else { return [] }
            return (0..<height).flatMap { y in [UInt8](UnsafeRawBufferPointer(start: base + y * stride, count: min(used, stride))) }
        }
        let planes = CVPixelBufferGetPlaneCount(buffer)
        guard planes > 0 else {
            let width = CVPixelBufferGetWidth(buffer), size = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA ? 4 : 8
            return [rows(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetHeight(buffer), CVPixelBufferGetBytesPerRow(buffer), width * size)]
        }
        return (0..<planes).map { plane in
            rows(CVPixelBufferGetBaseAddressOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane),
                 CVPixelBufferGetBytesPerRowOfPlane(buffer, plane), CVPixelBufferGetWidthOfPlane(buffer, plane) * (plane == 0 ? 1 : 2))
        }
    }

    private struct Read {
        var format = ""
        var planes: [[[UInt8]]] = []
        var rgb: [[UInt8]] = []
        var times: [Double] = []
        var attachments = ""
    }

    private static func read(_ url: URL, _ type: OSType, from start: Int, count: Int) async throws -> Read {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any]? = type == 0
            ? [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]]
            : [kCVPixelBufferPixelFormatTypeKey as String: type]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = CMTimeRange(start: at(start), duration: at(count))
        #expect(reader.startReading())
        var read = Read()
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                read.format = name(CVPixelBufferGetPixelFormatType(buffer))
                read.times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds * 24)
                read.planes.append(bytes(buffer))
                if type != 0 { read.rgb.append(try ViewerAgainstExportProbe.rgb(buffer)) }
                if read.attachments.isEmpty {
                    read.attachments = [kCVImageBufferYCbCrMatrixKey, kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferChromaLocationTopFieldKey]
                        .map { "\(CVBufferCopyAttachment(buffer, $0, nil).map { "\($0)" } ?? "-")" }.joined(separator: "/")
                }
            }
        }
        return read
    }

    private static func largest(_ a: [UInt8], _ b: [UInt8]) -> Int {
        a.count == b.count ? zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 : -1
    }

    private static func differing(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) } }

    /// The two movies the transitions' test cuts, a frame read alone
    /// against the same read in order, and the reads in order against each
    /// other.
    @Test(arguments: ["outlines", "disc"])
    func aFrameReadAloneAgainstTheSameInOrder(_ movie: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-decoder-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movies = try await TransitionsProbe.movies(in: root)
        let url = movie == "outlines" ? movies.outlines : movies.disc

        // Which frames start afresh, in the order they are stored.
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset), raw = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(raw)
        #expect(reader.startReading())
        var stored: [String] = []
        try await OffPool.run {
            while let sample = raw.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                let marks = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first ?? [:]
                let isSync = !(marks[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
                stored.append("\(Int((CMSampleBufferGetPresentationTimeStamp(sample).seconds * 24).rounded()))\(isSync ? "*" : "")")
            }
        }
        print("DecoderProbe: \(movie) stored \(stored.joined(separator: " "))")

        for format in Self.formats {
            let whole = try await Self.read(url, format.type, from: 0, count: 72)
            let again = try await Self.read(url, format.type, from: 0, count: 72)
            let later = try await Self.read(url, format.type, from: 24, count: 24)
            print("DecoderProbe: \(movie) \(format.name): \(whole.format), \(whole.planes.count) frames, \(whole.attachments)")
            func line(_ what: String, _ frame: Int, _ a: [[UInt8]], _ b: [[UInt8]]) {
                let found = zip(a, b).map { "largest \(Self.largest($0, $1)) in \(Self.differing($0, $1))" }.joined(separator: ", ")
                print("DecoderProbe: \(movie) \(format.name) \(what) \(frame): \(found)")
            }
            guard whole.planes.count == 72, again.planes.count == 72, later.planes.count == 24 else { continue }
            for frame in [0, 24, 28, 40, 60] { line("again", frame, whole.planes[frame], again.planes[frame]) }
            for frame in [24, 25, 28, 31, 40, 47] { line("from 24", frame, whole.planes[frame], later.planes[frame - 24]) }
            for frame in [24, 28, 31, 32, 43, 44, 48, 52, 60] {
                let alone = try await Self.read(url, format.type, from: frame, count: 1)
                guard let first = alone.planes.first else { print("DecoderProbe: \(movie) \(format.name) \(frame) none"); continue }
                line("alone (at \(alone.times.first ?? -1), of \(alone.planes.count))", frame, whole.planes[frame], first)
                line("alone against from 24", frame, frame < 48 ? later.planes[frame - 24] : first, first)
            }
        }
    }

    /// Levels along the ramp at each step, at 12 bits: the made one drawn
    /// at 99% by the compositor's context, the decoder's own format, its
    /// conversion to half floats, and that drawn.
    @Test func whereTheRampLosesLevels() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-ramp-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "ramp.mov"), width = PrecisionProbe.width, height = PrecisionProbe.height
        try await PrecisionProbe.writeRamp(to: url)
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](), kCVPixelBufferMetalCompatibilityKey as String: true] as CFDictionary
        func buffer() throws -> CVPixelBuffer {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, attributes, &made)
            return try #require(made)
        }
        func drawn(_ source: CVPixelBuffer, _ options: [CIContextOption: Any]?, at opacity: Double) throws -> [Int] {
            let image = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()])
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
                .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)))
            let target = try buffer()
            guard let options else {
                try FrameContext().draw(image, into: target)
                return try PrecisionProbe.row(target)
            }
            CIContext(options: options.merging([.workingColorSpace: NSNull(), .outputColorSpace: NSNull()]) { $1 })
                .render(image, to: target, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
            return try PrecisionProbe.row(target)
        }
        let made = try buffer()
        CVPixelBufferLockBaseAddress(made, [])
        let base = try #require(CVPixelBufferGetBaseAddress(made)), stride = CVPixelBufferGetBytesPerRow(made)
        for y in 0..<height {
            let p = (base + y * stride).assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
                let value = Float16(PrecisionProbe.low + (PrecisionProbe.high - PrecisionProbe.low) * Double(x) / Double(width - 1))
                p[4 * x] = value; p[4 * x + 1] = value; p[4 * x + 2] = value; p[4 * x + 3] = 1
            }
        }
        CVPixelBufferUnlockBaseAddress(made, [])
        func say(_ what: String, _ row: [Int]) { print("DecoderProbe: ramp \(what): \(PrecisionProbe.describe(row))") }
        say("made", try PrecisionProbe.row(made))
        say("made, drawn", try drawn(made, nil, at: 1))
        say("made, drawn at 99%", try drawn(made, nil, at: 0.99))
        say("made, drawn at 99% in full floats", try drawn(made, [.workingFormat: CIFormat.RGBAf], at: 0.99))
        say("made, drawn at 99% in software", try drawn(made, [.useSoftwareRenderer: true], at: 0.99))

        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        for type in [kCVPixelFormatType_4444AYpCbCr16, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_64RGBAHalf, kCVPixelFormatType_64ARGB] {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: type])
            reader.add(output)
            #expect(reader.startReading())
            guard let sample = try await OffPool.run({ output.copyNextSampleBuffer() }), let decoded = CMSampleBufferGetImageBuffer(sample) else {
                print("DecoderProbe: ramp \(Self.name(type)): none")
                continue
            }
            CVPixelBufferLockBaseAddress(decoded, .readOnly)
            let y = height / 2
            switch type {
            case kCVPixelFormatType_64RGBAHalf:
                say("decoded to half floats", try PrecisionProbe.row(decoded))
            case kCVPixelFormatType_4444AYpCbCr16, kCVPixelFormatType_64ARGB:
                // Alpha, luma or red, Cb or green, Cr or blue: 16 bits each.
                let p = (try #require(CVPixelBufferGetBaseAddress(decoded)) + y * CVPixelBufferGetBytesPerRow(decoded)).assumingMemoryBound(to: UInt16.self)
                let isBig = type == kCVPixelFormatType_64ARGB
                let raw = (0..<width).map { x in isBig ? Int(UInt16(bigEndian: p[x * 4 + 2])) : Int(p[x * 4 + 1]) }
                let scaled = raw.map { isBig ? Int((Double($0) / 65535 * 4095).rounded()) : Int((Double($0 - 4096) / 56064 * 4095).rounded()) }
                say("decoded to \(Self.name(type)), \(Set(raw).count) values", scaled)
            default:
                let p = (try #require(CVPixelBufferGetBaseAddressOfPlane(decoded, 0)) + y * CVPixelBufferGetBytesPerRowOfPlane(decoded, 0)).assumingMemoryBound(to: UInt16.self)
                say("decoded to \(Self.name(type))", (0..<width).map { Int((Double((Int(p[$0]) >> 6) - 64) / 876 * 4095).rounded()) })
            }
            CVPixelBufferUnlockBaseAddress(decoded, .readOnly)
            if type == kCVPixelFormatType_64RGBAHalf {
                say("decoded to half floats, drawn at 99%", try drawn(decoded, nil, at: 0.99))
            }
            reader.cancelReading()
        }
        print("DecoderProbe: Metal device \(MetalDevice.shared?.name ?? "none"), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    private static func hardware(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        var value = [UInt8](repeating: 0, count: max(size, 1))
        sysctlbyname(name, &value, &size, nil, 0)
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Which Mac it is, and which codecs its hardware decodes.
    @Test func whichMac() {
        let codecs = [("H.264", kCMVideoCodecType_H264), ("HEVC", kCMVideoCodecType_HEVC), ("ProRes 4444", kCMVideoCodecType_AppleProRes4444)]
            .map { "\($0.0) \(VTIsHardwareDecodeSupported($0.1))" }.joined(separator: ", ")
        print("DecoderProbe: \(Self.hardware("machdep.cpu.brand_string")), \(Self.hardware("hw.model")), decoded in hardware: \(codecs)")
    }

    /// A frame of a whole build drawn alone against the same in order, from
    /// movies whose frames build on each other (H.264) and movies whose
    /// frames stand alone (ProRes).
    @Test(arguments: [AVVideoCodecType.h264, .proRes4444], ["none", "matteWipe", "push", "cube", "glitch", "feedback", "slitScan", "flowSmear"])
    @MainActor func aBuildDrawnAloneAgainstTheSameInOrder(_ codec: AVVideoCodecType, _ kind: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-builds-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project: EditingProject, looked: [Int], length: Int
        if ["feedback", "slitScan", "flowSmear"].contains(kind) {
            project = try MomentsProbe.project(kind, movie: try await MomentsProbe.movie(in: root, codec: codec))
            (looked, length) = ([0, 3, 6, 9], 10)
        } else {
            let (outlines, disc) = try await TransitionsProbe.movies(in: root, codec: codec)
            project = try TransitionsProbe.project(TransitionKind(rawValue: kind), outlines: outlines, disc: disc)
            (looked, length) = ([0, 4, 7, 8, 12, 19, 20, 24, 27, 28, 40, 44, 47], TransitionsProbe.length)
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let inOrder = try await MomentsProbe.drawn(composed, from: 0, count: length)
        let again = try await MomentsProbe.drawn(composed, from: 0, count: length)
        try #require(inOrder.count == length && again.count == length)
        var found: [String] = []
        for frame in looked {
            let alone = try #require(try await MomentsProbe.drawn(composed, from: frame, count: 1).first)
            let difference = MomentsProbe.difference(alone, inOrder[frame])
            found.append(String(format: "%d: %d (mean %.3f)", frame, difference.largest, difference.mean))
        }
        let twice = zip(inOrder, again).map { MomentsProbe.difference($0, $1).largest }.max() ?? -1
        print("DecoderProbe: \(codec.rawValue) \(kind): in order twice \(twice); alone \(found.joined(separator: ", "))")
    }

    /// The pillarboxed movie's middle row at each step: the source decoded,
    /// the compositor's frame and the export, in 8 bits.
    @Test @MainActor func thePillarboxedMoviesRow() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-pillarbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let test = GeometryProbe.cases[4], source = root.appending(path: "source.mov"), exported = root.appending(path: "export.mov")
        try await GeometryProbe.writeMovie(test, to: source)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = test.timeline
        let media = MediaClip(name: "source", kind: .video, url: source, duration: CMTime(value: 6, timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        _ = try #require(project.importClip(media, intoTimeline: t).map { $0 })
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let instructions = composed.videoComposition?.instructions.compactMap { $0 as? LayeredInstruction } ?? []
        print("DecoderProbe: pillarbox instructions \(instructions.map { "passes \($0.passthroughTrackID), draws \($0.clips.count)" })")
        func say(_ what: String, _ rgb: [UInt8], width: Int) {
            func sum(_ x: Int, _ y: Int) -> Int {
                let at = (y * width + x) * 3
                return Int(rgb[at]) + Int(rgb[at + 1]) + Int(rgb[at + 2])
            }
            for y in [2, 90, 177] {
                let row = (0..<width).map { (x: Int) -> Int in sum(x, y) }
                let lit = row.indices.filter { row[$0] > 60 }
                print("DecoderProbe: pillarbox \(what), row \(y): over 60 from \(lit.first ?? -1) to \(lit.last ?? -1); "
                      + "0–44 \(row.prefix(45)); last 45 \(row.suffix(45))")
            }
            var speckles: [String] = []
            for y in 0..<180 where width == 320 {
                for x in 0..<width where (x < 39 || x > 280) && sum(x, y) > 60 { speckles.append("\(x),\(y)") }
            }
            print("DecoderProbe: pillarbox \(what): \(speckles.count) lit in the bars, first \(speckles.prefix(12))")
        }
        say("source", try #require(try await TransitionsProbe.decoded(source).first), width: 240)
        say("compositor", try #require(try await MomentsProbe.drawn(composed, from: 0, count: 1).first), width: 320)
        for _ in 0..<2 { say("export", try #require(try await TransitionsProbe.decoded(exported).first), width: 320) }
    }
}

/// What AVFoundation hands a custom compositor for one frame, before
/// anything of the app's: the same frame read in order and read alone.
///
///     DECODER_PROBE=1 swift test --filter SourceFrameProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DECODER_PROBE"] != nil))
struct SourceFrameProbe {
    struct Seen: Sendable {
        var frame: Int
        var mean: SIMD3<Double>
        var tags: String
        var format: OSType
    }

    /// The frame a compositor was handed, handed on as it is.
    class Recorder: NSObject, AVVideoCompositing, @unchecked Sendable {
        static let seen = OSAllocatedUnfairLock<[Seen]>(initialState: [])
        class var format: OSType { kCVPixelFormatType_64RGBAHalf }
        var sourcePixelBufferAttributes: [String: any Sendable]? { [kCVPixelBufferPixelFormatTypeKey as String: [Self.format]] }
        var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { [kCVPixelBufferPixelFormatTypeKey as String: [Self.format]] }
        var supportsWideColorSourceFrames: Bool { Self.format == kCVPixelFormatType_64RGBAHalf }
        var supportsHDRSourceFrames: Bool { Self.format == kCVPixelFormatType_64RGBAHalf }
        func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
        func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
            guard let id = request.sourceTrackIDs.first?.int32Value, let buffer = request.sourceFrame(byTrackID: id) else {
                request.finish(with: CocoaError(.fileReadUnknown))
                return
            }
            let seen = Seen(
                frame: Int((request.compositionTime.seconds * 24).rounded()), mean: SourceFrameProbe.mean(buffer),
                tags: SourceFrameProbe.tags(buffer), format: CVPixelBufferGetPixelFormatType(buffer)
            )
            Self.seen.withLock { $0.append(seen) }
            request.finish(withComposedVideoFrame: buffer)
        }
    }

    final class Recorder8Bit: Recorder, @unchecked Sendable {
        override class var format: OSType { kCVPixelFormatType_32BGRA }
    }

    static func tags(_ buffer: CVPixelBuffer) -> String {
        [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey]
            .map { (CVBufferCopyAttachment(buffer, $0, nil) as? String) ?? "-" }.joined(separator: "/")
    }

    /// Red, green and blue averaged over the frame, in 8-bit levels.
    static func mean(_ buffer: CVPixelBuffer) -> SIMD3<Double> {
        guard let rgb = try? ViewerAgainstExportProbe.rgb(buffer), !rgb.isEmpty else { return .zero }
        var sum = SIMD3<Double>.zero
        for index in stride(from: 0, to: rgb.count, by: 3) { sum += SIMD3(Double(rgb[index]), Double(rgb[index + 1]), Double(rgb[index + 2])) }
        return sum / Double(rgb.count / 3)
    }

    static func text(_ mean: SIMD3<Double>) -> String { String(format: "%.2f %.2f %.2f", mean.x, mean.y, mean.z) }

    @Test(arguments: ["H.264, untagged", "ProRes, untagged", "ProRes, Rec. 709"])
    @MainActor func theFrameHandedOver(_ kind: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-handed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let count = 10
        var movie = root.appending(path: "movie.mov")
        try await ReviewFixtures.writeMovie(
            to: movie, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: count,
            codec: kind.hasPrefix("H.264") ? .h264 : .proRes4444
        )
        if kind.hasSuffix("709") {
            let tagged = root.appending(path: "tagged.mov")
            _ = try await TransitionsProbe.throughProRes(try await TransitionsProbe.decoded(movie), at: tagged, tagged709: true)
            movie = tagged
        }
        let asset = AVURLAsset(url: movie)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let length = CMTime(value: CMTimeValue(count), timescale: 24)
        let composition = AVMutableComposition()
        let laid = try #require(composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1))
        try laid.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: .zero)
        let straight = try await TransitionsProbe.decoded(movie)
        func average(_ rgb: [UInt8]) -> SIMD3<Double> {
            var sum = SIMD3<Double>.zero
            for index in stride(from: 0, to: rgb.count, by: 3) { sum += SIMD3(Double(rgb[index]), Double(rgb[index + 1]), Double(rgb[index + 2])) }
            return sum / Double(max(rgb.count / 3, 1))
        }
        print("SourceFrameProbe: \(kind): the file read: \(straight.prefix(5).map { Self.text(average($0)) }.joined(separator: " | "))")

        for (name, recorder, format) in [
            ("half floats", Recorder.self as Recorder.Type, kCVPixelFormatType_64RGBAHalf), ("8 bits", Recorder8Bit.self, kCVPixelFormatType_32BGRA),
        ] {
            for named in [true, false] {
                let tags = ProjectColorSpace.rec709.tags
                let video = AVMutableVideoComposition()
                video.customVideoCompositorClass = recorder
                video.frameDuration = CMTime(value: 1, timescale: 24)
                video.renderSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
                if named {
                    video.colorPrimaries = tags.primaries as String
                    video.colorTransferFunction = tags.transfer as String
                    video.colorYCbCrMatrix = tags.matrix as String
                }
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: .zero, duration: length)
                instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: laid)]
                video.instructions = [instruction]
                func read(from start: Int, _ frames: Int) async throws -> [Seen] {
                    Recorder.seen.withLock { $0 = [] }
                    let reader = try AVAssetReader(asset: composition)
                    let output = AVAssetReaderVideoCompositionOutput(
                        videoTracks: [laid], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: format]
                    )
                    output.videoComposition = video
                    reader.add(output)
                    reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(start), timescale: 24), duration: CMTime(value: CMTimeValue(frames), timescale: 24))
                    #expect(reader.startReading())
                    try await OffPool.run { while output.copyNextSampleBuffer() != nil {} }
                    return Recorder.seen.withLock { $0 }.sorted { $0.frame < $1.frame }
                }
                func say(_ what: String, _ seen: [Seen]) {
                    print("SourceFrameProbe: \(kind), \(name), colors \(named ? "named" : "not named"), \(what): "
                          + seen.map { "\($0.frame): \(Self.text($0.mean))" }.joined(separator: " | ") + " tagged \(Set(seen.map(\.tags)))")
                }
                say("in order", try await read(from: 0, 5))
                say("from 3", try await read(from: 3, 2))
                say("alone", try await read(from: 4, 1))
            }
        }
    }

    /// Hands on a copy of the frame it was handed, tagged as the timeline,
    /// as the app's compositor tags what it draws.
    final class Tagger: NSObject, AVVideoCompositing, @unchecked Sendable {
        static let space = OSAllocatedUnfairLock<ProjectColorSpace>(initialState: .rec709)
        static let seen = OSAllocatedUnfairLock<[(Int, [Float], [Float], String)]>(initialState: [])
        var sourcePixelBufferAttributes: [String: any Sendable]? { [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_64RGBAHalf]] }
        var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
            [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_64RGBAHalf]]
        }
        var supportsWideColorSourceFrames: Bool { true }
        var supportsHDRSourceFrames: Bool { true }
        func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
        func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
            guard let id = request.sourceTrackIDs.first?.int32Value, let source = request.sourceFrame(byTrackID: id),
                  let made = request.renderContext.newPixelBuffer(), let found = try? ColorConversionProbe.read(source)
            else {
                request.finish(with: CocoaError(.fileReadUnknown))
                return
            }
            Self.seen.withLock { $0.append((Int((request.compositionTime.seconds * 24).rounded()), found.white, found.color, found.tags)) }
            CVPixelBufferLockBaseAddress(source, .readOnly)
            CVPixelBufferLockBaseAddress(made, [])
            if let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(made) {
                let row = min(CVPixelBufferGetBytesPerRow(source), CVPixelBufferGetBytesPerRow(made))
                for y in 0..<min(CVPixelBufferGetHeight(source), CVPixelBufferGetHeight(made)) {
                    memcpy(to + y * CVPixelBufferGetBytesPerRow(made), from + y * CVPixelBufferGetBytesPerRow(source), row)
                }
            }
            CVPixelBufferUnlockBaseAddress(made, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
            Self.space.withLock { $0 }.attach(to: made)
            request.finish(withComposedVideoFrame: made)
        }
    }

    /// `format` said to be in `space`'s primaries and transfer, its matrix
    /// and everything else as it was.
    static func redescribed(_ format: CMFormatDescription, as space: ProjectColorSpace) -> CMFormatDescription? {
        var extensions = (CMFormatDescriptionGetExtensions(format) as? [CFString: Any]) ?? [:]
        extensions[kCMFormatDescriptionExtension_ColorPrimaries] = space.tags.primaries
        extensions[kCMFormatDescriptionExtension_TransferFunction] = space.tags.transfer
        let size = CMVideoFormatDescriptionGetDimensions(format)
        var made: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: CMFormatDescriptionGetMediaSubType(format), width: size.width, height: size.height,
            extensions: extensions as CFDictionary, formatDescriptionOut: &made
        )
        return made
    }

    /// Ways for every frame to be handed over as it was decoded and an
    /// export still be tagged as its timeline: the colors named (as the app
    /// does), not named, and named with the track said to be in them.
    @Test(arguments: [
        (ColorConversionProbe.Tags.rec601, ProjectColorSpace.rec709), (.rec2020PQ, .rec709), (.rec709, .rec2020PQ), (.rec709, .rec709),
    ])
    func theWaysAround(_ tags: ColorConversionProbe.Tags, _ space: ProjectColorSpace) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-ways-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let hdr = tags == .rec2020PQ, movie = root.appending(path: "movie.mov")
        let color: [Float] = hdr ? [0.55, 0.45, 0.3] : [0.9, 0.45, 0.1]
        try await ColorConversionProbe.writeMovie(to: movie, tags: tags, white: hdr ? [0.58, 0.58, 0.58] : [1, 1, 1], color: color)
        let asset = AVURLAsset(url: movie)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let formats = try await track.load(.formatDescriptions)
        let length = CMTime(value: 12, timescale: 24), side = ColorConversionProbe.side
        func show(_ v: [Float]) -> String { v.map { String(format: "%.3f", $0) }.joined(separator: " ") }
        Tagger.space.withLock { $0 = space }

        for way in ["named", "not named", "redescribed"] {
            let composition = AVMutableComposition()
            let laid = try #require(composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1))
            try laid.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: .zero)
            if way == "redescribed" {
                for format in formats {
                    guard let said = Self.redescribed(format, as: space) else { continue }
                    laid.replaceFormatDescription(format, with: said)
                }
            }
            let video = AVMutableVideoComposition()
            video.customVideoCompositorClass = Tagger.self
            video.frameDuration = CMTime(value: 1, timescale: 24)
            video.renderSize = CGSize(width: side, height: side)
            if way != "not named" {
                video.colorPrimaries = space.tags.primaries as String
                video.colorTransferFunction = space.tags.transfer as String
                video.colorYCbCrMatrix = space.tags.matrix as String
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: length)
            instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: laid)]
            video.instructions = [instruction]
            let name = "SourceFrameProbe: \(tags) in \(space), \(way)"
            func read(_ what: String, from start: Int, _ frames: Int) async throws {
                Tagger.seen.withLock { $0 = [] }
                let reader = try AVAssetReader(asset: composition)
                let output = AVAssetReaderVideoCompositionOutput(
                    videoTracks: [laid], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
                )
                output.videoComposition = video
                reader.add(output)
                reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(start), timescale: 24), duration: CMTime(value: CMTimeValue(frames), timescale: 24))
                #expect(reader.startReading())
                let read = try await OffPool.run {
                    var read: [String] = []
                    while let sample = output.copyNextSampleBuffer() {
                        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                        let values = try ColorConversionProbe.read(buffer)
                        read.append("\(show(values.color)) \(values.tags)")
                    }
                    return read
                }
                let handed = Tagger.seen.withLock { $0 }.map { "\($0.0): \(show($0.1)), \(show($0.2)) \($0.3)" }
                print("\(name), \(what): stored \(show(color)); handed \(handed.joined(separator: " | ")); read \(read.joined(separator: " | "))")
            }
            try await read("in order", from: 0, 3)
            try await read("alone", from: 4, 1)

            let file = root.appending(path: "\(way).mov")
            let session = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleProRes4444LPCM))
            session.videoComposition = video
            try await session.export(to: file, as: .mov)
            let exported = AVURLAsset(url: file)
            let written = try #require(try await exported.loadTracks(withMediaType: .video).first)
            let format = try #require(try await written.load(.formatDescriptions).first)
            let said = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction].map {
                (CMFormatDescriptionGetExtension(format, extensionKey: $0) as? String) ?? "-"
            }
            let reader = try AVAssetReader(asset: exported)
            let output = AVAssetReaderTrackOutput(track: written, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
            reader.add(output)
            #expect(reader.startReading())
            let values = try await OffPool.run {
                var values: [String] = []
                while let sample = output.copyNextSampleBuffer() {
                    if let buffer = CMSampleBufferGetImageBuffer(sample) { values.append(show(try ColorConversionProbe.read(buffer).color)) }
                }
                return values
            }
            print("\(name), export: tagged \(said), \(values.count) frames: \(values.prefix(4).joined(separator: " | "))")
        }
    }
}
