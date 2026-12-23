import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Animated GIF, PNG, WebP and HEICS files, which play as videos: a movie
/// holding each of their frames, as long as the file says, is made once and
/// opened in the file's place (see docs/graphic-layers.md, "Animated
/// pictures"). Read in place instead, a late frame of a 1080p GIF took over
/// a second, since each is drawn over those before it.
enum AnimatedPicture {
    /// The most pixels a file's frames may hold together. ProRes 4444 takes
    /// up to about 0.7 bytes for each, so its movie is 2 GB at most: a
    /// minute of 1080p at 24 fps.
    static let mostPixels = 3_000_000_000.0

    /// The longest side of a frame ProRes 4444 is written at.
    static let maximumSide = 8192

    /// A delay is written in 1/60000 s, which holds a GIF's hundredths and
    /// the usual frame rates exactly.
    static let timescale: CMTimeScale = 60_000

    /// How long the movie shows the last frame again after the animation's
    /// end. A clip that loops or plays backwards reads single moments of
    /// it, and an export's reader gave nothing for a moment late in a
    /// track's last sample, leaving the frame before it shown: now that
    /// sample is this one, which no clip reads. The
    /// animation's own length is `Frames.duration`, never the movie's.
    static let tail = CMTime(value: 1, timescale: 5)

    /// How long a frame is shown when the file gives none, or 10 ms or
    /// less, as browsers take it. Read from ImageIO's unclamped delay: the
    /// other does this for a GIF, but makes every delay under 50 ms in an
    /// animated PNG 50 ms, so one at 24 fps played at 20.
    static let usualDelay = 0.1
    static let shortestDelay = 0.0101

    /// What a file says of its frames.
    struct Frames: Equatable, Sendable {
        var width: Int
        var height: Int
        /// How long each is shown, in seconds.
        var delays: [Double]

        var pixels: Double { Double(width) * Double(height) * Double(delays.count) }

        var duration: CMTime { stamps[stamps.count - 1] }
        var frameRate: Double { Double(delays.count) / duration.seconds }

        /// When each starts, and at the end, when the last stops. Each is
        /// rounded from the whole sum, so rounding never adds up.
        var stamps: [CMTime] {
            var stamps = [CMTime.zero], total = 0.0
            for delay in delays {
                total += delay
                let next = CMTime(value: CMTimeValue((total * Double(timescale)).rounded()), timescale: timescale)
                stamps.append(max(next, CMTimeAdd(stamps[stamps.count - 1], CMTime(value: 1, timescale: timescale))))
            }
            return stamps
        }
    }

    /// The kinds of file whose pictures are frames of an animation. Several
    /// pictures in another, as a TIFF's pages, are not.
    private static let kinds: [(type: UTType, properties: String, delay: String)] = [
        (.gif, kCGImagePropertyGIFDictionary as String, kCGImagePropertyGIFUnclampedDelayTime as String),
        (.png, kCGImagePropertyPNGDictionary as String, kCGImagePropertyAPNGUnclampedDelayTime as String),
        (.webP, kCGImagePropertyWebPDictionary as String, kCGImagePropertyWebPUnclampedDelayTime as String),
        (UTType("public.heics") ?? .heic, kCGImagePropertyHEICSDictionary as String, kCGImagePropertyHEICSUnclampedDelayTime as String),
    ]

    /// Whether the file is an animated picture: of a kind that holds
    /// frames, with more than one. Looked into once for each state of the
    /// file.
    static func isAnimated(_ url: URL) -> Bool {
        guard MediaImporter.isImage(url), let state = FileStamp.cacheDigest(for: url) else { return false }
        if let known = known.withLock({ $0[state] }) { return known }
        let animated = source(of: url).map { CGImageSourceGetCount($0.source) > 1 } ?? false
        known.withLock { $0[state] = animated }
        return animated
    }

    private static let known = Mutex<[String: Bool]>([:])

    /// What the file says of its frames; nil when it isn't an animated
    /// picture.
    static func frames(of url: URL) -> Frames? {
        guard let (source, kind) = source(of: url) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1,
              let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = first[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { return nil }
        let delays = (0..<count).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let own = properties?[kinds[kind].properties] as? [String: Any]
            let delay = own?[kinds[kind].delay] as? Double ?? 0
            return delay.isFinite && delay >= shortestDelay ? delay : usualDelay
        }
        return Frames(width: width, height: height, delays: delays)
    }

