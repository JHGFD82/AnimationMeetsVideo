import AppKit
import AVFoundation
import CoreImage
import CoreMedia

/// A picture to show while a fast scrub's seek is behind (docs/rendering.md,
/// "Thumbnails while catching up"): where the timeline is one file drawn
/// plainly over the whole frame, the nearest picture of that file the
/// timeline's filmstrips keep in memory (`FrameThumbnails`), until the
/// player's frame arrives and replaces it.
@MainActor
enum ScrubStandIn {
    /// The stand-in for `time` of the timeline `videoComposition` draws, as
    /// a buffer the viewer shows; nil where the frame is anything but one
    /// file drawn plainly (an effect, a transition, a still, more than one
    /// picture, one not filling the frame), in an HDR timeline, or with no
    /// picture of the file kept.
    /// Only where `isWanted` takes the moment of the timeline the picture
    /// is of, in seconds, which may be well off `time`: a zoomed-out
    /// filmstrip has a picture every few seconds.
    static func picture(
        at time: CMTime, of videoComposition: AVVideoComposition, where isWanted: (Double) -> Bool = { _ in true }
    ) -> (buffer: CVPixelBuffer, seconds: Double)? {
        guard let place = plainFile(at: time, of: videoComposition),
              let kept = FrameThumbnails.nearestKept(url: place.url, time: place.fileTime)
        else { return nil }
        let seconds = moment(of: kept.time, near: time, at: place, in: videoComposition)
        guard isWanted(seconds), let cgImage = kept.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let buffer = buffer(of: cgImage, colorSpace: place.colorSpace)
        else { return nil }
        return (buffer, seconds)
    }

    /// When the timeline shows `fileTime` of the file it draws at `time`,
    /// going by how fast, and which way, the file plays there.
    private static func moment(
        of fileTime: CMTime, near time: CMTime, at place: (url: URL, fileTime: CMTime, colorSpace: ProjectColorSpace),
        in videoComposition: AVVideoComposition
    ) -> Double {
        let off = fileTime.seconds - place.fileTime.seconds
        for step in [0.05, -0.05] {
            let beside = CMTimeAdd(time, CMTime(seconds: step, preferredTimescale: 600))
            guard let there = plainFile(at: beside, of: videoComposition), there.url == place.url else { continue }
            let speed = (there.fileTime.seconds - place.fileTime.seconds) / step
            // Held still, the file shows one picture at every moment.
            return abs(speed) < 0.01 ? time.seconds : time.seconds + off / speed
        }
        return time.seconds + off
    }

    /// The file drawn at `time` and the time in it, when the frame is that
    /// file alone, drawn plainly and filling the frame, in an SDR timeline.
    static func plainFile(at time: CMTime, of videoComposition: AVVideoComposition) -> (url: URL, fileTime: CMTime, colorSpace: ProjectColorSpace)? {
        guard let instruction = videoComposition.instructions
            .compactMap({ $0 as? LayeredInstruction })
            .first(where: { $0.timeRange.containsTime(time) }),
            instruction.colorSpace == .rec709, instruction.clips.count == 1, let clip = instruction.clips.first,
            case .media(let media) = clip.content, media.still == nil, let size = media.opaqueSize
        else { return nil }
        let resolved = clip.stack.resolve(atRoot: time)
        guard resolved.steps.isEmpty, resolved.transition == nil else { return nil }
        // Fitted to the whole frame: a letterboxed or moved picture would
        // need the rest of the frame drawn too.
        let placed = CGRect(origin: .zero, size: size).applying(media.base)
        let frame = CGRect(origin: .zero, size: instruction.renderSize)
        guard abs(placed.minX - frame.minX) < 1, abs(placed.minY - frame.minY) < 1,
              abs(placed.width - frame.width) < 1, abs(placed.height - frame.height) < 1
        else { return nil }
        let source = clip.stack.sourceTime(atLocal: clip.stack.localTime(atRoot: time))
        return (media.url, CMTimeAdd(media.fold?.nearest(source) ?? source, media.alignmentOffset), instruction.colorSpace)
    }

    /// `image` in a buffer the viewer shows, tagged as the timeline's. It
    /// is drawn in the space those tags are read as, CoreMedia's Rec. 709,
    /// which is the one the pictures come in too. CoreGraphics' own has
    /// another curve, and drew them lighter than the frames they stand in
    /// for (F239 in docs/code-review-notes.md).
    private static func buffer(of image: CGImage, colorSpace: ProjectColorSpace) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made) == kCVReturnSuccess,
              let buffer = made
        else { return nil }
        colorSpace.attach(to: buffer)
        guard let space = CIImage(cvPixelBuffer: buffer).colorSpace ?? colorSpace.cgColorSpace else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }
}
