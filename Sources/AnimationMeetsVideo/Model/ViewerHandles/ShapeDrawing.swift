import CoreGraphics
import CoreMedia
import Foundation

/// Drawing shapes in the viewer by dragging, as plain logic (see
/// docs/shape-designer.md, "Drawing shapes"): where a new shape goes, and
/// the shape a drag makes.
enum ShapeDrawing {
    /// The shapes that can be drawn, in the tool's order.
    static let kinds: [EffectKind] = [.rectangle, .ellipse, .polygon, .star]

    /// A shape about to be drawn: the project with a new one in it, sized
    /// as one added from the browser is, and where its coordinates are in
    /// the frame.
    struct Aim {
        var project: EditingProject
        var made: (layerID: UUID, clipID: UUID, effectID: UUID)
        var shape: Effect
        /// From the shape's coordinates, in which the frame's middle is at
        /// `center`, to the frame's pixels after the rest of the stack.
        var toFrame: CGAffineTransform
        var center: CGPoint
    }

    /// Readies a shape of `kind` where the pen starts a path: in the
    /// selected clip when it is a shape clip under the playhead that isn't
    /// locked, in front of the shapes it has; else in a new shape clip at the
    /// playhead, where any new object goes (`EditingProject.addNewObject`).
    static func aim(_ kind: EffectKind, in project: EditingProject, _ setting: PenTool.Setting) -> Aim? {
        guard kinds.contains(kind), let timeline = project.timeline(id: setting.timelineID) else { return nil }
        let id = setting.timelineID
        var project = project
        var made: (layerID: UUID, clipID: UUID, effectID: UUID)?
        if let selection = setting.selection, selection.timelineID == id, !setting.locked.contains(selection.timelineClipID),
           let found = project.clipAndLayer(selection.timelineClipID, in: id), found.clip.source == .graphic, found.layer.plays(found.clip),
           setting.time >= found.clip.startOffset, setting.time < found.clip.endOffset,
           let effectID = project.addEffect(kind, toClip: found.clip.id, in: id, at: found.clip.effects.indexInFrontOfShapes) {
            made = (found.layer.id, found.clip.id, effectID)
        } else if let added = project.addNewObject(
                      kind, to: id, from: timeline.frameAligned(setting.time, .down),
                      beside: setting.selection.flatMap { $0.timelineID == id ? $0.timelineClipID : nil },
                      onLayer: setting.currentLayerID, leastSeconds: setting.leastSeconds
                  ),
                  let effectID = project.clipAndLayer(added.clipID, in: id)?.clip.effects.first?.id {
            made = (added.layerID, added.clipID, effectID)
        }
        guard let made else { return nil }
        project.editEffect(made.effectID, ofClip: made.clipID, in: id) { $0.sizeShape(to: timeline.frameSize) }
        guard let context = PenTool.context(PenTarget(clipID: made.clipID, effectID: made.effectID), in: project, setting),
              let located = PointControlHandles.locate(made.effectID, context),
              case let m = located.matrix, abs(m.a * m.d - m.b * m.c) > 1e-12
        else { return nil }
        return Aim(project: project, made: made, shape: located.effect, toFrame: m, center: context.center)
    }

    /// The shape dragged from `a` to `b`, places in the frame: from corner
    /// to corner, or with `fromMiddle` from its middle out. `square` keeps
    /// it as wide as it is high, as a polygon or a star always is. Whole
    /// pixels; nil while it has no size.
    static func shape(_ aim: Aim, from a: CGPoint, to b: CGPoint, square: Bool, fromMiddle: Bool) -> Effect? {
        let back = aim.toFrame.inverted()
        func whole(_ p: CGPoint) -> CGPoint {
            let local = p.applying(back)
            return CGPoint(x: (local.x - aim.center.x).rounded(), y: (local.y - aim.center.y).rounded())
        }
        var shape = aim.shape
        let isRound = shape.kind == .polygon || shape.kind == .star
        var start = whole(a)
        let end = TraceTool.corner(from: start, to: whole(b), square: square || isRound)
        if fromMiddle { start = CGPoint(x: 2 * start.x - end.x, y: 2 * start.y - end.y) }
        let width = Double(abs(end.x - start.x)), height = Double(abs(end.y - start.y))
        guard width >= 1, height >= 1 else { return nil }
        func set(_ kind: ControlKind, _ values: [Double]) {
            shape.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
        }
        set(.shapePosition, [Double(start.x + end.x) / 2, Double(start.y + end.y) / 2])
        if isRound {
            set(.radius, [width / 2])
            set(.innerRadius, [width / 4])
        } else {
            set(.shapeSize, [width, height])
        }
        return shape
    }

    /// `aim`'s project with its shape as `shape`.
    static func project(_ aim: Aim, with shape: Effect, in timelineID: UUID) -> EditingProject {
        var project = aim.project
        project.editEffect(aim.made.effectID, ofClip: aim.made.clipID, in: timelineID) { $0 = shape }
        return project
    }

    /// Its outline in the frame's pixels, for the drag to show.
    static func outline(_ shape: Effect, _ aim: Aim, at time: CMTime = .zero) -> CGPath? {
        var matrix = aim.toFrame
        return ShapeStep(shape, at: time, center: aim.center)?.path.copy(using: &matrix)
    }

    /// "120 × 80", or a polygon's or a star's "Radius 60".
    static func readout(_ shape: Effect) -> String {
        if let size = shape.control(.shapeSize)?.values(at: .zero), size.count == 2 {
            return "\(HandleFormat.number(size[0])) \u{00D7} \(HandleFormat.number(size[1]))"
        }
        return "Radius \(HandleFormat.number(shape.control(.radius)?.values(at: .zero).first ?? 0))"
    }
}
