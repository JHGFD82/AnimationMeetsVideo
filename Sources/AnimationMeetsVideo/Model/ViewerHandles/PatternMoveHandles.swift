import CoreGraphics
import CoreMedia
import Foundation

/// The handles of a move inside a pattern (docs/pattern-designer.md, "Three
/// moves"): the Offset's, about the home cell's Center, in the designer's
/// Pattern view, and a pattern clip's Contents', about the middle of its
/// bounds, dashed so that they aren't taken for Transform's.
struct PatternMoveHandles: ViewerHandleSet {
    /// Which of the clip's effects holds the move.
    let effect: EffectKind
    /// The home cell's corners before the move, from what it turns about.
    let cell: [CGPoint]
    /// The pattern's two strides there, before the move.
    let strides: [CGVector]
    /// Which slides leave each instance its colors.
    let coloring: ColoringMap
    /// From there to the frame: the clip's own moves.
    let outer: (HandleContext) -> CGAffineTransform

    /// The Offset of a pattern whose finished picture fills `context`'s
    /// frame, its cell `cell` at the playhead.
    static func offset(_ pattern: ResolvedPattern) -> PatternMoveHandles {
        let geometry = pattern.geometry, strides = geometry.strides
        return PatternMoveHandles(effect: .patternCell, cell: geometry.corners, strides: [strides.0, strides.1], coloring: pattern.coloring) { context in
            CGAffineTransform(translationX: context.center.x, y: context.center.y)
        }
    }

    /// The Contents of a clip placing `pattern`, of a frame fitted by `fit`.
    static func contents(_ pattern: ResolvedPattern, fit: Double) -> PatternMoveHandles {
        let geometry = pattern.geometry, strides = geometry.strides
        let placed = pattern.offset.concatenating(CGAffineTransform(scaleX: fit, y: fit)), start = CGPoint.zero.applying(placed)
        return PatternMoveHandles(
            effect: .patternClip, cell: geometry.corners.map { $0.applying(placed) },
            strides: [strides.0, strides.1].map { CGPoint(x: $0.dx, y: $0.dy).applying(placed) - start }, coloring: pattern.coloring
        ) { context in
            CGAffineTransform(translationX: context.center.x, y: context.center.y).concatenating(TransformHandles.fold(context.clip, context).matrix)
        }
    }

    private enum Part: CaseIterable {
        case position, scale, rotation

        init?(_ handle: HandleID) {
            switch handle {
            case .move: self = .position
            case .scale: self = .scale
            case .rotate: self = .rotation
            default: return nil
            }
        }

        var handle: HandleID {
            switch self {
            case .position: .move
            case .scale: .scale(.bottomRight)
            case .rotation: .rotate(.topRight)
            }
        }

        var name: String {
            switch self {
            case .position: "Position"
            case .scale: "Scale"
            case .rotation: "Rotation"
            }
        }
    }

    private var isContents: Bool { effect == .patternClip }
    private var name: String { isContents ? "Contents" : "Offset" }

    private func kind(_ part: Part) -> ControlKind {
        switch part {
        case .position: isContents ? .contentsPosition : .offsetPosition
        case .scale: isContents ? .contentsScale : .offsetScale
        case .rotation: isContents ? .contentsRotation : .offsetRotation
        }
    }

    // MARK: Reading

    private struct Reading {
        var index: Int
        var move: PatternMove
        /// Its Position as it is set, in pixels or strides.
        var position: [Double]
        var units: ContentsUnits
        /// From the cell as given to the frame, and only the part after the
        /// Position.
        var matrix: CGAffineTransform
        var outer: CGAffineTransform
        /// The middle it turns and scales about, in the frame.
        var middle: CGPoint { CGPoint.zero.applying(matrix) }
    }

    private func reading(_ context: HandleContext) -> Reading? {
        guard let index = context.clip.effects.firstIndex(where: { $0.kind == effect }) else { return nil }
        let holder = context.clip.effects[index]
        func values(_ part: Part) -> [Double] {
            let kind = kind(part)
            guard let control = holder.control(kind), control.enabled else { return kind.defaultValues }
            let values = control.values(at: context.sourceTime)
            return values.count == kind.defaultValues.count ? values : kind.defaultValues
        }
        let units: ContentsUnits = isContents ? holder.choice(.contentsUnits) ?? .pixels : .pixels
        let set = values(.position)
        var move = PatternMove(position: set, scale: values(.scale), rotation: values(.rotation)[0])
        if units == .strides {
            // Slid first and then scaled and turned (`ResolvedPlacement`).
            let slide = Self.slide(zip(set, coloring.rounds).map { $0 * Double($1) }, turned(move))
            move.position = [Double(slide.dx), Double(slide.dy)]
        }
        let outer = outer(context)
        return Reading(index: index, move: move, position: set, units: units, matrix: move.matrix.concatenating(outer), outer: outer)
    }

