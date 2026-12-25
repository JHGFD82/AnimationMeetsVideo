import CoreGraphics
import CoreMedia
import Foundation

/// The handles of the Text Animator or Text Behavior selected in the
/// effects panel (see docs/text-designer.md, "On the picture"): the Start
/// and End of its range, dragged along the letters of the Text effect it
/// animates, and for a Behavior its First and Last Pivot, each on the
/// letter it is of. The letters' boxes are where the block sets them, not
/// where the effect moves them, so a handle stays put as they move.
///
/// None while the text follows a path, whose letters aren't on lines.
struct TextRangeHandles: ViewerHandleSet {
    let effectID: UUID

    static func applies(to effect: Effect) -> Bool { effect.kind.animatesText }

    enum Part: String, CaseIterable, Sendable {
        case start, end, firstPivot, lastPivot

        var name: String {
            switch self {
            case .start: "Start"
            case .end: "End"
            case .firstPivot: "First Pivot"
            case .lastPivot: "Last Pivot"
            }
        }

        var handle: HandleID { .named("range:\(rawValue)") }

        init?(_ handle: HandleID) {
            guard case .named(let name) = handle, name.hasPrefix("range:"), let part = Part(rawValue: String(name.dropFirst(6))) else { return nil }
            self = part
        }

        var control: ControlKind {
            switch self {
            case .start: .animatorStart
            case .end: .animatorEnd
            case .firstPivot: .behaviorFirstPivot
            case .lastPivot: .behaviorLastPivot
            }
        }

        var isPivot: Bool { self == .firstPivot || self == .lastPivot }
    }

    /// The range at the playhead, on the block it animates.
    private struct Located {
        var effect: Effect
        var units: TextUnits
        var laid: TextLayout.Laid
        /// From the block's own space to the frame's.
        var matrix: CGAffineTransform
        var time: CMTime
        /// A Text Animator's Offset, which slides the range along.
        var offset: Double

        func values(_ kind: ControlKind) -> [Double] {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues }
            return control.values(at: time)
        }

