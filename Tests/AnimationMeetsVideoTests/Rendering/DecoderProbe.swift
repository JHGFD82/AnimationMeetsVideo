import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Testing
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
}
