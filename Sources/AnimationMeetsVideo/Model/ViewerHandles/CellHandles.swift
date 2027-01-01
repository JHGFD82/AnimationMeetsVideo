import CoreGraphics
import CoreMedia
import Foundation

/// The handles of a pattern's cell in its designer (docs/pattern-designer.md,
/// "Handles and keys"): its corners and sides, its Stagger and Lean, and its
/// inside, which moves its Center. The clip they edit is the pattern's own
/// `Timeline.cellClip`.
struct CellHandles: ViewerHandleSet {
    let layout: PatternLayout
    /// The cell in the frame shown, where Follow Art sizes it: the size it
    /// has set isn't the one drawn.
    var followed: PatternCell?

    enum Part: Hashable {
        case corner(Int), side(Int), stagger, lean, center

        var handle: HandleID {
            switch self {
            case .corner(let index): .named("cell.corner.\(index)")
            case .side(let index): .named("cell.side.\(index)")
            case .stagger: .named("cell.stagger")
            case .lean: .named("cell.lean")
            case .center: .move
            }
        }

        init?(_ handle: HandleID) {
            switch handle {
            case .move: self = .center
            case .named("cell.stagger"): self = .stagger
            case .named("cell.lean"): self = .lean
            case .named(let name):
                let words = name.split(separator: ".")
                guard words.count == 3, words[0] == "cell", let index = Int(words[2]) else { return nil }
                self = words[1] == "corner" ? .corner(index) : .side(index)
            default: return nil
            }
        }
    }

    // MARK: Reading

    /// The cell at the playhead with its Center in the frame.
    struct Reading {
        var pattern: ResolvedPattern
        var center: CGPoint
        var layout: PatternLayout { pattern.layout }