        func fraction(_ part: Part) -> Double { ((values(part.control).first ?? 0) / 100 + offset) }
    }

    private func located(_ context: HandleContext) -> Located? {
        let effects = context.clip.effects
        guard let index = effects.index(of: effectID), Self.applies(to: effects[index]), effects.textAnimatorHasText(at: index),
              let text = effects.prefix(index).last(where: { $0.kind == .text }),
              let found = PointControlHandles.locate(text.id, context),
              text.choice(.textOnPath, as: OnOff.self) != .on || text.control(.textOnPath)?.enabled != true,
              let setting = TextOutline.Setting(text, at: context.sourceTime)
        else { return nil }
        let effect = effects[index], laid = TextLayout.shared.laid(setting), anchor = setting.anchor.fraction
        let position = text.control(.shapePosition).flatMap { $0.enabled ? $0.values(at: context.sourceTime) : nil } ?? [0, 0]
        let corner = CGAffineTransform(
            translationX: context.center.x + (position.first ?? 0) - laid.size.width * anchor.x,
            y: context.center.y + (position.count > 1 ? position[1] : 0) - laid.size.height * anchor.y
        )
        let units = TextUnits(laid, countedBy: effect.choice(.animatorUnit) ?? .characters)
        guard !units.pieces.isEmpty else { return nil }
        var range = Located(
            effect: effect, units: units, laid: laid, matrix: corner.concatenating(found.matrix), time: context.sourceTime, offset: 0
        )
        if effect.kind == .textAnimator { range.offset = (range.values(.animatorOffset).first ?? 0) / 100 }
        return range
    }

    private static func parts(of effect: Effect) -> [Part] {
        effect.kind == .textBehavior ? Part.allCases : [.start, .end]
    }

    /// The box of the letter a pivot is of, as its glyph is drawn: the
    /// range's first letter with something to draw, or its last.
    private static func letter(_ part: Part, _ range: Located) -> CGRect? {
        let ends = [range.fraction(.start), range.fraction(.end)]
        let low = (ends.min() ?? 0) * Double(range.units.count), high = (ends.max() ?? 1) * Double(range.units.count)
        let unit: TextAnimatorUnit = range.effect.choice(.animatorUnit) ?? .characters
        let boxes = range.laid.glyphs.compactMap { glyph -> CGRect? in
            let middle = Double(glyph.index(countedBy: unit)) + 0.5, box = glyph.outline.boundingBoxOfPath
            return middle > low && middle < high && !box.isNull ? box.offsetBy(dx: glyph.origin.x, dy: glyph.origin.y) : nil
        }
        return part == .firstPivot ? boxes.first : boxes.last
    }

    /// Where a part's handle is, in the block's space: an end of the range
    /// under its letters, so two at one place can still be told apart, the
    /// Start at the bottom and the End at the top.
    private static func place(_ part: Part, _ range: Located) -> CGPoint? {
        switch part {
        case .start: return range.units.start(at: range.fraction(.start)).map { CGPoint(x: $0.x, y: $0.row.bottom) }
        case .end: return range.units.end(at: range.fraction(.end)).map { CGPoint(x: $0.x, y: $0.row.top) }
        case .firstPivot, .lastPivot:
            guard let box = letter(part, range) else { return nil }
            let pivot = range.values(part.control)
            guard pivot.count == 2 else { return nil }
            return CGPoint(x: box.minX + box.width * pivot[0] / 100, y: box.minY + box.height * pivot[1] / 100)
        }
    }

    private static func text(_ part: Part, _ values: [Double]) -> String {
        part.isPivot && values.count == 2
            ? "\(HandleFormat.percent(values[0])), \(HandleFormat.percent(values[1]))"
            : HandleFormat.percent(values.first ?? 0)
    }

    // MARK: The set

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard !context.isLocked, let range = located(context) else { return [] }
        return Self.parts(of: range.effect).compactMap { part in
            guard let place = Self.place(part, range) else { return nil }
            let refusal = Self.driver(of: part, range, context)
            let value = Self.text(part, range.values(part.control))
            return ViewerHandle(
                id: part.handle, place: place.applying(range.matrix), glyph: part.isPivot ? .round : .diamond,
                cursor: refusal != nil ? .notAllowed : part.isPivot ? .move : .resize(angle: atan2(range.matrix.b, range.matrix.a)),
                reach: TransformHandles.handleReach, isEnabled: refusal == nil, refusal: refusal, name: part.name, value: value,
                hoverText: "\(part.name) \(value)"
            )
        }
    }

    /// The letters in the range, boxed line by line, and a line down each
    /// end of it.
    func outlines(_ context: HandleContext) -> [ViewerOutline] {
        guard let range = located(context) else { return [] }
        func outline(_ points: [CGPoint], closed: Bool, _ style: ViewerOutline.Style) -> ViewerOutline {
            ViewerOutline(points: points.map { $0.applying(range.matrix) }, isClosed: closed, style: style)
        }
        var lines = range.units.boxes(from: range.fraction(.start), to: range.fraction(.end)).map { box in
            outline(
                [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)],
                closed: true, .guide
            )
        }
        for edge in [range.units.start(at: range.fraction(.start)), range.units.end(at: range.fraction(.end))].compactMap({ $0 }) {
            lines.append(outline([CGPoint(x: edge.x, y: edge.row.top), CGPoint(x: edge.x, y: edge.row.bottom)], closed: false, .box))
        }
        return lines
    }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? { nil }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? { nil }

    // MARK: Editing

    /// An end of the range goes to the gap between units nearest the
    /// pointer, on whichever line it is over, and anywhere across one with
    /// Option or in the loupe. A pivot moves in whole percents of its
    /// letter, with Shift along one axis, in tenths with Option.
    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(drag.handle), let range = located(context), let start = Self.place(part, range),
              abs(range.matrix.a * range.matrix.d - range.matrix.b * range.matrix.c) > 1e-12
        else { return nil }
        let isFine = drag.option || drag.fine
        var delta = part.isPivot ? drag.deltaOnAxis : drag.delta
        if part.isPivot, drag.option { delta = CGVector(dx: delta.dx * 0.1, dy: delta.dy * 0.1) }
        let back = range.matrix.inverted()
        let moved = CGPoint(x: delta.dx, y: delta.dy).applying(CGAffineTransform(a: back.a, b: back.b, c: back.c, d: back.d, tx: 0, ty: 0))
        if part.isPivot {
            guard let box = Self.letter(part, range), box.width > 0, box.height > 0 else { return nil }
            let was = range.values(part.control), step = isFine ? 0.1 : 1
            guard was.count == 2 else { return nil }
            return write([
                ((was[0] + Double(moved.x / box.width) * 100) / step).rounded() * step,
                ((was[1] + Double(moved.y / box.height) * 100) / step).rounded() * step,
            ], to: part, range, context)
        }
        // From the middle of the line it is on, so the pointer has to go
        // most of the way to another to reach it.
        let edge = part == .start ? range.units.start(at: range.fraction(.start)) : range.units.end(at: range.fraction(.end))
        let from = CGPoint(x: start.x, y: edge?.row.middle ?? Double(start.y))
        let fraction = range.units.fraction(at: CGPoint(x: from.x + moved.x, y: from.y + moved.y), free: isFine)
        return write([Self.percent(fraction - range.offset)], to: part, range, context)
    }

    /// A fraction as the control holds it.
    private static func percent(_ fraction: Double) -> Double { (fraction * 100 * 1000).rounded() / 1000 }

    /// An arrow moves an end of the range by a unit, ten with Shift, or by
    /// a percent with Option, and a pivot by a percent of its letter.
    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let range = located(context) else { return nil }
        let was = range.values(part.control)
        if part.isPivot {
            guard was.count == 2 else { return nil }
            let amount = step.multiplier
            let (dx, dy): (Double, Double) = switch direction {
            case .left: (-amount, 0)
            case .right: (amount, 0)
            case .up: (0, -amount)
            case .down: (0, amount)
            }
            return write([was[0] + dx, was[1] + dy], to: part, range, context)
        }
        let sign: Double = direction == .right || direction == .down ? 1 : -1
        guard step != .fine else { return write([(was.first ?? 0) + sign], to: part, range, context) }
        return write([Self.stepped(was.first ?? 0, by: sign * step.multiplier, of: range.units.count, offset: range.offset)], to: part, range, context)
    }

    /// `percent` moved by `steps` units of `count`, from the gap between
    /// two it is at, or on to the next one that way.
    static func stepped(_ percent: Double, by steps: Double, of count: Int, offset: Double = 0) -> Double {
        guard count > 0 else { return percent }
        let place = (percent / 100 + offset) * Double(count)
        let gap = abs(place - place.rounded()) < 1e-3 ? place.rounded() : steps > 0 ? floor(place) : ceil(place)
        return self.percent((gap + steps) / Double(count) - offset)
    }

    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let range = located(context) else { return nil }
        return write(part.control.defaultValues, to: part, range, context, actionName: "Reset \(part.name)")
    }

    private func write(
        _ values: [Double], to part: Part, _ range: Located, _ context: HandleContext, actionName: String? = nil
    ) -> HandleEdit? {
        var result = context.clip
        guard let index = result.effects.index(of: effectID) else { return nil }
        let kind = part.control, values = values.map { kind.clamped($0) }
        guard values != range.values(kind) else { return nil }
        if result.effects[index].control(kind) == nil { result.effects[index].addControl(kind) }
        result.effects[index].changeControl(kind) { control in
            control.enabled = true
            for (component, value) in values.enumerated() { control.setComponent(component, to: value, at: context.sourceTime) }
        }
        return HandleEdit(
            change: { $0 = result }, readout: "\(part.name) \(Self.text(part, values))", actionName: actionName ?? "Move \(part.name)"
        )
    }

    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? {
        guard let part = Part(handle), let range = located(context) else { return nil }
        return Self.driver(of: part, range, context)
    }

    private static func driver(of part: Part, _ range: Located, _ context: HandleContext) -> HandleRefusal? {
        guard let control = range.effect.control(part.control) else { return nil }
        let target = KeyframingTarget.control(effectID: range.effect.id, controlID: control.id)
        return context.clip.effects.first { $0.keyframing?.target == target }
            .map { .driven(keyframingEffectID: $0.id, effectID: range.effect.id, controlID: control.id) }
    }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let range = located(context) else { return [] }
        return Self.parts(of: range.effect).filter { Self.place($0, range) != nil }.map { part in
            let values = range.values(part.control)
            func percent(_ index: Int) -> String { "\(HandleFormat.number(values.indices.contains(index) ? values[index] : 0)) percent" }
            let axes = part.isPivot
                ? [
                    HandleAxis(name: "\(part.name) X", value: percent(0), increment: .right, decrement: .left,
                               larger: ("Move 10 percent right", "Move 10 percent left")),
                    HandleAxis(name: "\(part.name) Y", value: percent(1), increment: .down, decrement: .up,
                               larger: ("Move 10 percent down", "Move 10 percent up")),
                ]
                : [
                    HandleAxis(name: part.name, value: percent(0), increment: .right, decrement: .left,
                               larger: ("Move 10 on", "Move 10 back")),
                ]
            return HandleKeyTarget(handle: part.handle, name: part.name, value: Self.text(part, values), axes: axes)
        }
    }
}