    /// The two strides as `move` scales and turns them.
    private func turned(_ move: PatternMove) -> [CGVector] {
        let turned = move.turned
        return strides.map { CGPoint(x: $0.dx, y: $0.dy).applying(turned) - .zero }
    }

    private static func slide(_ counts: [Double], _ strides: [CGVector]) -> CGVector {
        CGVector(dx: strides[0].dx * counts[0] + strides[1].dx * counts[1], dy: strides[0].dy * counts[0] + strides[1].dy * counts[1])
    }

    /// `delta` in `strides`; nil where they are no two directions.
    private static func counted(_ delta: CGVector, in strides: [CGVector]) -> [Double]? {
        let (a, b) = (strides[0], strides[1]), whole = Double(a.dx * b.dy - a.dy * b.dx)
        guard abs(whole) > 1e-9 else { return nil }
        return [Double(delta.dx * b.dy - delta.dy * b.dx) / whole, Double(a.dx * delta.dy - a.dy * delta.dx) / whole]
    }

    // MARK: Snapping

    /// The middle, for a move, or the corner scaled by. A turn has Shift.
    func snapFeatures(_ handle: HandleID, _ context: HandleContext) -> [SnapFeature] {
        guard let reading = reading(context) else { return [] }
        switch handle {
        case .move: return [.point(reading.middle, name: "Center of the Cell")]
        case .scale(let corner): return [.point(corner.point(in: box).applying(reading.matrix), name: corner.name)]
        default: return []
        }
    }

    /// How far apart the places a whole stride from home must be on screen,
    /// in points: nearer, a drag would only go from one to the next.
    private static let apart = 40.0

    /// For a move, the home position and the places whole strides from it,
    /// where the pattern looks as it does at home, so that one keyframed
    /// from one to another loops. Those round where it is.
    func snapTargets(_ handle: HandleID, _ context: HandleContext) -> [SnapFeature] {
        guard handle == .move, let reading = reading(context) else { return [] }
        let strides = turned(reading.move), start = CGPoint.zero.applying(reading.outer)
        let shortest = [strides[0], strides[1], strides[0] + strides[1], strides[0] - strides[1]]
            .map { Double((CGPoint(x: $0.dx, y: $0.dy).applying(reading.outer) - start).length) }.min() ?? 0
        guard shortest >= context.pixels(Self.apart),
              let at = Self.counted(CGVector(dx: reading.move.position[0], dy: reading.move.position[1]), in: strides),
              at.allSatisfy({ abs($0) < 1e6 })
        else { return [.point(start, name: "Home Position")] }
        let round = at.map { $0.rounded() }
        return [.point(start, name: "Home Position")] + (-6...6).flatMap { i in
            (-6...6).compactMap { j in
                let counts = [round[0] + Double(i), round[1] + Double(j)]
                guard counts != [0, 0], coloring.isKept(across: Int(counts[0]), down: Int(counts[1])) else { return nil }
                let place = Self.slide(counts, strides)
                return .point(CGPoint(x: place.dx, y: place.dy).applying(reading.outer), name: "A Whole Stride")
            }
        }
    }

