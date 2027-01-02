import CoreGraphics
import CoreMedia
import Foundation

/// Snap Mask to Lines as plain logic (see docs/mask-designer.md, "Snapping a
/// mask to lines"): what of a Path Mask is to be snapped, by which picture's
/// lines, and the project with it done. Finding the lines is
/// `LineSnapping`'s, and running it `LineSnapModel`'s.
enum LineSnapTool {
    /// Whose lines a mask is snapped to.
    enum Source: String, CaseIterable, Identifiable, Sendable {
        case automatic, clip, below

        var id: Self { self }
        var name: String {
            switch self {
            case .automatic: "Automatic"
            case .clip: "This Clip"
            case .below: "Layers Below"
            }
        }
    }

    /// The Path Mask a tool's Snap Mask to Lines is for, or why there is
    /// none.
    enum Aim: Equatable {
        case mask(PenTarget)
        case locked, driven
        /// No clip is selected, or it has no Path Mask.
        case noMask
        /// None of its Path Masks has a closed path at the playhead.
        case noOutline
        /// More than one has, and none of them is picked.
        case several
    }

    /// The Path Mask picked in the effects panel; with something else picked
    /// there, or nothing, the one the pen drew last (`pen`), or else the
    /// only one of the clip's with a closed path at the playhead. In the
    /// Mask Designer only its mask's parts count, whatever is selected.
    static func aim(in project: EditingProject, _ setting: PenTool.Setting, pen: PenTarget?) -> Aim {
        let selected = setting.selection.flatMap { $0.timelineID == setting.timelineID ? $0.timelineClipID : nil }
        guard let clipID = setting.designedMask?.clipID ?? selected,
              let clip = project.clipAndLayer(clipID, in: setting.timelineID)?.clip else { return .noMask }
        let masks = clip.effects.filter { effect in
            effect.kind == .pathMask && (setting.designedMask.map { effect.part?.mask == $0.maskID } ?? true)
        }
        guard !masks.isEmpty else { return .noMask }
        guard !setting.locked.contains(clipID) else { return .locked }
        func outlined(_ id: UUID) -> PathHandles.Located? {
            PenTool.locate(PenTarget(clipID: clipID, effectID: id), in: project, setting).flatMap { $0.path.encloses ? $0 : nil }
        }
        let closed = masks.map(\.id).filter { outlined($0) != nil }
        let aimed: UUID
        if let picked = setting.selectedEffectID, masks.contains(where: { $0.id == picked }) {
            aimed = picked
        } else if let pen, pen.clipID == clipID, closed.contains(pen.effectID) {
            aimed = pen.effectID
        } else if closed.count > 1 {
            return .several
        } else if let only = closed.first {
            aimed = only
        } else {
            return .noOutline
        }
        guard let located = outlined(aimed) else { return .noOutline }
        return PathHandles.driver(of: located, in: clip) == nil ? .mask(PenTarget(clipID: clipID, effectID: aimed)) : .driven
    }

    /// The mask's outline at one moment.
    struct Moment: Sendable {
        /// When it is looked at, of the timeline.
        var time: CMTime
        /// The source time it is kept at.
        var key: CMTime
        /// As it is placed, from the middle of the frame.
        var outline: FreePath
        var placement: MaskPlacement
        /// To the frame, as the rest of the stack has it.
        var toFrame: CGAffineTransform
        var center: CGPoint
        /// Whether what is inside it is taken away rather than kept.
        var removes: Bool

        /// The outline in the picture `source` gives, in its pixels.
        func outline(in source: Source) -> FreePath {
            outline.mapped(by: source == .below ? toFrame : CGAffineTransform(translationX: center.x, y: center.y))
        }

        /// A path of that picture as the control keeps it; nil under a
        /// Transform that scales it to nothing.
        func kept(_ path: FreePath, from source: Source) -> FreePath? {
            let back = source == .below ? toFrame : CGAffineTransform(translationX: center.x, y: center.y)
            guard abs(back.a * back.d - back.b * back.c) > 1e-9 else { return nil }
            let placed = path.mapped(by: back.inverted())
            return (placement.unplacing(placed) ?? placed).roundedToTenths
        }

        /// The line stays with the picture it is drawn in: with what is kept
        /// for the clip's own, and with what shows where it is cut away for a
        /// line below. `edge` is Trace's: Without Line gives it to the other.
        func side(for source: Source, edge: InkTrace.Edge) -> LineSnapping.Side {
            guard edge != .middle else { return .middle }
            return ((source == .below) == removes) == (edge == .withLine) ? .around : .within
        }
    }

