import CoreMedia
import SwiftUI

/// How the effects panel's lanes and the graph editors show where a clip
/// ends: its own frames between two brackets on the ruler, and the first
/// frame after it, the next clip's, shaded. The playhead and keyframes can
/// be put on that frame, the clip's end, so a move that goes on into the
/// next clip can be timed to it (docs/effects.md, "Keyframes in the panel").
enum ClipSpanMarks {
    /// The next clip's frame is drawn its true width, but no narrower, so
    /// it still shows beside a long clip.
    static let leastFrameWidth: CGFloat = 10

    static let shade = Color.white.opacity(0.13)
    static let edge = Design.textSecondary
    /// Over what plays only under a transition joining the clip to the one
    /// beside it, in the transitions' tone.
    static let underTransition = Design.accent.opacity(0.16)
    /// Over what is outside the clip, where nothing plays.
    static let outside = Color.black.opacity(0.32)

    /// Dims what of `area` is outside the clip, which is from `start` to
    /// `end` across.
    static func drawOutside(in context: inout GraphicsContext, from start: CGFloat, to end: CGFloat, area: CGRect) {
        let left = start.clamped(between: area.minX, and: area.maxX), right = end.clamped(between: area.minX, and: area.maxX)
        for (from, to) in [(area.minX, left), (right, area.maxX)] where to > from {
            context.fill(Path(CGRect(x: from, y: area.minY, width: to - from, height: area.height)), with: .color(outside))
        }
    }

    /// The brackets round the clip's frames, facing in, from `start` to
    /// `end` across, with a line between them.
    static func drawBrackets(in context: inout GraphicsContext, from start: CGFloat, to end: CGFloat, height: CGFloat) {
        guard end > start else { return }
        let foot = min(5, (end - start) / 2)
        context.fill(Path(CGRect(x: start, y: 0, width: end - start, height: 1)), with: .color(edge.opacity(0.45)))
        for (x, inward) in [(start, CGFloat(1)), (end, -1)] {
            var path = Path()
            path.addRect(CGRect(x: min(x, x + inward * 2), y: 0, width: 2, height: height))
            path.addRect(CGRect(x: min(x, x + inward * foot), y: 0, width: foot, height: 2))
            path.addRect(CGRect(x: min(x, x + inward * foot), y: height - 2, width: foot, height: 2))
            context.fill(path, with: .color(edge))
        }
    }

    /// What of `height` down, from `minY`, plays only under transitions.
    static func drawUnderTransitions(in context: inout GraphicsContext, _ parts: [ClosedRange<CGFloat>], minY: CGFloat, height: CGFloat) {
        for part in parts {
            context.fill(
                Path(CGRect(x: part.lowerBound, y: minY, width: part.upperBound - part.lowerBound, height: height)), with: .color(underTransition)
            )
        }
    }

    /// The next clip's frame, from `x` across, `width` wide (negative to
    /// the left, in the graph of a clip played backwards).
    static func drawNextFrame(in context: inout GraphicsContext, x: CGFloat, width: CGFloat, minY: CGFloat, height: CGFloat) {
        context.fill(Path(CGRect(x: min(x, x + width), y: minY, width: abs(width), height: height)), with: .color(shade))
    }
}

/// The next clip's frame down the effects panel's lanes, and what the clip
/// plays only under transitions, in the lanes' own coordinates, inside a
/// `LaneWindow`: under the rows, so a keyframe there is drawn over the
/// shade.
struct NextFrameShade: View {
    let geometry: ClipLaneGeometry

    var body: some View {
        Rectangle()
            .fill(ClipSpanMarks.shade)
            .frame(width: geometry.nextFrameWidth)
            .overlay(alignment: .leading) { Rectangle().fill(ClipSpanMarks.edge).frame(width: 1) }
            .padding(.leading, geometry.width)
            .frame(width: geometry.laneWidth, alignment: .leading)
            .background(alignment: .leading) {
                ForEach(geometry.underTransitions, id: \.lowerBound) { part in
                    Rectangle().fill(ClipSpanMarks.underTransition)
                        .frame(width: part.upperBound - part.lowerBound)
                        .offset(x: part.lowerBound)
                }
            }
            .decorative()
    }
}

extension ParameterTimeAxis {
    /// The frame after the clip, in the parameter's time: from the clip's
    /// end to a frame on, which is earlier for a clip played backwards.
    /// Nil for a layer's parameter.
    var nextFrame: (edge: Double, far: Double)? {
        clip.map { clip in
            (clip.sourceTime(atTimelineTime: clip.endOffset).seconds,
             clip.sourceTime(atTimelineTime: CMTimeAdd(clip.endOffset, frameDuration)).seconds)
        }
    }

    /// The times its graph can show: its span with a little room past each
    /// end, and the whole of the frame after the clip.
    var shownSpan: ClosedRange<Double> {
        let padded = KeyframeGraphLayout.padded(span)
        guard let far = nextFrame?.far else { return padded }
        return min(padded.lowerBound, far)...max(padded.upperBound, far)
    }
}

extension KeyframeGraphLayout {
    /// Where the parts of the clip that play only under transitions are
    /// across.
    func underTransitions(_ axis: ParameterTimeAxis) -> [ClosedRange<CGFloat>] {
        axis.underTransitions.map { part in
            let a = x(part.lowerBound), b = x(part.upperBound)
            return min(a, b)...max(a, b)
        }
    }

    /// Where the frame after a clip is across: its edge at the clip's end,
    /// and its width, negative when it lies to the left.
    func nextFrame(_ frame: (edge: Double, far: Double), isReversed: Bool) -> (x: CGFloat, width: CGFloat) {
        let edge = x(frame.edge)
        let width = max(abs(x(frame.far) - edge), ClipSpanMarks.leastFrameWidth)
        return (edge, isReversed ? -width : width)
    }
}
