import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// A pattern's art and cell at one frame, measured for its designer: the
/// tile's outline, Fit Cell to Art, Check and snapping.
struct PatternMeasure: Sendable {
    var time: CMTime
    /// Its cell as drawn there, sized to the art where it follows it.
    var pattern: ResolvedPattern
    var art: [ArtOutline]
    var cutLayers: Set<UUID>
    var frameSize: CGSize
    /// The layers whose colors are the same in every instance.
    var plainLayers: Set<UUID> = []
    /// Whether frames of footage had to be looked at for it.
    var readsFootage = false

    /// The cell's Center in the frame's pixels.
    var center: CGPoint { CGPoint(x: frameSize.width / 2 + pattern.center.x, y: frameSize.height / 2 + pattern.center.y) }

    /// The corners of the art to fit a cell to, from the middle of the frame:
    /// of all its layers, or as `ArtOutline.sizing` says.
    func points(countingAll: Bool) -> [CGPoint] {
        ArtOutline.sizing(art, cutLayers: countingAll ? [] : cutLayers).map { CGPoint(x: $0.x - frameSize.width / 2, y: $0.y - frameSize.height / 2) }
    }

    /// The art of the layers that overhang the cell, or of the others, as
    /// one shape measured from the Center.
    func shape(cut: Bool) -> CGPath {
        var move = CGAffineTransform(translationX: -center.x, y: -center.y)
        let paths = art.filter { cutLayers.contains($0.layerID) == cut }.compactMap { $0.path.copy(using: &move) }
        return paths.dropFirst().reduce(paths.first ?? CGMutablePath()) { $0.union($1, using: .winding) }
    }

    /// The shape one instance fills, in the frame's pixels.
    var tile: CGPath {
        var move = CGAffineTransform(translationX: center.x, y: center.y)
        let tile = pattern.geometry.tile(art: shape(cut: false))
        return tile.copy(using: &move) ?? tile
    }
}

/// Measures a pattern's art off the render path, through the compositor's
/// own drawing (`Drawing.artOutlines`), so that what is fitted and checked
/// is what is drawn.
struct PatternMeasuring {
    private let composed: ComposedTimeline
    private let pattern: PatternSetup
    private let cutLayers: Set<UUID>
    private let plainLayers: Set<UUID>
    private let frameSize: CGSize
    private let duration: CMTime

    /// Nil for a timeline that isn't a pattern or has nothing on it. Its
    /// footage is read from `copies`, the ProRes copies, where they hold it.
    init?(_ timelineID: UUID, in project: EditingProject, copies: ViewerCopyIndex?) async throws {
        guard let timeline = project.timeline(id: timelineID), let pattern = timeline.pattern, timeline.hasContent,
              timeline.layers.contains(where: { layer in layer.kind == .video && layer.clips.contains { layer.plays($0) } })
        else { return nil }
        composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timelineID, forPreview: true, viewerCopies: copies)
        self.pattern = pattern
        cutLayers = timeline.cutLayers
        plainLayers = timeline.plainLayers
        frameSize = timeline.frameSize
        duration = timeline.duration
    }

    /// The pattern at `time`, off the main thread.
    func measure(at time: CMTime) async throws -> PatternMeasure? {
        let time = CMTimeMaximum(.zero, CMTimeMinimum(time, CMTimeSubtract(duration, CMTime(value: 1, timescale: 600))))
        guard let instruction = composed.videoComposition?.instructions.lazy.compactMap({ $0 as? LayeredInstruction }).first(where: { $0.timeRange.containsTime(time) })
        else { return PatternMeasure(time: time, pattern: pattern.resolved(at: time), art: [], cutLayers: cutLayers, frameSize: frameSize) }
        let job = HandedOver(value: instruction)
        let first = await Task.detached(priority: .utility) { outlines(job.value, at: time, frames: [:]) }.value
        var art = first.art
        if first.needsFrames {
            let frames = try await decoded(at: time)
            try Task.checkCancellation()
            art = await Task.detached(priority: .utility) { outlines(job.value, at: time, frames: frames.value).art }.value
        }
        var resolved = pattern.resolved(at: time)
        resolved.cell = resolved.followed(art, cutLayers: cutLayers)
        return PatternMeasure(
            time: time, pattern: resolved, art: art, cutLayers: cutLayers, frameSize: frameSize, plainLayers: plainLayers, readsFootage: first.needsFrames
        )
    }

    /// The art's outlines from what is known of it, and whether some of it
    /// is footage whose frame has to be looked at.
    private func outlines(
        _ instruction: LayeredInstruction, at time: CMTime, frames: [CMPersistentTrackID: CVPixelBuffer]
    ) -> (art: [ArtOutline], needsFrames: Bool) {
        var isMissing = false
        let drawing = Drawing(
            time: time, frameTime: time, scale: CGSize(width: 1, height: 1), canvasMargin: 1, options: nil, isPlaying: false, flows: nil, pictures: nil,
            mattes: instruction.mattes
        ) { track in
            if frames[track] == nil { isMissing = true }
            return frames[track]
        }
        let art = autoreleasepool { drawing.artOutlines(instruction.clips, frame: frameSize) }
        return (art, isMissing && frames.isEmpty)
    }

    /// The footage's frames at `time`, as the compositor is given them.
    private func decoded(at time: CMTime) async throws -> HandedOver<[CMPersistentTrackID: CVPixelBuffer]> {
        guard composed.hasPictures else { return HandedOver(value: [:]) }
        let capture = SourceCapture()
        capture.arm(at: time)
        let capturing = composed.capturing(into: capture)
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = capturing.videoComposition(scaledBy: min(1, 64 / max(frameSize.height, 1)))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        _ = try await generator.image(at: time)
        return HandedOver(value: capture.recorded?.frames ?? [:])
    }
}