    /// The names `typeName` gives.
    static let typeNames = Set(kinds.compactMap { $0.type.preferredFilenameExtension?.uppercased() })

    /// The type the file holds, for its codec's name.
    static func typeName(of url: URL) -> String? {
        source(of: url).flatMap { kinds[$0.kind].type.preferredFilenameExtension?.uppercased() }
    }

    private static func source(of url: URL) -> (source: CGImageSource, kind: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              let kind = kinds.firstIndex(where: { type.conforms(to: $0.type) })
        else { return nil }
        return (source, kind)
    }

    /// Throws when the file is too large to be made into a movie.
    static func refuseTooLarge(_ frames: Frames) throws {
        guard max(frames.width, frames.height) <= maximumSide else {
            throw MediaImportError.animationTooLarge(
                "Its frames are \(frames.width)\u{00D7}\(frames.height), and an animated picture can be \(maximumSide) pixels on its long side at most."
            )
        }
        guard frames.pixels <= mostPixels else {
            let seconds = Int(mostPixels / (1920 * 1080) / 24)
            throw MediaImportError.animationTooLarge(
                "It has \(frames.delays.count) frames of \(frames.width)\u{00D7}\(frames.height), more than an animated picture can have (about \(seconds) seconds at 1920\u{00D7}1080 and 24 fps). Convert it to a movie first."
            )
        }
    }

    /// Writes the file's frames to a ProRes 4444 movie at `destination`.
    /// ProRes 4444 for every file: HEVC keeps color at half the
    /// resolution, which smeared the edges of flat color drawings, by up
    /// to all of a channel's range, where ProRes was at most 2 of 255 off.
    ///
    /// The frames are converted to Rec. 709, as a still is, and kept with
    /// straight alpha, as other apps write ProRes 4444.
    static func write(_ url: URL, to destination: URL, progress: (Double) -> Void = { _ in }) throws {
        guard let frames = frames(of: url), let (source, _) = source(of: url) else { throw MediaImportError.unreadableImage }
        try refuseTooLarge(frames)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444,
            AVVideoWidthKey: frames.width,
            AVVideoHeightKey: frames.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = timescale
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
            kCVPixelBufferWidthKey as String: frames.width,
            kCVPixelBufferHeightKey as String: frames.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaImportError.unreadableImage }
        writer.startSession(atSourceTime: .zero)
        var finished = false
        defer { if !finished { writer.cancelWriting() } }

        let context = MetalDevice.shared.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
            ?? CIContext(options: [.cacheIntermediates: false])
        guard let space = ProjectColorSpace.rec709.cgColorSpace else { throw MediaImportError.unreadableImage }
        let bounds = CGRect(x: 0, y: 0, width: frames.width, height: frames.height)
        let stamps = frames.stamps
        // The last frame twice (`tail`).
        for index in Array(frames.delays.indices) + [frames.delays.count] {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool,
                      let image = CGImageSourceCreateImageAtIndex(source, min(index, frames.delays.count - 1), [kCGImageSourceShouldCache: false] as CFDictionary)
                else { throw writer.error ?? MediaImportError.unreadableImage }
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                guard let buffer = made else { throw writer.error ?? MediaImportError.unreadableImage }
                // Over transparency, for a frame smaller than the first.
                let picture = CIImage(cgImage: image).composited(over: CIImage(color: .clear).cropped(to: bounds))
                // Encoded, then made straight: a color space given to
                // `render` is applied as if the color were premultiplied.
                guard let encoded = picture.matchedFromWorkingSpace(to: space) else { throw MediaImportError.unreadableImage }
                context.render(encoded.unpremultiplyingAlpha(), to: buffer, bounds: bounds, colorSpace: nil)
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? MediaImportError.unreadableImage }
                    usleep(500)
                }
                guard adaptor.append(buffer, withPresentationTime: stamps[index]) else {
                    throw writer.error ?? MediaImportError.unreadableImage
                }
            }
            progress(Double(index + 1) / Double(frames.delays.count + 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTimeAdd(frames.duration, tail))
        finished = true
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw writer.error ?? MediaImportError.unreadableImage }
    }
}
