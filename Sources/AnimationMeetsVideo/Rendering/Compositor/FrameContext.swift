import CoreImage
import CoreVideo
import Foundation
import os

/// Draws frames with Core Image, with room to draw a heavy one whole.
///
/// A context left to itself takes little memory, and a frame that needs
/// more is drawn in tiles, each working out again all that it reads. A
/// look gathering from far away reads most of the frame, so a 4K frame of
/// Glow, Light Rays and Surface Blur took 1.3 s in place of 0.16 (F194 in
/// docs/code-review-notes.md). Given more it rarely tiles; but a frame a
/// single pass of which doesn't fit in what it was given isn't drawn at
/// all, so that one is drawn again by a context left to itself.
///
/// Only a frame said to fit (`fits`) is drawn so; 6K and larger are left
/// as they were. Drawn whole, a blur of an 8K frame wants a texture larger than Metal makes, and Metal ends
/// the app's process rather than fail. In tiles it doesn't.
///
/// Values are drawn as they are: no color management, which the
/// compositor does itself.
final class FrameContext: Sendable {
    /// The memory a context may take for one render, in megabytes: an
    /// eighth of the Mac's, from 1 GB, which a 4K frame's passes fit in,
    /// to 4, past which frames were hardly faster.
    static func megabytes(ofMemory memory: UInt64) -> Int {
        Int((memory / 8 / 1_048_576).clamped(between: 1024, and: 4096))
    }

    /// Whether the frame being drawn fits in a texture whole with all a
    /// blur reads around it (`LayeredInstruction.fitsTexture`), set around
    /// building its picture and drawing it.
    @TaskLocal static var fits = false
    /// The longest side of a Metal texture.
    static let largestTexture = 16_384.0
    /// The farthest a look's blur reads past its picture, both sides
    /// together, in the timeline's pixels: three times the largest radius
    /// any has, 1,000, on each.
    static let longestReach = 6_000.0

    private let roomy: CIContext
    private let plain = OSAllocatedUnfairLock<CIContext?>(initialState: nil)

    /// `megabytes` is for tests; the Mac's own otherwise.
    init(megabytes: Int = FrameContext.megabytes(ofMemory: ProcessInfo.processInfo.physicalMemory)) {
        roomy = Self.context([CIContextOption(rawValue: "kCIContextMemoryLimit"): megabytes])
    }

    private static func context(_ more: [CIContextOption: Any] = [:]) -> CIContext {
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
        ].merging(more) { $1 }
        return MetalDevice.shared.map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }

    private struct DoesNotFit: Error {}

    /// Draws the part of `image` from the origin that fills `buffer`, the
    /// top in its first row, and returns once it is finished.
    func draw(_ image: CIImage, into buffer: CVPixelBuffer) throws {
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        func draw(with context: CIContext) throws {
            let destination = CIRenderDestination(pixelBuffer: buffer)
            destination.colorSpace = nil
            destination.isFlipped = true
            _ = try context.startTask(toRender: image, from: bounds, to: destination, at: .zero).waitUntilCompleted()
        }
        do {
            guard Self.fits else { throw DoesNotFit() }
            try draw(with: roomy)
        } catch {
            let plain = plain.withLock { made in
                if let made { return made }
                let new = Self.context()
                made = new
                return new
            }
            try draw(with: plain)
        }
    }
}

extension LayeredInstruction {
    /// Whether every picture of the frame drawn `outputSize` big, those of
    /// the timelines nested in it too, fits in a texture with its margins
    /// and what the widest blur reads past them: a 5K frame does with the
    /// usual margins, a 6K one doesn't.
    func fitsTexture(outputSize: CGSize) -> Bool {
        func longest(_ clips: [DrawClip]) -> CGFloat {
            clips.map { clip in
                var groups = clip.inputs.values.compactMap { if case .group(let group) = $0 { group } else { nil } }
                if case .group(let group) = clip.content { groups.append(group) }
                return groups.map { max($0.frameSize.width, $0.frameSize.height, longest($0.children)) }.max() ?? 0
            }.max() ?? 0
        }
        let frame = max(renderSize.width, renderSize.height)
        guard frame > 0 else { return false }
        let scale = max(outputSize.width, outputSize.height) / frame
        let side = max(frame, longest(clips)) * (1 + 2 * canvasMargin)
        return Double((side + FrameContext.longestReach) * scale) <= FrameContext.largestTexture
    }
}
