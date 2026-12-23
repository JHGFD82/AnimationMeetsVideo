import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// About how much memory drawing a frame takes, worked out before it is
/// drawn. Frame sizes, layers, looks and their passes are each bounded,
/// but not together: a project at several limits at once could take more
/// than the Mac has (F125 in docs/code-review-notes.md). Such a frame is
/// drawn smaller in the viewer (`ComposedTimeline.videoComposition(scaledBy:)`),
/// and an export of it is refused before it starts.
///
/// It is counted in pictures the size of the canvas (the frame with its
/// margins, in half floats): one for the frame, a quarter for each clip,
/// one more for a clip with a repeated look, which is drawn on a picture
/// kept in memory (`PackageLookRenderer`); then the passes drawn at once,
/// either the longest look's, or three quarters of those of each clip's
/// last look, which are drawn together, and no more than `mostInFlight`.
/// What an adjustment holds counts once as any clip, and `shareAgain` of
/// that each further time the adjustment draws it, for what it covers.
/// Fitted to `LimitsProbe`'s peaks on one Mac (M2 Max, 64 GB): for large
/// frames mostly within a third, at worst twice too high; higher still
/// for small ones, which no limit is near.
enum FrameMemory {
    /// More than this and an export is refused: all the Mac's memory, as
    /// much as could be drawn without swapping to disk throughout.
    static var exportLimit: Double { memory }
    /// The Mac's memory, in bytes; a test may set another.
    @TaskLocal static var memory = Double(ProcessInfo.processInfo.physicalMemory)
    /// More than this and the viewer draws smaller: half of it, since the
    /// rest of the app and other apps run beside it, but never under 6 GB,
    /// which a few heavy looks at 4K come to.
    static var viewerLimit: Double { max(6 * 1_073_741_824, memory / 2) }
    /// More than this and an export draws one frame at a time, not two.
    static var sharedLimit: Double { memory / 4 }
    /// What the passes drawn at once come to at most: however large the
    /// frame or many the looks, Core Image draws in tiles past this.
    private static let mostInFlight = 12 * 1_073_741_824.0

    /// How much of a clip's memory drawing it again for the same frame
    /// takes: its looks' pictures go as the next are drawn. Measured with
    /// stacked adjustments stopping at one layer, and at different ones.
    private static let shareAgain = 0.125

    private struct Load {
        /// Bytes held for as long as the frame is drawn.
        var held = 0.0
        /// Bytes of the longest look's passes.
        var longest = 0.0
        /// Bytes of the passes of every clip's last look.
        var last = 0.0

        static func += (sum: inout Load, other: Load) {
            sum.held += other.held
            sum.longest = max(sum.longest, other.longest)
            sum.last += other.last
        }
    }

    /// The bytes a frame of `instruction` at `time` takes drawn at `scale`.
    static func estimate(_ instruction: LayeredInstruction, at time: CMTime, scale: Double = 1) -> Double {
        let margin = instruction.canvasMargin
        let load = load(of: instruction.clips, frame: instruction.renderSize, at: time, scale: scale, margin: margin, overNothing: false)
        return canvas(instruction.renderSize, scale: scale, margin: margin) + load.held
            + min(max(load.longest, load.last * 0.75), mostInFlight)
    }

    /// The most a frame of `videoComposition` takes drawn at `scale`,
    /// looking at the start, middle and end of each stretch, as keyframes
    /// can change a look's passes; only those that meet `range`, if given.
    static func most(of videoComposition: AVVideoComposition, scale: Double = 1, in range: CMTimeRange? = nil) -> Double {
        var most = 0.0
        for case let stretch as LayeredInstruction in videoComposition.instructions {
            if let range, stretch.timeRange.intersection(range).duration <= .zero { continue }
            for part in [0, 0.5, 0.999] {
                let time = CMTimeAdd(stretch.timeRange.start, CMTimeMultiplyByFloat64(stretch.timeRange.duration, multiplier: part))
                most = max(most, estimate(stretch, at: time, scale: scale))
            }
        }
        return most
    }

    /// The largest scale of 1, ½, ¼… at which every frame of
    /// `videoComposition` fits in `limit`; the smallest tried when none
    /// does.
    static func scale(fitting videoComposition: AVVideoComposition, in limit: Double = viewerLimit) -> Double {
        var scale = 1.0
        while scale > 1.0 / 64, most(of: videoComposition, scale: scale) > limit { scale /= 2 }
        return scale
    }

    /// Throws when a frame of `composed` (in `range`, if given) takes more
    /// than `exportLimit`.
    static func check(_ composed: ComposedTimeline, in range: CMTimeRange? = nil) throws {
        guard let videoComposition = composed.videoComposition, most(of: videoComposition, in: range) > exportLimit else { return }
        throw CompositionError.framesTooLarge
    }