    /// The box round the cell, whose corners scale and turn it.
    private var box: CGRect {
        cell.dropFirst().reduce(CGRect(origin: cell.first ?? .zero, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    private static let corners: [BoxPoint] = [.topLeft, .topRight, .bottomRight, .bottomLeft]

    // MARK: Handles

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard !context.isLocked, let reading = reading(context) else { return [] }
        let places = Self.corners.map { $0.point(in: box).applying(reading.matrix) }, middle = reading.middle
        let turn = atan2(places[1].y - places[0].y, places[1].x - places[0].x), lever = context.pixels(TransformHandles.leverMinimum)
        let scales = refusal(for: Part.scale.handle, context), turns = refusal(for: Part.rotation.handle, context)
        var scaling: [ViewerHandle] = [], turning: [ViewerHandle] = []
        for (corner, place) in zip(Self.corners, places) {
            let direction = atan2(place.y - middle.y, place.x - middle.x)
            scaling.append(ViewerHandle(
                id: .scale(corner), place: place, glyph: .square, angle: turn, cursor: scales == nil ? .resize(angle: direction) : .notAllowed,
                reach: TransformHandles.handleReach, isEnabled: scales == nil && Double((place - middle).length) >= lever, refusal: scales,
                name: "\(name) Scale, \(corner.name)", value: HandleFormat.scale(reading.move.scale), isPivot: true
            ))
            turning.append(ViewerHandle(
                id: .rotate(corner), place: place, glyph: .none, cursor: turns == nil ? .rotate(angle: direction) : .notAllowed,
                zone: HandleZone(inner: TransformHandles.handleReach, outer: TransformHandles.rotationReach, excluding: places),
                isEnabled: turns == nil, refusal: turns, name: "\(name) Rotation, \(corner.name)", value: HandleFormat.degrees(reading.move.rotation),
                isPivot: true
            ))
        }
        // Shows what they work about; it isn't dragged itself.
        let pivot = ViewerHandle(id: .anchor, place: middle, glyph: .crosshair, cursor: .move, reach: -1, name: "\(name) Center", value: "")
        return scaling + [pivot] + turning
    }

    func outlines(_ context: HandleContext) -> [ViewerOutline] {
        guard let reading = reading(context) else { return [] }
        let corners = Self.corners.map { $0.point(in: box).applying(reading.matrix) }, outline = cell.map { $0.applying(reading.matrix) }
        let style: ViewerOutline.Style = isContents ? .guide : .box
        var lines = [ViewerOutline(points: corners, isClosed: true, style: style)]
        let differs = outline.contains { point in !corners.contains { ($0 - point).length < 1e-6 } }
        if differs { lines.append(ViewerOutline(points: outline, isClosed: true, style: .guide)) }
        return lines
    }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? {
        guard let reading = reading(context) else { return nil }
        return HandleHitTest.contains(Self.corners.map { $0.point(in: box).applying(reading.matrix) }, point) ? .move : nil
    }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? {
        guard case .rotate = handle else { return nil }
        return reading(context)?.middle
    }

    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? {
        guard isContents, let part = Part(handle) else { return nil }
        return TransformHandles.driver(of: kind(part), in: context.clip, at: context.clip.effects.firstIndex { $0.kind == effect })
    }

    // MARK: Changing

    private func write(_ part: Part, _ values: [Double], _ reading: Reading, _ context: HandleContext, readout: String, isApart: Bool = false) -> HandleEdit? {
        let index = reading.index, kind = kind(part), before = context.clip.effects[index]
        var changed = before
        changed.setNumbers(kind, values.enumerated().map { kind.clamped($1, index: $0) }, at: context.sourceTime)
        if isApart { changed.changeControl(kind) { $0.linked = false } }
        guard changed != before else { return nil }
        return HandleEdit(
            change: { clip in if clip.effects.indices.contains(index) { clip.effects[index] = changed } }, readout: readout,
            actionName: "\(part == .position ? "Move" : part == .scale ? "Scale" : "Rotate") \(name)"
        )
    }

    /// `delta` along an axis or a stride, whichever it is nearest.
    static func along(_ delta: CGVector, _ directions: [CGVector]) -> CGVector {
        var best = CGVector.zero, most = -1.0
        for direction in directions where direction.length > 1e-9 {
            let unit = CGVector(dx: direction.dx / direction.length, dy: direction.dy / direction.length)
            let part = delta.dx * unit.dx + delta.dy * unit.dy
            guard Double(abs(part)) > most + 1e-9 else { continue }
            (best, most) = (CGVector(dx: unit.dx * part, dy: unit.dy * part), Double(abs(part)))
        }
        return best
    }

    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        // Shift has the drag kept to a line of its own, so it catches on none.
        guard let part = Part(drag.handle), !(drag.exact && drag.shift), let reading = reading(context) else { return nil }
        let middle = reading.middle
        switch part {
        case .position:
            let outer = reading.outer
            guard abs(outer.a * outer.d - outer.b * outer.c) > 1e-12 else { return nil }
            let back = outer.inverted()
            var delta = CGPoint(x: drag.delta.dx, y: drag.delta.dy).applying(back) - CGPoint.zero.applying(back)
            if drag.shift {
                delta = Self.along(delta, [CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)] + turned(reading.move))
            }
            if drag.option { delta = CGVector(dx: delta.dx * 0.1, dy: delta.dy * 0.1) }
            // Along a stride whole pixels would leave the line.
            let step = drag.option || drag.fine || drag.shift ? 0.1 : 1
            return position(by: delta, step: step, isExact: drag.exact, reading, context)
        case .scale:
            let from = drag.start - middle, reach = Double(from.dx * from.dx + from.dy * from.dy), start = reading.move.scale
            guard reach > 1e-9 else { return nil }
            var scaled = start
            if drag.shift {
                // Each number by how far the pointer went its way.
                let across = CGPoint(x: 1, y: 0).applying(reading.matrix) - middle, down = CGPoint(x: 0, y: 1).applying(reading.matrix) - middle
                let whole = Double(across.dx * down.dy - across.dy * down.dx)
                guard abs(whole) > 1e-12 else { return nil }
                func parts(_ v: CGVector) -> (Double, Double) {
                    (Double(v.dx * down.dy - v.dy * down.dx) / whole, Double(across.dx * v.dy - across.dy * v.dx) / whole)
                }
                let was = parts(from), now = parts(drag.now - middle)
                if abs(was.0) > 1e-9 { scaled[0] *= now.0 / was.0 }
                if abs(was.1) > 1e-9 { scaled[1] *= now.1 / was.1 }
            } else {
                let factor = 1 + Double(drag.delta.dx * from.dx + drag.delta.dy * from.dy) / reach
                scaled = start.map { $0 * factor }
            }
            scaled = scaled.map { drag.settled($0, to: 0.1) }
            return write(.scale, scaled, reading, context, readout: HandleFormat.scale(scaled), isApart: drag.shift && scaled[0] != scaled[1])
        case .rotation:
            // The other way on a flipped clip.
            let sign: Double = reading.outer.a * reading.outer.d - reading.outer.b * reading.outer.c < 0 ? -1 : 1
            let value = reading.move.rotation + drag.swept * 180 / .pi * sign
            let settled = drag.shift ? (value / 15).rounded() * 15 : (value * 10).rounded() / 10
            return write(.rotation, [settled], reading, context, readout: HandleFormat.degrees(settled))
        }
    }

