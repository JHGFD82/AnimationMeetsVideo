import CoreMedia
import SwiftUI

/// Faint lines down through the areas, one on every frame, once the
/// timeline is zoomed in far enough for frames to be told apart. They fade
/// in over `fadeIn` points a frame rather than appearing at once, so a
/// zoom never flips the track area from bare to ruled, and whole seconds
/// are a little stronger, to keep one's place among the frames.
///
/// A beat that falls between two frames can't be cut on exactly: a cut
/// goes on a frame. For each such beat a faint wash in the beat's colour
/// runs from the beat to the frame it goes on (the project's
/// `BeatFraming`, which snapping follows too), and that frame's line is
/// drawn in the beat's colour, so it shows which way, and how far, a cut
/// lined up on the beat would sit. Like the beat lines, the grid starts
/// under the ruler and is drawn under them.
///
/// See docs/timeline.md, "Frame grid".
struct FrameGridOverlay: View {
    let frameRate: Double
    let markers: [BeatMarker]
    let framing: BeatFraming
    let viewport: TimelineViewport
    let rulerHeight: CGFloat
    let height: CGFloat

    /// Points a frame over which the grid fades in: none below, all of it
    /// above.
    nonisolated static let fadeIn: ClosedRange<CGFloat> = 6...16

    /// How much of the grid shows, 0 to 1, at a zoom.
    nonisolated static func strength(pixelsPerFrame: CGFloat) -> CGFloat {
        let span = fadeIn.upperBound - fadeIn.lowerBound
        return ((pixelsPerFrame - fadeIn.lowerBound) / span).clamped(between: 0, and: 1)
    }

    /// The frame a beat goes on, in seconds; nil when the beat is on a
    /// frame already (`BeatFraming.onFrame`).
    nonisolated static func frame(ofBeatAt seconds: Double, frameSeconds: Double, framing: BeatFraming) -> Double? {
        guard frameSeconds > 0 else { return nil }
        let frames = seconds / frameSeconds
        guard abs(frames - frames.rounded()) > BeatFraming.onFrame else { return nil }
        return framing.wholeFrame(frames) * frameSeconds
    }

    var body: some View {
        let frameSeconds = Timeline.frameDuration(for: frameRate).seconds
        let strength = Self.strength(pixelsPerFrame: viewport.pixelsPerSecond * CGFloat(frameSeconds))
        if strength > 0, frameSeconds > 0 {
            Canvas { context, _ in
                drawFrames(context: context, frameSeconds: frameSeconds, strength: strength)
                drawBeatGaps(context: context, frameSeconds: frameSeconds, strength: strength)
            }
            .frame(width: viewport.width, height: height)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func drawFrames(context: GraphicsContext, frameSeconds: Double, strength: CGFloat) {
        let visible = viewport.visibleSeconds
        let first = max(0, Int((visible.lowerBound / frameSeconds).rounded(.down)))
        let last = Int((min(visible.upperBound, viewport.contentSeconds) / frameSeconds).rounded(.up))
        guard last >= first else { return }
        // Counted in nominal frames, like the ruler's timecode.
        let framesPerSecond = max(1, Int(frameRate.rounded()))
        var frames = Path(), seconds = Path()
        for frame in first...last {
            let x = viewport.x(atSeconds: Double(frame) * frameSeconds)
            if frame % framesPerSecond == 0 {
                seconds.move(to: CGPoint(x: x, y: rulerHeight))
                seconds.addLine(to: CGPoint(x: x, y: height))
            } else {
                frames.move(to: CGPoint(x: x, y: rulerHeight))
                frames.addLine(to: CGPoint(x: x, y: height))
            }
        }
        context.stroke(frames, with: .color(Design.textPrimary.opacity(0.05 * strength)), lineWidth: 1)
        context.stroke(seconds, with: .color(Design.textPrimary.opacity(0.11 * strength)), lineWidth: 1)
    }

    private func drawBeatGaps(context: GraphicsContext, frameSeconds: Double, strength: CGFloat) {
        guard !markers.isEmpty else { return }
        let visible = viewport.visibleSeconds
        // Only the beats drawn at this zoom, so a wash never hangs off a
        // beat that isn't shown.
        let drawn = BeatMarkerOverlay.drawnMarkers(markers, pixelsPerSecond: viewport.pixelsPerSecond)
        let first = drawn.lowerBound(of: visible.lowerBound - frameSeconds) { $0.time.seconds }
        let last = drawn.lowerBound(of: visible.upperBound + frameSeconds) { $0.time.seconds }
        var washes = Path(), targets = Path()
        for marker in drawn[first..<max(first, last)] {
            let beat = marker.time.seconds
            guard let frame = Self.frame(ofBeatAt: beat, frameSeconds: frameSeconds, framing: framing) else { continue }
            let beatX = viewport.x(atSeconds: beat)
            let frameX = viewport.x(atSeconds: frame)
            washes.addRect(CGRect(x: min(beatX, frameX), y: rulerHeight, width: abs(beatX - frameX), height: height - rulerHeight))
            targets.move(to: CGPoint(x: frameX, y: rulerHeight))
            targets.addLine(to: CGPoint(x: frameX, y: height))
        }
        context.fill(washes, with: .color(Design.beat.opacity(0.09 * strength)))
        context.stroke(targets, with: .color(Design.beat.opacity(0.28 * strength)), lineWidth: 1)
    }
}
