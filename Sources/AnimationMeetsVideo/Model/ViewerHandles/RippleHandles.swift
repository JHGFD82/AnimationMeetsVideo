import CoreGraphics
import CoreMedia
import Foundation

/// The handles of the ripple open in the inspector, over the finished
/// pattern (docs/pattern-ripples.md, "In the designer"): the Point its rings
/// start from, and one that sets its Length and, for straight waves, their
/// Angle. The clip they edit is the pattern's `Timeline.cellClip`.
struct RippleHandles: ViewerHandleSet {
    let rippleID: UUID

    /// How far out the Length's handle is, in parts of it: a whole one is
    /// often past the edge of the picture.
    static let part = 0.25

    static let point = HandleID.named("ripple.point")
    static let length = HandleID.named("ripple.length")

    /// Whether `ripple` has any: Random starts nowhere and has no Length.
    static func applies(to ripple: Effect) -> Bool {
        ripple.enabled && (ripple.choice(.rippleFrom) ?? RippleSource.point) != .random
    }

    // MARK: Reading

    private struct Reading {
        var ripple: PatternRipple
        /// Where the waves are measured from, in the frame.
        var start: CGPoint
        /// The way to the Length's handle, a unit long.
        var out: CGVector
        var handle: CGPoint { CGPoint(x: start.x + out.dx * ripple.length * part, y: start.y + out.dy * ripple.length * part) }
        var hasPoint: Bool { ripple.source == .point }
    }

    private func reading(_ context: HandleContext) -> Reading? {
        guard let effect = context.clip.effects.first(where: { $0.id == rippleID }), Self.applies(to: effect),
              let ripple = PatternRipple(effect, at: context.sourceTime, duration: nil)
        else { return nil }
        guard ripple.source == .direction else {
            return Reading(
                ripple: ripple, start: CGPoint(x: context.center.x + ripple.point.x, y: context.center.y + ripple.point.y), out: CGVector(dx: 1, dy: 0)
            )
        }
        let angle = ripple.angle * .pi / 180
        return Reading(ripple: ripple, start: context.center, out: CGVector(dx: cos(angle), dy: sin(angle)))
    }

    private static func lengthText(_ reading: Reading) -> String {
        let length = "\(HandleFormat.number(reading.ripple.length)) px"
        return reading.hasPoint ? length : "\(length), \(HandleFormat.degrees(reading.ripple.angle))"
    }

