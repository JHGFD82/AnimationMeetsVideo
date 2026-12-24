import CoreGraphics
import CoreMedia
import Foundation

/// The anchor of a shape an effect package draws, Box Mask's or Ellipse
/// Mask's (`viewer.anchor`; see docs/effect-packages.md, "Viewer"), as a
/// clip's works: a crosshair moves the anchor while the shape stays where
/// it is, and a drag inside the shape moves the two together. The size
/// and the angle change about the anchor by how the package draws them;
/// their handles are declared ones (`DeclaredHandles`).
///
/// The position control is where the anchor is in the frame, and the
/// anchor control where it is on the shape: percent of the way from the
/// middle to the edges, along the shape's own axes, right and down.
struct AnchoredShapeHandles: ViewerHandleSet {
    let effectID: UUID

    static func applies(to effect: Effect) -> Bool {
        effect.kind.definition.package?.viewer?.anchor != nil
    }

    /// The shape at the playhead, in the effect's coordinates.
    private struct Located {
        var effect: Effect
        var controls: EffectPackage.Viewer.Anchor
        /// From the effect's coordinates to the frame's.
        var matrix: CGAffineTransform
        var center: CGPoint
        var position: [Double]
        var anchor: [Double]
        var half: CGSize
        var angle: Double

        /// From the shape's own axes, from its anchor, to the frame's.
        var turn: CGAffineTransform { CGAffineTransform(rotationAngle: angle * .pi / 180) }

        /// The anchor from the shape's middle, along its own axes.
        var hung: CGPoint { hung(anchor) }

        func hung(_ anchor: [Double]) -> CGPoint {
            CGPoint(x: anchor[0] / 100 * half.width, y: anchor[1] / 100 * half.height)
        }

        /// A place on the shape, from its middle along its own axes, in
        /// the frame.
        func place(_ x: Double, _ y: Double) -> CGPoint {
            let from = CGPoint(x: x - hung.x, y: y - hung.y).applying(turn)
            return CGPoint(x: center.x + position[0] + from.x, y: center.y + position[1] + from.y).applying(matrix)
        }

        func place(_ point: BoxPoint) -> CGPoint {
            place((point.unit.x * 2 - 1) * half.width, (point.unit.y * 2 - 1) * half.height)
        }

        var anchorPlace: CGPoint { place(hung.x, hung.y) }

        /// A move on screen in the effect's coordinates.
        func inEffect(_ delta: CGVector) -> CGPoint {
            let back = matrix.inverted()
            return CGPoint(x: delta.dx, y: delta.dy).applying(CGAffineTransform(a: back.a, b: back.b, c: back.c, d: back.d, tx: 0, ty: 0))
        }

        var anchorText: String { AnchoredShapeHandles.text(anchor) }
    }

    /// "50%, −100%".
    private static func text(_ anchor: [Double]) -> String {
        "\(HandleFormat.percent(anchor[0])), \(HandleFormat.percent(anchor[1]))"
    }

    private func located(_ context: HandleContext) -> Located? {
        guard let found = PointControlHandles.locate(effectID, context), let package = found.effect.kind.definition.package,
              let controls = package.viewer?.anchor
        else { return nil }
        // As the kernel is given them: a control that is off or deleted
        // counts as its default.
        let readings = ControlReadings(effect: found.effect, package: package, time: context.sourceTime)
        let position = readings.value(controls.position.savedName), anchor = readings.value(controls.anchor.savedName)
        let size = readings.value(controls.size.savedName)
        guard position.count == 2, anchor.count == 2, size.count == 2 else { return nil }
        return Located(
            effect: found.effect, controls: controls, matrix: found.matrix, center: context.center, position: position, anchor: anchor,
            half: CGSize(width: size[0] / 2, height: size[1] / 2),
            angle: controls.angle.flatMap { readings.value($0.savedName).first } ?? 0
        )
    }