        func corners(_ cell: PatternCell? = nil) -> [CGPoint] { PatternGeometry(layout, cell ?? pattern.cell).corners }
        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: center.x + point.x, y: center.y + point.y) }
    }

    func reading(_ context: HandleContext) -> Reading? {
        guard let effect = context.clip.effects.first, effect.kind == .patternCell else { return nil }
        var pattern = ResolvedPattern(layout: layout, cell: effect, at: context.sourceTime)
        if pattern.followsArt, let followed {
            (pattern.cell.width, pattern.cell.height, pattern.cell.size) = (followed.width, followed.height, followed.size)
        }
        return Reading(pattern: pattern, center: CGPoint(x: context.center.x + pattern.center.x, y: context.center.y + pattern.center.y))
    }

    private static func values(of cell: PatternCell, _ layout: PatternLayout) -> [Double] {
        layout.hasSize ? [cell.size] : [cell.width, cell.height]
    }

    private static func sized(_ cell: PatternCell, _ layout: PatternLayout, _ values: [Double]) -> PatternCell {
        var cell = cell
        if layout.hasSize { cell.size = values[0] } else { (cell.width, cell.height) = (values[0], values[1]) }
        return cell
    }

    /// How a corner moves for a pixel more of each of the cell's sizes. The
    /// corners are in proportion to them, so this holds however far it goes.
    private static func columns(_ reading: Reading, corner: Int) -> [CGVector] {
        let start = values(of: reading.pattern.cell, reading.layout), here = reading.corners()[corner]
        return start.indices.map { index in
            var more = start
            more[index] += 1
            return reading.corners(sized(reading.pattern.cell, reading.layout, more))[corner] - here
        }
    }

    /// Which of the cell's sizes alone moves a side, how far out for each
    /// pixel, and its direction out. Nil for a side that both do.
    private static func pull(_ reading: Reading, side: Int) -> (size: Int, rate: Double, out: CGVector)? {
        let corners = reading.corners(), a = corners[side], edge = corners[(side + 1) % corners.count] - a, length = edge.length
        guard length > 1e-9 else { return nil }
        let out = CGVector(dx: edge.dy / length, dy: -edge.dx / length)
        func far(_ cell: PatternCell) -> Double {
            let corners = reading.corners(cell), a = corners[side], edge = corners[(side + 1) % corners.count] - a, length = edge.length
            return Double((a.x * edge.dy - a.y * edge.dx) / length)
        }
        let start = values(of: reading.pattern.cell, reading.layout), here = far(reading.pattern.cell)
        let rates = start.indices.map { index in
            var more = start
            more[index] += 1
            return far(sized(reading.pattern.cell, reading.layout, more)) - here
        }
        let moving = rates.indices.filter { abs(rates[$0]) > 1e-6 }
        guard moving.count == 1 else { return nil }
        return (moving[0], rates[moving[0]], out)
    }

    private static func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

    /// Where along its side the Stagger's handle is with none: clear of the
    /// one in the side's middle for the usual values.
    private static let staggerStart = 0.3

    private static func staggerPlace(_ cell: PatternCell, _ corners: [CGPoint]) -> CGPoint? {
        guard corners.count == 4 else { return nil }
        // Clockwise from the top left.
        let part = CGFloat(staggerStart + cell.stagger)
        let (a, b) = cell.staggerAxis == .rows ? (corners[3], corners[2]) : (corners[1], corners[2])
        return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }

    /// On the left side, a quarter of the height below the middle.
    private static func leanPlace(_ corners: [CGPoint]) -> CGPoint? {
        guard corners.count == 4 else { return nil }
        let (a, b) = (corners[0], corners[3])
        return CGPoint(x: a.x + (b.x - a.x) * 0.75, y: a.y + (b.y - a.y) * 0.75)
    }

    // MARK: Handles

    static func sizeText(_ cell: PatternCell, _ layout: PatternLayout) -> String {
        layout.hasSize ? HandleFormat.number(cell.size) : "\(HandleFormat.number(cell.width)) \u{00D7} \(HandleFormat.number(cell.height))"
    }

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard !context.isLocked, let reading = reading(context) else { return [] }
        let cell = reading.pattern.cell, corners = reading.corners(), shortest = context.pixels(TransformHandles.shortestEdge)
        let size = Self.sizeText(cell, layout), isFree = !reading.pattern.followsArt, reach = TransformHandles.handleReach
        var special: [ViewerHandle] = [], sizing: [ViewerHandle] = []
        let free = layout.freeValues
        if free.contains(.stagger), let place = Self.staggerPlace(cell, corners), Double((corners[2] - corners[3]).length) >= shortest {
            let isRows = cell.staggerAxis == .rows
            special.append(ViewerHandle(
                id: Part.stagger.handle, place: reading.place(place), glyph: .diamond, cursor: .resize(angle: isRows ? 0 : .pi / 2), reach: reach,
                name: "Cell Stagger", value: HandleFormat.percent(cell.stagger * 100), hoverText: "Stagger \(HandleFormat.percent(cell.stagger * 100))"
            ))
        }
        if free.contains(.lean), let place = Self.leanPlace(corners), Double((corners[3] - corners[0]).length) >= shortest {
            special.append(ViewerHandle(
                id: Part.lean.handle, place: reading.place(place), glyph: .diamond, cursor: .resize(angle: 0), reach: reach,
                name: "Cell Lean", value: HandleFormat.degrees(cell.lean), hoverText: "Lean \(HandleFormat.degrees(cell.lean))"
            ))
        }
        for index in corners.indices {
            let corner = corners[index]
            sizing.append(ViewerHandle(
                id: Part.corner(index).handle, place: reading.place(corner), glyph: .square,
                cursor: isFree ? .resize(angle: atan2(corner.y, corner.x)) : .notAllowed, reach: reach, isEnabled: isFree,
                name: "Cell Corner \(index + 1)", value: size
            ))
        }
        for index in corners.indices {
            let next = corners[(index + 1) % corners.count]
            guard Double((next - corners[index]).length) >= shortest, let pull = Self.pull(reading, side: index) else { continue }
            sizing.append(ViewerHandle(
                id: Part.side(index).handle, place: reading.place(Self.middle(corners[index], next)), glyph: .square,
                angle: atan2(next.y - corners[index].y, next.x - corners[index].x),
                cursor: isFree ? .resize(angle: atan2(pull.out.dy, pull.out.dx)) : .notAllowed, reach: reach, isEnabled: isFree,
                name: "Cell Side \(index + 1)", value: size
            ))
        }
        return special + sizing
    }

    func outlines(_ context: HandleContext) -> [ViewerOutline] {
        guard let reading = reading(context) else { return [] }
        return [ViewerOutline(points: reading.corners().map(reading.place), isClosed: true, style: .box)]
    }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? {
        guard let reading = reading(context) else { return nil }
        return HandleHitTest.contains(reading.corners().map(reading.place), point) ? .move : nil
    }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? { nil }

    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? { nil }

    /// A corner, a side, or the whole cell as it moves; Stagger and Lean have
    /// round values of their own.
    func snapFeatures(_ handle: HandleID, _ context: HandleContext) -> [SnapFeature] {
        guard let reading = reading(context), let part = Part(handle) else { return [] }
        let corners = reading.corners().map(reading.place)
        func side(_ index: Int) -> SnapFeature { .line(from: corners[index], to: corners[(index + 1) % corners.count], name: "Side of the Cell") }
        switch part {
        case .corner(let index):
            return corners.indices.contains(index) ? [.point(corners[index], name: "Corner of the Cell")] : []
        case .side(let index):
            return corners.indices.contains(index) ? [side(index)] : []
        case .center:
            return corners.map { .point($0, name: "Corner of the Cell") } + [.point(reading.center, name: "Center of the Cell")] + corners.indices.map(side)
        case .stagger, .lean: return []
        }
    }

    // MARK: Changing

    /// The cell with a control's numbers written at the playhead.
    static func writing(_ kind: ControlKind, _ values: [Double], _ context: HandleContext, readout: String, actionName: String) -> HandleEdit? {
        guard let effect = context.clip.effects.first else { return nil }
        var changed = effect
        changed.setNumbers(kind, values.enumerated().map { kind.clamped($1, index: $0) }, at: context.sourceTime)
        guard changed != effect else { return nil }
        return HandleEdit(change: { clip in if !clip.effects.isEmpty { clip.effects[0] = changed } }, readout: readout, actionName: actionName)
    }

    private func sizing(_ values: [Double], _ reading: Reading, _ context: HandleContext) -> HandleEdit? {
        guard !reading.pattern.followsArt else { return nil }
        let cell = Self.sized(reading.pattern.cell, layout, values).limited
        return Self.writing(
            layout.hasSize ? .cellSide : .cellSize, Self.values(of: cell, layout), context, readout: Self.sizeText(cell, layout), actionName: "Resize Cell"
        )
    }

    /// A cell sizes from its Center already.
    func optionUse(of handle: HandleID, _ context: HandleContext) -> HandleOption {
        switch Part(handle) {
        case .corner, .side: .nothing
        default: .finer
        }
    }

    /// The pointer's movement, a tenth of it with Option, and the step values
    /// then land on.
    private static func pace(_ drag: HandleDrag, _ delta: CGVector) -> (CGVector, step: Double) {
        drag.option ? (CGVector(dx: delta.dx * 0.1, dy: delta.dy * 0.1), 0.1) : (delta, drag.fine ? 0.1 : 1)
    }

    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(drag.handle), let reading = reading(context) else { return nil }
        let (delta, step) = Self.pace(drag, part == .center ? drag.deltaOnAxis : drag.delta)
        let cell = reading.pattern.cell, corners = reading.corners(), start = Self.values(of: cell, layout)
        switch part {
        case .corner(let index):
            guard corners.indices.contains(index) else { return nil }
            var sizes = start
            let columns = Self.columns(reading, corner: index), corner = CGVector(dx: corners[index].x, dy: corners[index].y)
            if layout.hasSize || drag.shift {
                // Along the line from the middle through the corner.
                let factor = 1 + Self.dot(delta, corner) / max(Self.dot(corner, corner), 1e-9)
                if layout.hasSize || drag.exact { sizes = start.map { drag.settled($0 * factor, to: step) } } else {
                    // The longer size on whole pixels, the other as it follows.
                    let longest = start.max() ?? 1, kept = drag.settled(longest * factor, to: step) / longest
                    sizes = start.map { ($0 * kept * 100).rounded() / 100 }
                }
            } else {
                let whole = Double(columns[0].dx * columns[1].dy - columns[0].dy * columns[1].dx)
                if abs(whole) > 1e-9 {
                    sizes[0] += Double(delta.dx * columns[1].dy - delta.dy * columns[1].dx) / whole
                    sizes[1] += Double(columns[0].dx * delta.dy - columns[0].dy * delta.dx) / whole
                } else {
                    // One that only one size moves, as a hexagon's tip.
                    for (size, column) in columns.enumerated() where Self.dot(column, column) > 1e-9 {
                        sizes[size] += Self.dot(delta, column) / Self.dot(column, column)
                    }
                }
                sizes = sizes.map { drag.settled($0, to: step) }
            }
            return sizing(sizes, reading, context)
        case .side(let index):
            guard corners.indices.contains(index), let pull = Self.pull(reading, side: index) else { return nil }
            var sizes = start
            sizes[pull.size] = drag.settled(start[pull.size] + Self.dot(delta, pull.out) / pull.rate, to: step)
            return sizing(sizes, reading, context)
        case .stagger:
            let isRows = cell.staggerAxis == .rows
            let whole = isRows ? cell.width : cell.height
            // Down a leaning side as far as its height goes.
            let value = cell.stagger * 100 + Double(isRows ? delta.dx : delta.dy) / whole * 100
            return stagger(drag.shift ? (value / 25).rounded() * 25 : (value / step).rounded() * step, context)
        case .lean:
            guard let place = Self.leanPlace(corners), place.y > 0 else { return nil }
            let across = Double(place.x) + cell.width / 2 + Double(delta.dx)
            let value = atan2(across, Double(place.y)) * 180 / .pi
            return lean(drag.shift ? (value / 15).rounded() * 15 : (value / step).rounded() * step, context)
        case .center:
            let place = reading.pattern.center
            return center(drag.settled(place.x + delta.dx, to: step), drag.settled(place.y + delta.dy, to: step), context)
        }
    }

    private func stagger(_ value: Double, _ context: HandleContext) -> HandleEdit? {
        let value = value.clamped(between: -100, and: 100)
        return Self.writing(.cellStagger, [value], context, readout: HandleFormat.percent(value), actionName: "Change Stagger")
    }

    private func lean(_ value: Double, _ context: HandleContext) -> HandleEdit? {
        let value = value.clamped(between: PatternCell.Value.lean.range.lowerBound, and: PatternCell.Value.lean.range.upperBound)
        return Self.writing(.cellLean, [value], context, readout: HandleFormat.degrees(value), actionName: "Change Lean")
    }

    private func center(_ x: Double, _ y: Double, _ context: HandleContext) -> HandleEdit? {
        Self.writing(.cellCenter, [x, y], context, readout: HandleFormat.pair(x, y), actionName: "Move Cell")
    }

    private static func dot(_ a: CGVector, _ b: CGVector) -> Double { Double(a.dx * b.dx + a.dy * b.dy) }

    // MARK: Keys

    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let reading = reading(context) else { return nil }
        let amount = step.multiplier, cell = reading.pattern.cell
        let across: Double = direction == .right ? 1 : direction == .left ? -1 : 0
        let up: Double = direction == .up ? 1 : direction == .down ? -1 : 0
        switch part {
        case .corner, .side:
            // Left and right for the Width, up and down for the Height,
            // either for a Size.
            let sizes = layout.hasSize ? [cell.size + (across + up) * amount] : [cell.width + across * amount, cell.height + up * amount]
            return sizing(sizes.map { ($0 * 1000).rounded() / 1000 }, reading, context)
        case .stagger: return stagger(((cell.stagger * 100 + (across + up) * amount) * 1000).rounded() / 1000, context)
        case .lean:
            let step = step == .large ? 15 : amount
            return lean(((cell.lean + (across + up) * step) * 1000).rounded() / 1000, context)
        case .center:
            let place = reading.pattern.center
            return center(place.x + across * amount, place.y - up * amount, context)
        }
    }

    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let reading = reading(context) else { return nil }
        switch part {
        case .corner, .side:
            // As a new pattern's.
            var fresh = Effect(kind: .patternCell)
            fresh.sizeShape(to: context.frameSize)
            let cell = ResolvedPattern(layout: layout, cell: fresh, at: .zero).cell
            return sizing(Self.values(of: cell, layout), reading, context)
        case .stagger: return stagger(0, context)
        case .lean: return lean(0, context)
        case .center: return center(0, 0, context)
        }
    }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let reading = reading(context) else { return [] }
        let cell = reading.pattern.cell, place = reading.pattern.center, name = "Cell of \(layout.name)"
        func pixels(_ value: Double) -> String { "\(HandleFormat.number(value)) pixels" }
        var targets: [HandleKeyTarget] = []
        targets.append(HandleKeyTarget(handle: .move, name: "Center", value: HandleFormat.pair(place.x, place.y), axes: [
            HandleAxis(name: "\(name), Center X", value: pixels(place.x), increment: .right, decrement: .left, larger: ("Move 10 pixels right", "Move 10 pixels left")),
            HandleAxis(name: "\(name), Center Y", value: pixels(place.y), increment: .down, decrement: .up, larger: ("Move 10 pixels down", "Move 10 pixels up")),
        ]))
        if !reading.pattern.followsArt {
            let axes = layout.hasSize
                ? [HandleAxis(name: "\(name), Size", value: pixels(cell.size), increment: .right, decrement: .left, larger: ("10 pixels larger", "10 pixels smaller"))]
                : [
                    HandleAxis(name: "\(name), Width", value: pixels(cell.width), increment: .right, decrement: .left, larger: ("10 pixels wider", "10 pixels narrower")),
                    HandleAxis(name: "\(name), Height", value: pixels(cell.height), increment: .up, decrement: .down, larger: ("10 pixels taller", "10 pixels shorter")),
                ]
            targets.append(HandleKeyTarget(handle: Part.corner(0).handle, name: "Cell Size", value: Self.sizeText(cell, layout), axes: axes))
        }
        if layout.freeValues.contains(.stagger) {
            targets.append(HandleKeyTarget(handle: Part.stagger.handle, name: "Stagger", value: HandleFormat.percent(cell.stagger * 100), axes: [
                HandleAxis(name: "\(name), Stagger", value: "\(HandleFormat.number(cell.stagger * 100)) percent", increment: .right, decrement: .left,
                           larger: ("10 percent more", "10 percent less")),
            ]))
        }
        if layout.freeValues.contains(.lean) {
            targets.append(HandleKeyTarget(handle: Part.lean.handle, name: "Lean", value: HandleFormat.degrees(cell.lean), axes: [
                HandleAxis(name: "\(name), Lean", value: "\(HandleFormat.number(cell.lean)) degrees", increment: .right, decrement: .left,
                           larger: ("15 degrees more", "15 degrees less")),
            ]))
        }
        return targets
    }
}