    private static func canvas(_ frame: CGSize, scale: Double, margin: Double) -> Double {
        let side = 1 + 2 * margin
        return Double(frame.width) * Double(frame.height) * scale * scale * side * side * 8
    }

    /// What a pattern's layers hold besides their instances, for effects
    /// that work on the instances together: a picture of the bounds for
    /// each, with the room they may read round them, and one of the
    /// instance that an effect with a place in the frame is drawn in.
    private static func patternPictures(of clips: [DrawClip], frame: CGSize, at time: CMTime, scale: Double, margin: Double) -> Double {
        clips.reduce(0) { sum, clip in
            let steps = clip.stack.resolve(atRoot: time).steps
            let whole = canvas(frame, scale: scale, margin: margin)
            switch clip.content {
            case .adjustment(let adjustment):
                return sum + whole * Double(steps.count + 2) + patternPictures(of: adjustment.reached, frame: frame, at: time, scale: scale, margin: margin)
            case .masked(let masked):
                return sum + whole * 3 + patternPictures(of: masked.clips + masked.mask + masked.under, frame: frame, at: time, scale: scale, margin: margin)
            case .media, .graphic, .group:
                return sum + (steps.instancingStep.map { whole * Double(steps.count - $0 + 1) } ?? 0)
            }
        }
    }

    private static func load(of clips: [DrawClip], frame: CGSize, at time: CMTime, scale: Double, margin: Double, overNothing: Bool, again: Bool = false) -> Load {
        let picture = canvas(frame, scale: scale, margin: margin)
        let bounds = CGRect(x: 0, y: 0, width: frame.width * scale, height: frame.height * scale)
        let room = bounds.insetBy(dx: -bounds.width * margin, dy: -bounds.height * margin)
        var sum = Load()
        var overNothing = overNothing
        // Bottom first, as they are drawn.
        for clip in clips.reversed() {
            defer { overNothing = false }
            if case .masked(let masked) = clip.content {
                // Mixed as it is drawn; the mask, cutting several layers,
                // is counted for each.
                for part in masked.drawn(overNothing: overNothing) {
                    sum += Self.load(
                        of: part.clips, frame: frame, at: time, scale: scale, margin: margin, overNothing: part.overNothing, again: again
                    )
                }
                continue
            }
            // A clip blurred by its motion, or with trails, is drawn once
            // for each moment.
            var moments = Double(clip.stack.shutter.motionBlur?.clamped.samples ?? 1)
            if case .media(let media) = clip.content { moments += Double(media.trails.count) }
            let resolved = clip.stack.resolve(atRoot: time)
            let passes = resolved.steps.compactMap { step -> Double? in
                guard case .look(let look) = step, let package = look.kind.definition.package, package.repeats != nil else { return nil }
                return Double(PackageLookRenderer.passes(of: package, look, frame: bounds, canvas: room, scale: scale))
            }
            var load = Load(held: picture * 0.25 * moments)
            if let last = passes.last {
                load.held += picture * moments
                load.longest = picture * (passes.max() ?? 0)
                load.last = picture * last * moments
            }
            sum += load
            if case .group(let group) = clip.content {
                var inside = Self.load(
                    of: group.children, frame: group.frameSize, at: time, scale: scale, margin: margin,
                    overNothing: !group.passThrough, again: again
                )
                // All of the group is drawn again for each moment.
                inside.held *= moments
                inside.last *= moments
                if group.pattern != nil {
                    // Each layer's instances are filled into, and drawn as,
                    // a picture of the clip's bounds.
                    inside.held += canvas(frame, scale: scale, margin: 0) * 2.5 * Double(group.children.count) * moments
                    inside.held += patternPictures(of: group.children, frame: frame, at: time, scale: scale, margin: margin) * moments
                }
                sum += inside
            }
            if case .adjustment(let adjustment) = clip.content {
                // One that does nothing draws what it reaches once, as it is.
                let drawn = resolved.steps.isEmpty && resolved.transition == nil
                    ? [(clips: adjustment.reached, overNothing: overNothing)] : adjustment.drawn(overNothing: overNothing)
                for (index, part) in drawn.enumerated() {
                    var held = Self.load(
                        of: part.clips, frame: frame, at: time, scale: scale, margin: margin,
                        overNothing: part.overNothing, again: again || index > 0
                    )
                    // The share is of the first drawing, so it is taken
                    // once however deep in others' this one is.
                    if index > 0, !again {
                        held.held *= shareAgain
                        held.last *= shareAgain
                    }
                    sum += held
                }
            }
            for case .group(let group) in clip.inputs.values {
                sum += Self.load(of: group.children, frame: group.frameSize, at: time, scale: scale, margin: margin, overNothing: true, again: again)
            }
        }
        return sum
    }
}