    /// Moved by `delta` of the timeline's pixels.
    private func position(by delta: CGVector, step: Double, isExact: Bool = false, _ reading: Reading, _ context: HandleContext) -> HandleEdit? {
        var moved = reading.position
        if reading.units == .strides {
            guard let more = Self.counted(delta, in: turned(reading.move)) else { return nil }
            // A stride that brings the colorings round is longer.
            let digits = isExact ? 1e6 : coloring.count > 1 ? 10_000.0 : 1000
            moved = zip(moved, zip(more, coloring.rounds)).map { (($0 + $1.0 / Double($1.1)) * digits).rounded() / digits }
        } else if isExact {
            moved = [((moved[0] + Double(delta.dx)) * 1e6).rounded() / 1e6, ((moved[1] + Double(delta.dy)) * 1e6).rounded() / 1e6]
        } else {
            moved = [((moved[0] + Double(delta.dx)) / step).rounded() * step, ((moved[1] + Double(delta.dy)) / step).rounded() * step]
        }
        return write(.position, moved, reading, context, readout: text(moved, reading.units))
    }

    private func text(_ position: [Double], _ units: ContentsUnits) -> String {
        units == .strides ? HandleFormat.pair(position[0], position[1], digits: 3) + " strides" : HandleFormat.pair(position[0], position[1])
    }

