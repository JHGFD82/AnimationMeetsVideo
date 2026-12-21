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

        /// A place in the frame as the viewer shows it, in the picture that
        /// reaches the mask; nil under a Transform that scales it to nothing.
        func toPicture(_ point: CGPoint) -> CGPoint? {
            located.toPath(point).map { CGPoint(x: $0.x + center.x, y: $0.y + center.y) }
        }

        /// A place in that picture, in the frame as the viewer shows it.
        func toFrame(_ point: CGPoint) -> CGPoint {
            located.frame(CGPoint(x: point.x - center.x, y: point.y - center.y))
        }

        /// The mask's own path at the playhead, in the picture.
        var outline: FreePath? {
            guard located.path.encloses else { return nil }
            return TraceTool.moved(located.path, by: CGVector(dx: center.x, dy: center.y))
        }
    }

    /// The mask a trace goes to: the Path Mask picked in the effects
    /// panel, whose shape it replaces, or a new one at the end of the
    /// selected clip's stack, as the pen makes it. With a Combined Mask
    /// picked, or another of its parts, the new one is a part of it, joined
    /// by `mode`; `adds` makes one even with a Path Mask of it picked.
    static func aim(in project: EditingProject, _ setting: PenTool.Setting, adding mode: MaskCombining = .add, adds: Bool = false) -> Result<Aim, PenTool.Refusal> {
        guard let timeline = project.timeline(id: setting.timelineID) else { return .failure(.nothingToMask) }
        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        if let selection = setting.selection, selection.timelineID == setting.timelineID, let effectID = setting.selectedEffectID,
           let clip = project.clipAndLayer(selection.timelineClipID, in: setting.timelineID)?.clip,
           let picked = clip.effect(id: effectID), picked.kind == .pathMask, !(adds && picked.part != nil) {
            let target = PenTarget(clipID: clip.id, effectID: effectID)
            guard !setting.locked.contains(clip.id) else { return .failure(.locked) }
            guard let located = PenTool.locate(target, in: project, setting) else { return .failure(.nothingToMask) }
            if let driver = PathHandles.driver(of: located, in: clip) { return .failure(.driven(driver)) }
            return .success(Aim(project: project, target: target, located: located, center: center))
        }
        if let selection = setting.selection, setting.locked.contains(selection.timelineClipID) { return .failure(.locked) }
        let mask = Self.mask(picked: setting, in: project)
        var fresh = setting
        fresh.selectedEffectID = nil
        return PenTool.begin(.place, on: nil, state: PenState(mode: .mask), in: project, fresh).flatMap { begun in
            var aim = Aim(project: begun.project, target: begun.target, located: begun.located, center: center, made: begun.made)
            guard let mask else { return .success(aim) }
            aim.project.editClip(begun.target.clipID, in: setting.timelineID) { clip in
                guard let index = clip.effects.index(of: begun.target.effectID) else { return }
                clip.effects[index].part = MaskPart(mask: mask.id, mode: mode, within: mask.region)
                clip.effects.settleMaskParts()
            }
            // What is above it in the stack may not be what was above it at
            // the end.
            guard let located = PenTool.locate(aim.target, in: aim.project, setting) else { return .failure(.nothingToMask) }
            aim.located = located
            return .success(aim)
        }
    }

    /// The Combined Mask picked in the effects panel, or the one a picked
    /// part belongs to, and the region that part is in.
    private static func mask(picked setting: PenTool.Setting, in project: EditingProject) -> (id: UUID, region: UUID?)? {
        guard let selection = setting.selection, selection.timelineID == setting.timelineID, let effectID = setting.selectedEffectID,
              let effect = project.clipAndLayer(selection.timelineClipID, in: setting.timelineID)?.clip.effect(id: effectID)
        else { return nil }
        if effect.kind == .combinedMask { return (effect.id, nil) }
        return effect.part.map { ($0.mask, $0.within) }
    }

    /// `aim`'s project with `outline`, in the picture's pixels, as the
    /// mask's shape at the playhead. Where the shape is keyframed that is a
    /// hold keyframe: a new drawing is a new outline, not a blend.
    /// `earlier` is when the drawing it was carried from is, which keeps
    /// the shape it had by a keyframe of its own.
    static func project(of aim: Aim, tracing outline: FreePath, from earlier: CMTime? = nil, timelineID: UUID) -> EditingProject {
        var project = aim.project
        let path = moved(outline, by: CGVector(dx: -aim.center.x, dy: -aim.center.y))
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
                control.setPath(path, at: time)
                hold(&control, at: time)
            }
        }
        return project
    }

    private static func hold(_ control: inout EffectControl, at time: CMTime) {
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

    // MARK: Drags

    /// `path` as points close enough together to follow it by.
    static func points(along path: FreePath) -> [CGPoint] {
        guard !path.isEmpty else { return [] }
        return (0..<path.segmentCount).flatMap { index -> [CGPoint] in
            if path.isStraight(index) { return [path.vertices[index].point] }
            return (0..<12).map { path.point(onSegment: index, at: Double($0) / 12) }
        }
    }

    /// Whether `drag` has come back to where it began, having gone
    /// somewhere: within `near` of it.
    static func closes(_ drag: [CGPoint], near: Double) -> Bool {
        guard let first = drag.first, let last = drag.last, distance(first, last) <= near else { return false }
        return length(of: drag) > near * 5
    }

    /// `outline`, a loop, with the stretch `drag` goes along replaced by
    /// it; nil when the drag doesn't begin and end within `near` of the
    /// outline. Of the two ways round between its ends the one nearer the
    /// drag is what it corrects.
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

    /// An open trace carried on by another drag: from where it begins, if
    /// that is within `near` of the trace, or else from the trace's end.
    static func carryingOn(_ trace: [CGPoint], with drag: [CGPoint], near: Double) -> [CGPoint] {
        guard let first = drag.first, let from = nearest(first, on: trace), from.distance <= near else { return trace + drag }
        return trace[...from.index] + drag
    }

    static func nearest(_ point: CGPoint, on line: [CGPoint]) -> (index: Int, distance: Double)? {
        line.indices.map { ($0, distance(point, line[$0])) }.min { $0.1 < $1.1 }
    }

    static func length(of line: [CGPoint]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }
}