    // MARK: Drawing

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard !context.isLocked, let shape = located(context) else { return [] }
        let refusal = refusal(for: .anchor, context)
        return [ViewerHandle(
            id: .anchor, place: shape.anchorPlace, glyph: .crosshair, cursor: refusal == nil ? .crosshair : .notAllowed,
            reach: TransformHandles.handleReach, isEnabled: refusal == nil, refusal: refusal, name: shape.controls.anchor.name,
            value: shape.anchorText, hoverText: "\(shape.controls.anchor.name) \(shape.anchorText)"
        )]
    }

    /// The shape's outline is one of the package's guides.
    func outlines(_ context: HandleContext) -> [ViewerOutline] { [] }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? {
        guard !context.isLocked, let shape = located(context), shape.half.width > 0, shape.half.height > 0 else { return nil }
        let corners: [CGPoint] = switch shape.controls.shape {
        case .rectangle: Self.corners(shape)
        case .ellipse: (0..<48).map { step in
            let t = Double(step) / 48 * 2 * .pi
            return shape.place(shape.half.width * cos(t), shape.half.height * sin(t))
        }
        }
        return HandleHitTest.contains(corners, point) ? .move : nil
    }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? { nil }

    private static func corners(_ shape: Located) -> [CGPoint] {
        [BoxPoint.topLeft, .topRight, .bottomRight, .bottomLeft].map { shape.place($0) }
    }

    /// A move carries the whole shape, as a clip's does its box.
    func snapFeatures(_ handle: HandleID, _ context: HandleContext) -> [SnapFeature] {
        guard handle == .move, let shape = located(context) else { return [] }
        return SnapFeature.box(Self.corners(shape), name: nil)
    }

    // MARK: Editing

    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        guard let shape = located(context) else { return nil }
        switch drag.handle {
        case .move:
            var delta = drag.deltaOnAxis
            if drag.option {
                delta.dx *= 0.1
                delta.dy *= 0.1
            }
            let change = shape.inEffect(delta), step = drag.option || drag.fine ? 0.1 : 1
            return move(shape, to: [
                drag.settled(shape.position[0] + change.x, to: step), drag.settled(shape.position[1] + change.y, to: step),
            ], context)
        case .anchor: return dragAnchor(shape, drag, context)
        default: return nil
        }
    }

    /// The anchor follows the pointer, catching on the shape's corners,
    /// edge middles and center, else in tenths of a percent; with Shift in
    /// tens, and with Option a tenth of the pointer's movement in
    /// hundredths, without catching, as a clip's anchor does.
    private func dragAnchor(_ shape: Located, _ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        var delta = drag.delta
        if drag.option {
            delta.dx *= 0.1
            delta.dy *= 0.1
        }
        if !drag.option, !drag.fine {
            let start = shape.anchorPlace, wanted = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
            func distance(_ point: BoxPoint) -> Double {
                let place = shape.place(point)
                return Double(hypot(place.x - wanted.x, place.y - wanted.y))
            }
            if let nearest = BoxPoint.allCases.min(by: { distance($0) < distance($1) }),
               distance(nearest) <= context.pixels(TransformHandles.anchorCatch) {
                return moveAnchor(shape, to: Self.percent(nearest), caught: nearest, context)
            }
        }
        let along = shape.inEffect(delta).applying(shape.turn.inverted())
        let step = drag.shift ? 10 : drag.option || drag.fine ? 0.01 : 0.1
        // A shape with no width has nowhere across it to put the anchor.
        func moved(_ index: Int, _ change: Double, _ half: Double) -> Double {
            half > 0 ? ((shape.anchor[index] + change / half * 100) / step).rounded() * step : shape.anchor[index]
        }
        return moveAnchor(
            shape, to: [moved(0, Double(along.x), Double(shape.half.width)), moved(1, Double(along.y), Double(shape.half.height))], context
        )
    }

    private static func percent(_ point: BoxPoint) -> [Double] {
        [(point.unit.x * 2 - 1) * 100, (point.unit.y * 2 - 1) * 100]
    }

    private func move(_ shape: Located, to position: [Double], _ context: HandleContext, actionName: String? = nil) -> HandleEdit? {
        guard position != shape.position else { return nil }
        let kind = shape.controls.position
        return change(context, actionName ?? "Move \(shape.effect.kind.name)", readout: "\(kind.name) \(HandleFormat.pair(position[0], position[1]))") {
            Self.write(position, to: kind, of: &$0, at: context.sourceTime)
        }
    }

    /// The anchor moved to `anchor` on the shape, which stays where it is:
    /// the position shifts to make up for it as a whole, its one value or
    /// every keyframe alike, as a clip's Position does. Where the size or
    /// the angle is animated the shape is still at the playhead only.
    private func moveAnchor(_ shape: Located, to anchor: [Double], caught: BoxPoint? = nil, _ context: HandleContext, actionName: String? = nil) -> HandleEdit? {
        let controls = shape.controls
        let anchor = anchor.enumerated().map { controls.anchor.clamped($1, index: $0) }
        guard anchor != shape.anchor else { return nil }
        let to = shape.hung(anchor), from = shape.hung
        let shift = CGPoint(x: to.x - from.x, y: to.y - from.y).applying(shape.turn)
        var readout = "\(controls.anchor.name) \(Self.text(anchor))"
        if let caught { readout += " \u{00B7} \(caught.shortName)" }
        return change(context, actionName ?? "Move \(controls.anchor.name)", readout: readout) { effect in
            Self.write(anchor, to: controls.anchor, of: &effect, at: context.sourceTime)
            Self.ready(controls.position, of: &effect)
            effect.changeControl(controls.position) { $0.number.offset(by: [Double(shift.x), Double(shift.y)]) }
        }
    }

    private func change(_ context: HandleContext, _ actionName: String, readout: String, _ change: (inout Effect) -> Void) -> HandleEdit? {
        var result = context.clip
        guard let index = result.effects.index(of: effectID) else { return nil }
        change(&result.effects[index])
        guard result != context.clip else { return nil }
        return HandleEdit(change: { $0 = result }, readout: readout, actionName: actionName)
    }

    /// Puts `kind` in the effect and switches it on where it isn't, at the
    /// default it was drawn with: a mask saved before it had an anchor
    /// gets the control with its first move.
    private static func ready(_ kind: ControlKind, of effect: inout Effect) {
        effect.addControl(kind)
        effect.changeControl(kind) { control in
            guard !control.enabled else { return }
            control.enabled = true
            control.number = AnimatedValue(ComponentValue(values: kind.defaultValues))
        }
    }

    /// As typing in the panel does: a keyframe at the playhead where the
    /// control is animated.
    private static func write(_ values: [Double], to kind: ControlKind, of effect: inout Effect, at time: CMTime) {
        ready(kind, of: &effect)
        effect.changeControl(kind) { control in
            for (component, value) in values.enumerated() { control.setComponent(component, to: value, at: time) }
        }
    }

    // MARK: Keys and VoiceOver

    /// An arrow moves the shape a pixel, or the anchor a percent of the
    /// way to the shape's edge, along the shape's own axes.
    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let shape = located(context) else { return nil }
        let (dx, dy): (Double, Double) = switch direction {
        case .left: (-1, 0)
        case .right: (1, 0)
        case .up: (0, -1)
        case .down: (0, 1)
        }
        func moved(_ start: [Double]) -> [Double] { [start[0] + dx * step.multiplier, start[1] + dy * step.multiplier] }
        switch handle {
        case .move: return move(shape, to: moved(shape.position), context)
        case .anchor: return moveAnchor(shape, to: moved(shape.anchor), context)
        default: return nil
        }
    }

    /// The anchor goes back to the middle with the shape kept still, which
    /// a double-click on the crosshair does too.
    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? {
        guard let shape = located(context) else { return nil }
        switch handle {
        case .move:
            let name = shape.controls.position.name
            return move(shape, to: shape.controls.position.defaultValues, context, actionName: "Reset \(name)")
        case .anchor:
            let kind = shape.controls.anchor
            return moveAnchor(shape, to: kind.defaultValues, context, actionName: "Reset \(kind.name)")
        default: return nil
        }
    }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let shape = located(context) else { return [] }
        let position = shape.controls.position.name, anchor = shape.controls.anchor.name
        func axes(_ name: String, _ values: [Double], _ unit: String) -> [HandleAxis] {
            [
                HandleAxis(name: "\(name) X", value: "\(HandleFormat.number(values[0])) \(unit)", increment: .right, decrement: .left,
                           larger: ("Move 10 \(unit) right", "Move 10 \(unit) left")),
                HandleAxis(name: "\(name) Y", value: "\(HandleFormat.number(values[1])) \(unit)", increment: .down, decrement: .up,
                           larger: ("Move 10 \(unit) down", "Move 10 \(unit) up")),
            ]
        }
        let moves = BoxPoint.allCases.map { point in
            HandleAction(name: "Move to \(point.name)") { context in
                located(context).flatMap { moveAnchor($0, to: Self.percent(point), caught: point, context) }
            }
        }
        return [
            HandleKeyTarget(handle: .move, name: position, value: HandleFormat.pair(shape.position[0], shape.position[1]),
                            axes: axes(position, shape.position, "pixels")),
            HandleKeyTarget(handle: .anchor, name: anchor, value: shape.anchorText, axes: axes(anchor, shape.anchor, "percent"), actions: moves),
        ]
    }

    /// Moving the anchor writes the position too, so a Keyframing effect
    /// that drives either refuses it.
    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? {
        guard let effect = context.clip.effects.first(id: effectID), let controls = effect.kind.definition.package?.viewer?.anchor else { return nil }
        let written: [ControlKind] = switch handle {
        case .move: [controls.position]
        case .anchor: [controls.anchor, controls.position]
        default: []
        }
        for kind in written {
            guard let control = effect.control(kind) else { continue }
            let target = KeyframingTarget.control(effectID: effect.id, controlID: control.id)
            if let driver = context.clip.effects.first(where: { $0.keyframing?.target == target }) {
                return .driven(keyframingEffectID: driver.id, effectID: effect.id, controlID: control.id)
            }
        }
        return nil
    }
}