    // MARK: Keys

    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let reading = reading(context) else { return nil }
        let amount = step.multiplier
        let across: Double = direction == .right ? 1 : direction == .left ? -1 : 0, down: Double = direction == .down ? 1 : direction == .up ? -1 : 0
        switch part {
        case .position:
            guard reading.units == .pixels else {
                return position(by: CGVector(dx: across * amount, dy: down * amount), step: 1, reading, context)
            }
            let moved = [reading.position[0] + across * amount, reading.position[1] + down * amount]
            return write(.position, moved, reading, context, readout: text(moved, .pixels))
        case .scale:
            let more = across - down, largest = max(abs(reading.move.scale[0]), abs(reading.move.scale[1]))
            let scaled = (largest > 0 ? reading.move.scale.map { $0 * (largest + more * amount) / largest } : [more * amount, more * amount])
                .map { ($0 * 10).rounded() / 10 }
            return write(.scale, scaled, reading, context, readout: HandleFormat.scale(scaled))
        case .rotation:
            let value = ((reading.move.rotation + (across + down) * (step == .large ? 15 : amount)) * 10).rounded() / 10
            return write(.rotation, [value], reading, context, readout: HandleFormat.degrees(value))
        }
    }

    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let reading = reading(context) else { return nil }
        let values = kind(part).defaultValues
        let readout = switch part {
        case .position: text(values, reading.units)
        case .scale: HandleFormat.scale(values)
        case .rotation: HandleFormat.degrees(values[0])
        }
        return write(part, values, reading, context, readout: readout)
    }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let reading = reading(context) else { return [] }
        let unit = reading.units == .strides ? "strides" : "pixels", digits = reading.units == .strides ? 3 : 1
        func place(_ index: Int) -> String { "\(HandleFormat.number(reading.position[index], digits: digits)) \(unit)" }
        let scale = reading.move.scale
        let scaleText = (scale[0] * 10).rounded() == (scale[1] * 10).rounded()
            ? "\(HandleFormat.number(scale[0])) percent" : "\(HandleFormat.number(scale[0])) by \(HandleFormat.number(scale[1])) percent"
        return Part.allCases.map { part in
            let axes: [HandleAxis] = switch part {
            case .position: [
                HandleAxis(name: "\(name) Position X", value: place(0), increment: .right, decrement: .left, larger: ("Move 10 pixels right", "Move 10 pixels left")),
                HandleAxis(name: "\(name) Position Y", value: place(1), increment: .down, decrement: .up, larger: ("Move 10 pixels down", "Move 10 pixels up")),
            ]
            case .scale: [
                HandleAxis(name: "\(name) Scale", value: scaleText, increment: .up, decrement: .down, larger: ("Scale up 10 percent", "Scale down 10 percent")),
            ]
            case .rotation: [
                HandleAxis(name: "\(name) Rotation", value: "\(HandleFormat.number(reading.move.rotation)) degrees", increment: .right, decrement: .left,
                           larger: ("Turn 15 degrees clockwise", "Turn 15 degrees counterclockwise")),
            ]
            }
            let value = switch part {
            case .position: text(reading.position, reading.units)
            case .scale: HandleFormat.scale(scale)
            case .rotation: HandleFormat.degrees(reading.move.rotation)
            }
            return HandleKeyTarget(handle: part.handle, name: "\(name) \(part.name)", value: value, axes: axes)
        }
    }
}

extension EditingProject {
    /// The Contents handles of a pattern clip, its pattern as it is at
    /// `time` of the clip; `followedCell` where its cell follows the art.
    func contentsHandles(of clip: TimelineClip, in timeline: Timeline, at time: CMTime, followedCell: PatternCell? = nil) -> PatternMoveHandles? {
        guard let pattern = pattern(of: clip), let setup = pattern.pattern else { return nil }
        var resolved = setup.resolved(at: patternTime(of: clip, at: time))
        if resolved.followsArt, let followedCell { resolved.cell = followedCell }
        return .contents(resolved, fit: PatternDraw.fit(pattern.frameSize, in: timeline.frameSize))
    }

    /// The moment of its pattern a clip shows at `time` of the clip.
    func patternTime(of clip: TimelineClip, at time: CMTime) -> CMTime {
        pattern(of: clip).flatMap { patternFold(of: clip, in: $0) }?.nearest(time) ?? .zero
    }

    /// The clip the viewer's handles edit by `id`: one of a timeline's, or
    /// the cell of a pattern being designed (`Timeline.cellClip`).
    func handledClip(_ id: UUID, in timelineID: UUID) -> TimelineClip? {
        id == timelineID ? timeline(id: id)?.cellClip : clipAndLayer(id, in: timelineID)?.clip
    }

    mutating func editHandledClip(_ id: UUID, in timelineID: UUID, _ change: (inout TimelineClip) -> Void) {
        guard id == timelineID else { return editClip(id, in: timelineID, change) }
        guard var clip = timeline(id: id)?.cellClip else { return }
        change(&clip)
        guard let cell = clip.effects.first, cell.kind == .patternCell else { return }
        editPattern(id) { setup in
            setup.cell = cell
            for ripple in clip.effects where ripple.kind == .patternRipple { setup.changeEffect(ripple.id) { $0 = ripple } }
        }
    }
}

private extension CGVector {
    static func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
    static func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
}