    // MARK: Drawn

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard !context.isLocked, let reading = reading(context) else { return [] }
        let reach = TransformHandles.handleReach, text = Self.lengthText(reading), name = reading.hasPoint ? "Length" : "Length and Angle"
        // The Length's first: a short one is almost on the Point.
        var handles = [ViewerHandle(
            id: Self.length, place: reading.handle, glyph: .diamond,
            cursor: reading.hasPoint ? .resize(angle: 0) : .move, reach: reach, name: "Ripple \(name)", value: text, hoverText: "\(name) \(text)"
        )]
        if reading.hasPoint {
            let place = HandleFormat.pair(reading.ripple.point.x, reading.ripple.point.y)
            handles.append(ViewerHandle(
                id: Self.point, place: reading.start, glyph: .round, cursor: .move, reach: reach, name: "Ripple Point", value: place, hoverText: "Point \(place)"
            ))
        }
        return handles
    }

    /// Where a wave is and the next, a Length on, with a line out to the
    /// handle.
    func outlines(_ context: HandleContext) -> [ViewerOutline] {
        guard let reading = reading(context) else { return [] }
        let length = reading.ripple.length, start = reading.start, out = reading.out
        let lever = ViewerOutline(points: [start, reading.handle], isClosed: false, style: .guide)
        if reading.hasPoint {
            let ring = (0..<96).map { step in
                let angle = Double(step) / 96 * 2 * .pi
                return CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
            }
            return [lever, ViewerOutline(points: ring, isClosed: true, style: .guide)]
        }
        let half = hypot(context.frameSize.width, context.frameSize.height) / 2
        return [lever] + [0, length].map { along in
            let middle = CGPoint(x: start.x + out.dx * along, y: start.y + out.dy * along)
            return ViewerOutline(
                points: [CGPoint(x: middle.x - out.dy * half, y: middle.y + out.dx * half), CGPoint(x: middle.x + out.dy * half, y: middle.y - out.dx * half)],
                isClosed: false, style: .guide
            )
        }
    }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? { nil }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? { nil }

    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? { nil }

    func snapFeatures(_ handle: HandleID, _ context: HandleContext) -> [SnapFeature] {
        guard handle == Self.point, let reading = reading(context), reading.hasPoint else { return [] }
        return [.point(reading.start, name: "Point of the Ripple")]
    }

    // MARK: Changing

    private func write(_ values: [ControlKind: [Double]], _ context: HandleContext, readout: String, actionName: String) -> HandleEdit? {
        guard let effect = context.clip.effects.first(where: { $0.id == rippleID }) else { return nil }
        var changed = effect
        for (kind, numbers) in values { changed.setNumbers(kind, numbers.enumerated().map { kind.clamped($1, index: $0) }, at: context.sourceTime) }
        guard changed != effect else { return nil }
        return HandleEdit(change: { clip in
            if let index = clip.effects.firstIndex(where: { $0.id == effect.id }) { clip.effects[index] = changed }
        }, readout: readout, actionName: actionName)
    }

    private func moved(to x: Double, _ y: Double, _ context: HandleContext) -> HandleEdit? {
        write([.ripplePoint: [x, y]], context, readout: HandleFormat.pair(x, y), actionName: "Move Ripple Point")
    }

    /// With `angle` nil that stays as it is, or a keyframe would be made for
    /// an Angle nothing changed.
    private func sized(_ length: Double, angle: Double? = nil, _ reading: Reading, _ context: HandleContext) -> HandleEdit? {
        var after = reading
        after.ripple.length = ControlKind.rippleLength.clamped(length, index: 0)
        var values: [ControlKind: [Double]] = [:]
        if after.ripple.length != reading.ripple.length { values[.rippleLength] = [after.ripple.length] }
        if let angle, angle != reading.ripple.angle {
            after.ripple.angle = angle
            values[.rippleAngle] = [angle]
        }
        return write(values, context, readout: Self.lengthText(after), actionName: values[.rippleLength] == nil ? "Turn Ripple" : "Change Ripple Length")
    }

    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        guard let reading = reading(context) else { return nil }
        let pace = drag.option ? 0.1 : 1, step = drag.option || drag.fine ? 0.1 : 1
        if drag.handle == Self.point, reading.hasPoint {
            let delta = drag.deltaOnAxis, place = reading.ripple.point
            return moved(
                to: drag.settled(Double(place.x + delta.dx * pace), to: step), drag.settled(Double(place.y + delta.dy * pace), to: step), context
            )
        }
        guard drag.handle == Self.length else { return nil }
        let delta = drag.delta, far = reading.ripple.length * Self.part
        if reading.hasPoint { return sized(((far + Double(delta.dx) * pace) / Self.part / step).rounded() * step, reading, context) }
        let now = CGVector(dx: reading.out.dx * far + delta.dx * pace, dy: reading.out.dy * far + delta.dy * pace)
        // On the middle it points nowhere.
        guard now.length > 1e-6 else { return nil }
        // The nearest turn to the one it had, so that it can go on past one.
        let turned = Double(atan2(now.dy, now.dx) - atan2(reading.out.dy, reading.out.dx)) * 180 / .pi
        let angle = reading.ripple.angle + turned - (turned / 360).rounded() * 360, round = drag.shift ? 15.0 : step
        return sized((Double(now.length) / Self.part / step).rounded() * step, angle: (angle / round).rounded() * round, reading, context)
    }

    // MARK: Keys

    /// Left and right for the Length, up and down for the Angle, or for the
    /// Length too where there is none.
    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let reading = reading(context) else { return nil }
        let amount = step.multiplier
        let across: Double = direction == .right ? 1 : direction == .left ? -1 : 0, up: Double = direction == .up ? 1 : direction == .down ? -1 : 0
        func tidy(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        if handle == Self.point, reading.hasPoint {
            return moved(to: tidy(Double(reading.ripple.point.x) + across * amount), tidy(Double(reading.ripple.point.y) - up * amount), context)
        }
        guard handle == Self.length else { return nil }
        if reading.hasPoint || across != 0 { return sized(tidy(reading.ripple.length + (across + up) * amount), reading, context) }
        // Down is clockwise, as angles go here.
        return sized(reading.ripple.length, angle: tidy(reading.ripple.angle - up * (step == .large ? 15 : amount)), reading, context)
    }

    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? {
        guard let reading = reading(context) else { return nil }
        if handle == Self.point { return reading.hasPoint ? moved(to: 0, 0, context) : nil }
        // Its Length has no one default: a new ripple's goes by the cell.
        guard handle == Self.length, !reading.hasPoint else { return nil }
        return sized(reading.ripple.length, angle: 0, reading, context)
    }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let reading = reading(context) else { return [] }
        func pixels(_ value: Double) -> String { "\(HandleFormat.number(value)) pixels" }
        var axes = [HandleAxis(
            name: "Ripple Length", value: pixels(reading.ripple.length), increment: .right, decrement: .left,
            larger: ("10 pixels longer", "10 pixels shorter")
        )]
        guard reading.hasPoint else {
            axes.append(HandleAxis(
                name: "Ripple Angle", value: "\(HandleFormat.number(reading.ripple.angle)) degrees", increment: .down, decrement: .up,
                larger: ("Turn 15 degrees clockwise", "Turn 15 degrees counterclockwise")
            ))
            return [HandleKeyTarget(handle: Self.length, name: "Ripple Length and Angle", value: Self.lengthText(reading), axes: axes)]
        }
        let place = reading.ripple.point
        return [
            HandleKeyTarget(handle: Self.point, name: "Ripple Point", value: HandleFormat.pair(place.x, place.y), axes: [
                HandleAxis(name: "Ripple Point X", value: pixels(place.x), increment: .right, decrement: .left, larger: ("Move 10 pixels right", "Move 10 pixels left")),
                HandleAxis(name: "Ripple Point Y", value: pixels(place.y), increment: .down, decrement: .up, larger: ("Move 10 pixels down", "Move 10 pixels up")),
            ]),
            HandleKeyTarget(handle: Self.length, name: "Ripple Length", value: Self.lengthText(reading), axes: axes),
        ]
    }
}