    /// The moments of the Path Mask `effectID` to snap: with `everyKeyframe`,
    /// each of its shapes in the clip, or else the one shown at `time`. A
    /// shape held is changed where it is kept, not from the playhead on.
    static func moments(
        of effectID: UUID, ofClip clipID: UUID, in timelineID: UUID, of project: EditingProject, at time: CMTime, everyKeyframe: Bool
    ) -> [Moment] {
        guard let timeline = project.timeline(id: timelineID), let clip = project.clipAndLayer(clipID, in: timelineID)?.clip,
              let effect = clip.effect(id: effectID), effect.kind == .pathMask, let control = effect.control(.path)
        else { return [] }
        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        let removes = clip.effects.takesAway(effect)
        func moment(at time: CMTime, key: CMTime?) -> Moment? {
            let target = PenTarget(clipID: clipID, effectID: effectID)
            guard let located = PenTool.locate(target, in: project, PenTool.Setting(timelineID: timelineID, time: time)), located.path.encloses else { return nil }
            return Moment(
                time: time, key: key ?? located.sourceTime, outline: located.placement.placing(located.path), placement: located.placement,
                toFrame: located.fromMask, center: center, removes: removes
            )
        }
        let keyframes = control.number.keyframes
        guard everyKeyframe, control.isAnimated, !keyframes.isEmpty else {
            guard var shown = moment(at: time, key: nil) else { return [] }
            if control.isAnimated {
                let before = keyframes.last { $0.time <= shown.key }
                if let before, before.hold || before.time == keyframes.last?.time { shown.key = before.time }
                if before == nil, let first = keyframes.first { shown.key = first.time }
            }
            return [shown]
        }
        var found: [Moment] = []
        for (index, keyframe) in keyframes.enumerated() {
            var at = clip.timelineTime(forSourceTime: keyframe.time)
            // One before the clip begins, whose shape it begins with.
            if keyframe.time < clip.trimStart {
                guard !clip.isReversed, index + 1 == keyframes.count || keyframes[index + 1].time > clip.trimStart,
                      keyframe.hold || index + 1 == keyframes.count
                else { continue }
                at = clip.startOffset
            }
            guard at >= clip.startOffset, at < clip.endOffset, let moment = moment(at: at, key: keyframe.time) else { continue }
            found.append(moment)
        }
        return found
    }

    /// Whose lines a mask was drawn to, by how well it fits each's
    /// (`LineSnapping.Snapped.fit`): the clip's own unless those below fit
    /// clearly better, and neither where so little is near a line that it
    /// is by chance.
    static func better(of tried: [(source: Source, fit: Double)]) -> Source? {
        let near = tried.filter { $0.fit >= 0.15 }
        guard let best = near.max(by: { $0.fit < $1.fit }) else { return nil }
        if let own = near.first(where: { $0.source == .clip }), own.fit >= best.fit - 0.1 { return .clip }
        return best.source
    }

    /// `project` with the outlines found for `effectID`, by the source time
    /// each is kept at.
    static func project(
        _ project: EditingProject, with found: [(key: CMTime, path: FreePath)], of effectID: UUID, ofClip clipID: UUID, in timelineID: UUID
    ) -> EditingProject {
        var project = project
        project.editEffect(effectID, ofClip: clipID, in: timelineID) { effect in
            effect.changeControl(.path) { control in
                for (key, path) in found {
                    let held = control.number.keyframe(at: key)?.hold
                    control.redrawPath(path, at: key)
                    // Holding or blending on, as it did.
                    if let held, control.number.keyframe(at: key)?.hold == !held { control.number.toggleHold(at: key) }
                }
            }
        }
        return project
    }
}

extension [Effect] {
    /// Whether what is inside a mask is taken away from the picture, by its
    /// own Keep, how it joins a Combined Mask, and that one's Keep.
    func takesAway(_ effect: Effect) -> Bool {
        func keepsOutside(_ effect: Effect) -> Bool {
            effect.choice(.maskKeep, as: MaskKeep.self) == .outside && effect.control(.maskKeep)?.enabled != false
        }
        var takes = keepsOutside(effect)
        guard let part = effect.part else { return takes }
        if part.mode == .subtract { takes.toggle() }
        if let region = part.within.flatMap({ first(id: $0) }), region.part?.mode == .subtract { takes.toggle() }
        if let mask = first(id: part.mask), keepsOutside(mask) { takes.toggle() }
        return takes
    }
}

extension FreePath {
    func mapped(by transform: CGAffineTransform) -> FreePath {
        func turned(_ v: CGVector) -> CGVector { CGVector(dx: transform.a * v.dx + transform.c * v.dy, dy: transform.b * v.dx + transform.d * v.dy) }
        return FreePath(
            vertices: vertices.map { Vertex($0.point.applying(transform), in: turned($0.inTangent), out: turned($0.outTangent), id: $0.id) },
            closed: closed
        )
    }

    var roundedToTenths: FreePath {
        func tenth(_ v: CGFloat) -> CGFloat { (v * 10).rounded() / 10 }
        func tenth(_ v: CGVector) -> CGVector { CGVector(dx: tenth(v.dx), dy: tenth(v.dy)) }
        return FreePath(
            vertices: vertices.map { Vertex(CGPoint(x: tenth($0.point.x), y: tenth($0.point.y)), in: tenth($0.inTangent), out: tenth($0.outTangent), id: $0.id) },
            closed: closed
        )
    }
}
