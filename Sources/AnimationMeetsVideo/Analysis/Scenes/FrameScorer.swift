import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Decodes a video at very low resolution and measures how much the picture
/// changes from each frame to the next. The result is what scene detection
/// and later sensitivity changes work from.
enum FrameScorer {
    /// Frames are compared at this size; a hard cut is obvious even at a
    /// fraction of the resolution, and it keeps decoding fast.
    static let sampleWidth = 64
    static let sampleHeight = 36

    enum ScoringError: LocalizedError {
        case noVideoTrack
        /// `underlying` is what the reader reported, kept so the cause can be told apart.
        case readerFailed(String, underlying: (any Error)? = nil)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: "The file has no video track to analyze."
            case .readerFailed(let reason, _): "Couldn't read the video: \(reason)"
            }
        }
    }

    /// Scores every frame of the first video track. `progress` receives 0...1
    /// and may be called from a background thread. Cancelling the calling task
    /// stops reading and throws `CancellationError`. `readerShrinks` has the
    /// reader shrink the frames of every video, for tests to compare with.
    static func score(
        url: URL, readerShrinks: Bool = false, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> ChangeScoreTrack {
        let work = Task.detached(priority: .utility) {
            try await scoreFrames(url: url, readerShrinks: readerShrinks, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func scoreFrames(
        url: URL, readerShrinks: Bool, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> ChangeScoreTrack {
        let asset = MediaFile.asset(at: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ScoringError.noVideoTrack
        }
        let duration = try await asset.load(.duration).seconds
        let timescale = max(try await track.load(.naturalTimeScale), 600)
        // Where the track's edit list has no footage. The reader fills such a
        // stretch with a black sample of its own; it is not a frame of the
        // file, and the edit list, not how the sample looks, says so.
        let empty = EmptySegments(ranges: try await track.load(.segments).filter(\.isEmpty).map(\.timeMapping.target))
        let wholeFormat = readerShrinks ? nil : try await track.load(.formatDescriptions).first.flatMap(wholeFrameFormat)

        let handedOver = HandedOver(value: track)
        return try await SampleReading.run { isCancelled in
            let track = handedOver.value
            let reader = try AVAssetReader(asset: asset)
            let shrinkers = wholeFormat == nil ? [] : (0..<framesAtOnce).compactMap { _ in FrameShrinker() }
            let shrinksHere = shrinkers.count == framesAtOnce
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: shrinksHere ? [
                kCVPixelBufferPixelFormatTypeKey as String: wholeFormat ?? sampleFormat,
            ] : [
                kCVPixelBufferPixelFormatTypeKey as String: sampleFormat,
                kCVPixelBufferWidthKey as String: sampleWidth,
                kCVPixelBufferHeightKey as String: sampleHeight,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw ScoringError.readerFailed("unsupported video format") }
            reader.add(output)
            guard reader.startReading() else {
                throw ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }

            var times: [Int64] = []
            var scores: [UInt8] = []
            var skipScores: [UInt8] = []
            var longSkipScores: [UInt8] = []
            var threeBack: [UInt8] = []
            var beforePrevious: [UInt8] = []
            var previous: [UInt8] = []
            var current: [UInt8] = []
            var lastReported = -1.0
            var lastPresentation: CMTime?

            /// Scores the next frame, given in the order they are read.
            func take(_ luma: [UInt8], at presentation: CMTime) {
                let time = CMTimeConvertScale(
                    presentation,
                    timescale: timescale,
                    method: .roundHalfAwayFromZero
                )
                // A track keeps only frames inside the asset whose times
                // increase: a repeated or backwards time can't be placed.
                if time.value < 0 || (times.last.map { time.value <= $0 } ?? false) { return }
                current = luma

                // The first real frame after an empty stretch, at the start
                // or in the middle, begins again: no change is scored
                // across it.
                if empty.separates(lastPresentation, presentation) {
                    previous = []
                    beforePrevious = []
                    threeBack = []
                }
                lastPresentation = presentation
                scores.append(previous.isEmpty ? 0 : meanAbsoluteDifference(previous, current))
                skipScores.append(beforePrevious.isEmpty ? 0 : meanAbsoluteDifference(beforePrevious, current))
                longSkipScores.append(threeBack.isEmpty ? 0 : meanAbsoluteDifference(threeBack, current))
                times.append(time.value)
                threeBack = beforePrevious
                beforePrevious = previous
                swap(&previous, &current)

                if duration > 0 {
                    let fraction = min(time.seconds / duration, 1)
                    if fraction - lastReported >= 0.01 {
                        lastReported = fraction
                        progress(fraction)
                    }
                }
            }

            var waiting: [(pixels: CVPixelBuffer, presentation: CMTime)] = []
            /// Shrinks the whole frames waiting, all at once, and scores them.
            func takeWaiting() throws {
                guard !waiting.isEmpty else { return }
                for (index, frame) in waiting.enumerated() { shrinkers[index].source = frame.pixels }
                DispatchQueue.concurrentPerform(iterations: waiting.count) { shrinkers[$0].shrink() }
                for (index, frame) in waiting.enumerated() {
                    guard shrinkers[index].status == noErr else {
                        throw ScoringError.readerFailed("a frame couldn't be scaled (error \(shrinkers[index].status))")
                    }
                    take(shrinkers[index].luma, at: frame.presentation)
                }
                waiting.removeAll(keepingCapacity: true)
            }

            while let sample = output.copyNextSampleBuffer() {
                if isCancelled() {
                    reader.cancelReading()
                    throw CancellationError()
                }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                let presentation = CMSampleBufferGetPresentationTimeStamp(sample)
                // Not footage: neither a frame nor a baseline.
                if empty.contains(presentation) { continue }
                if shrinksHere {
                    waiting.append((pixels, presentation))
                    if waiting.count == framesAtOnce { try takeWaiting() }
                } else {
                    take(luma(of: pixels), at: presentation)
                }
            }
            try takeWaiting()

            if reader.status == .failed {
                throw ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }
            progress(1)
            return ChangeScoreTrack(
                timescale: timescale, times: times, scores: scores, skipScores: skipScores, longSkipScores: longSkipScores,
                emptySpans: empty.spans(timescale: timescale)
            )
        }
    }

    /// The pixel format of the small pictures compared.
    static let sampleFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    /// How many whole frames are shrunk at once. More gained nothing.
    private static let framesAtOnce = 8

    /// The format to take a video's frames in at their full size, to be
    /// shrunk by `FrameShrinker`s, or nil to have the reader shrink them.
    ///
    /// The reader shrinks one frame at a time, and waits for each: it read
    /// an episode at a sixth of the speed it decodes at
    /// (docs/code-review-notes.md, F199). The format must be the one the
    /// video decodes to, as another is converted on the way, which is slow
    /// and rounds the picture differently. ProRes and the like have none of
    /// these formats, and gain nothing.
    static func wholeFrameFormat(of description: CMFormatDescription) -> OSType? {
        switch CMFormatDescriptionGetMediaSubType(description) {
        case kCMVideoCodecType_H264:
            return kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, kCMVideoCodecType_VP9, kCMVideoCodecType_AV1:
            let bits = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
            return (bits ?? 8) > 8 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        default:
            return nil
        }
    }

    /// The luma plane without row padding.
    fileprivate static func luma(of buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
            return [UInt8](repeating: 0, count: width * height)
        }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height)
        for row in 0..<height {
            pixels.append(contentsOf: UnsafeRawBufferPointer(start: base + row * stride, count: width))
        }
        return pixels
    }

    static func meanAbsoluteDifference(_ a: [UInt8], _ b: [UInt8]) -> UInt8 {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var total = 0
        for i in 0..<a.count {
            total += abs(Int(a[i]) - Int(b[i]))
        }
        return UInt8(min((Double(total) / Double(a.count)).rounded(), 255))
    }
}

/// Shrinks whole frames to the size `FrameScorer` compares, as the asset
/// reader does: by the same transfer, to the same bytes. Each is used by one
/// thread at a time.
private final class FrameShrinker: @unchecked Sendable {
    /// The frame to shrink, let go of once it has been.
    var source: CVPixelBuffer?
    private(set) var luma: [UInt8] = []
    private(set) var status: OSStatus = noErr
    private let session: VTPixelTransferSession
    private let small: CVPixelBuffer

    init?() {
        var session: VTPixelTransferSession?
        var small: CVPixelBuffer?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
        CVPixelBufferCreate(
            nil, FrameScorer.sampleWidth, FrameScorer.sampleHeight, FrameScorer.sampleFormat,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &small
        )
        guard let session, let small else { return nil }
        self.session = session
        self.small = small
    }

    deinit { VTPixelTransferSessionInvalidate(session) }

    func shrink() {
        guard let source else { return }
        status = VTPixelTransferSessionTransferImage(session, from: source, to: small)
        if status == noErr { luma = FrameScorer.luma(of: small) }
        self.source = nil
    }
}

/// The stretches of a track's time (in the time of its samples) that its edit
/// list leaves empty.
struct EmptySegments: Sendable {
    var ranges: [CMTimeRange]

    /// Whether `time` is in an empty stretch (its end is the first moment of
    /// footage after it).
    func contains(_ time: CMTime) -> Bool {
        ranges.contains { CMTimeCompare(time, $0.start) >= 0 && CMTimeCompare(time, $0.end) < 0 }
    }

    /// Whether an empty stretch lies wholly between the previous frame and
    /// this one. With no previous frame, one that ends at or before this
    /// frame counts: the start of the footage.
    func separates(_ previous: CMTime?, _ time: CMTime) -> Bool {
        ranges.contains { range in
            CMTimeCompare(range.end, time) <= 0 && (previous.map { CMTimeCompare(range.start, $0) >= 0 } ?? true)
        }
    }

    func spans(timescale: Int32) -> [ChangeScoreTrack.EmptySpan] {
        ranges
            .map { range in
                ChangeScoreTrack.EmptySpan(
                    start: max(CMTimeConvertScale(range.start, timescale: timescale, method: .roundHalfAwayFromZero).value, 0),
                    end: CMTimeConvertScale(range.end, timescale: timescale, method: .roundHalfAwayFromZero).value
                )
            }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }
    }
}
