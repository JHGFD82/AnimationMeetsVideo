import CoreGraphics
import CoreMedia
import Foundation

/// The Trace tool as plain logic (see docs/mask-designer.md, "Tracing an
/// outline"): which mask a trace goes to, and the project with it there.
/// Finding the line is `InkTrace`'s, and the canvas's part `TraceOverlay`'s.
enum TraceTool {
    /// How far from the line a drag may be, in the frame's pixels.
    static let reaches: ClosedRange<Double> = 6...80
    static let defaultReach = 24.0

    /// How far a click moves onto a line, in points of the screen, so
    /// zooming in places it as finely as it looks: none leaves every point
    /// where it is clicked.
    static let snaps: ClosedRange<Double> = 0...20
    static let defaultSnap = 4.0

    static func held(_ reach: Double) -> Double {
        guard reach.isFinite else { return defaultReach }
        return reach.rounded().clamped(between: reaches.lowerBound, and: reaches.upperBound)
    }

    static func larger(than reach: Double) -> Double { held(max(reach + 1, reach * 1.25)) }
    static func smaller(than reach: Double) -> Double { held(min(reach - 1, reach / 1.25)) }

    /// Where a trace goes: a mask, in a project that has it.
    struct Aim {
        var project: EditingProject
        var target: PenTarget
        var located: PathHandles.Located
        /// The middle of the frame, which a path's points are measured from.
        var center: CGPoint
        /// The mask is new: what to select once it is kept.
        var made: (layerID: UUID, clipID: UUID, effectID: UUID)?
        /// The marquee whose place it takes, kept for a marquee drawn again.
        var replaced: Effect?

        /// A place in the frame as the viewer shows it, in the picture that
        /// reaches the mask; nil under a Transform that scales it to nothing.
        func toPicture(_ point: CGPoint) -> CGPoint? {
            located.toMask(point).map { CGPoint(x: $0.x + center.x, y: $0.y + center.y) }
        }

        /// A place in that picture, in the frame as the viewer shows it.
        func toFrame(_ point: CGPoint) -> CGPoint {
            located.maskToFrame(CGPoint(x: point.x - center.x, y: point.y - center.y))
        }

        /// The mask's own path at the playhead, in the picture.
        var outline: FreePath? {
            guard located.path.encloses else { return nil }
            return TraceTool.moved(located.placement.placing(located.path), by: CGVector(dx: center.x, dy: center.y))
        }
    }

    /// `aim`'s project with `outline`, in the picture's pixels, as the
    /// mask's shape at the playhead. Where the shape is keyframed that is a
    /// hold keyframe: a new drawing is a new outline, not a blend, until it
    /// is told to blend (`EditingProject.setShape`); its points are matched to
    /// the drawing's before for that.
    /// `earlier` is when the drawing it was carried from is, which keeps
    /// the shape it had by a keyframe of its own.
    static func project(of aim: Aim, tracing outline: FreePath, from earlier: CMTime? = nil, timelineID: UUID) -> EditingProject {
        var project = aim.project
        let drawn = moved(outline, by: CGVector(dx: -aim.center.x, dy: -aim.center.y))
        let path = aim.located.placement.unplacing(drawn) ?? drawn
        let time = aim.located.sourceTime
        project.editEffect(aim.target.effectID, ofClip: aim.target.clipID, in: timelineID) { effect in
            effect.changeControl(.path) { control in
                control.enabled = true
                if let earlier, earlier != time {
                    control.number.setAnimated(true, at: earlier)
                    // Between keyframes, what showed there stays from there.
                    if control.number.keyframe(at: earlier) == nil { control.number.toggleKeyframe(at: earlier) }
                    hold(&control, at: earlier)
                }
                control.redrawPath(path, at: time)
                // What was drawn before stays until this one.
                if let before = control.number.keyframes.last(where: { $0.time < time })?.time { hold(&control, at: before) }
                hold(&control, at: time)
            }
        }
        return project
    }

    static func hold(_ control: inout EffectControl, at time: CMTime) {
        if control.number.keyframe(at: time)?.hold == false { control.number.toggleHold(at: time) }
    }

    static func moved(_ path: FreePath, by offset: CGVector) -> FreePath {
        func tenth(_ v: CGFloat) -> CGFloat { (v * 10).rounded() / 10 }
        return FreePath(
            vertices: path.vertices.map {
                FreePath.Vertex(CGPoint(x: tenth($0.point.x + offset.dx), y: tenth($0.point.y + offset.dy)), in: $0.inTangent, out: $0.outTangent)
            },
            closed: path.closed
        )
    }

    // MARK: Outlines

    /// `path` as points close enough together to follow it by.
    static func points(along path: FreePath) -> [CGPoint] {
        guard !path.isEmpty else { return [] }
        return (0..<path.segmentCount).flatMap { index -> [CGPoint] in
            if path.isStraight(index) { return [path.vertices[index].point] }
            return (0..<12).map { path.point(onSegment: index, at: Double($0) / 12) }
        }
    }

    /// `outline`, a loop, with the stretch `drag` (a correction's way) goes
    /// along replaced by it; nil when it doesn't begin and end within `near`
    /// of the outline. Of the two ways round between its ends the one
    /// nearer it is what it corrects.
    static func correcting(_ outline: [CGPoint], with drag: [CGPoint], near: Double) -> [CGPoint]? {
        guard outline.count >= 4, let first = drag.first, let last = drag.last,
              let from = nearest(first, on: outline), let to = nearest(last, on: outline),
              from.distance <= near, to.distance <= near, from.index != to.index
        else { return nil }
        let n = outline.count
        func stretch(_ a: Int, _ b: Int) -> [CGPoint] { (0...((b - a + n) % n)).map { outline[(a + $0) % n] } }
        let ahead = stretch(from.index, to.index), behind = Array(stretch(to.index, from.index).reversed())
        func apart(_ way: [CGPoint]) -> Double {
            let some = stride(from: 0, to: way.count, by: max(1, way.count / 40)).map { way[$0] }
            return some.reduce(0) { $0 + (nearest($1, on: drag)?.distance ?? 0) } / Double(some.count)
        }
        // What is kept goes on from the drag's end back to its start.
        return apart(ahead) <= apart(behind) ? drag + stretch(to.index, from.index) : drag + stretch(from.index, to.index).reversed()
    }

    static func nearest(_ point: CGPoint, on line: [CGPoint]) -> (index: Int, distance: Double)? {
        line.indices.map { ($0, distance(point, line[$0])) }.min { $0.1 < $1.1 }
    }

    static func length(of line: [CGPoint]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }
}
