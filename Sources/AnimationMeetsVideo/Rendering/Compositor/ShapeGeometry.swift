import CoreGraphics
import CoreMedia
import Foundation

/// A shape as drawn at one moment: its outline in the frame's pixels
/// (origin top left, y down), and how it is filled and stroked.
struct ShapeStep: Equatable, Sendable {
    enum Outline: Equatable, Sendable {
        /// With `squircle`, corners of continuous curvature.
        case rectangle(CGRect, cornerRadius: Double, squircle: Bool)
        case ellipse(CGRect)
        /// A regular polygon, or with an inner radius a star, with its
        /// first point straight up from the center before `rotation`
        /// (degrees, clockwise).
        case polygon(center: CGPoint, points: Int, radius: Double, innerRadius: Double?, cornerRadius: Double, rotation: Double)
        /// A block of text, whose outline is its glyphs.
        case text(TextOutline)
        /// A free path drawn with the pen, its points offset by `origin`
        /// (the middle of the frame plus the shape's Position).
        case path(FreePath, origin: CGPoint)
        /// A drawing from an SVG file, stretched to fill `rect`.
        case vector(VectorArt, rect: CGRect)
        /// Several joined into one, each to what those before it made (see
        /// `ShapeCombining`); how the first joins says nothing.
        case combined([Part])

        struct Part: Equatable, Sendable {
            var combining: ShapeCombining
            var outline: Outline
        }
    }

    var outline: Outline
    /// Red, green, blue and alpha (0...1, not premultiplied); nil when it
    /// isn't filled with one color.
    var fill: [Double]?
    /// The gradient it is filled with instead, if any (see
    /// docs/gradients.md). Text keeps `fill` too, its first stop's color,
    /// for the letters an animator recolors.
    var fillGradient: GradientFill?
    /// Nil when it isn't stroked.
    var stroke: ShapeStroke?
    /// The frame, in its own pixels, which a gradient relative to the frame
    /// is laid out on.
    var frame: CGRect

    /// The shape of a Solid, Rectangle, Ellipse, Polygon, Star, Path, SVG or Text
    /// effect at source time `time`, centered on `center` plus its
    /// Position. Nil when it has no size, is text with no words, or a path
    /// of fewer than two points. A shape with neither a fill nor a stroke draws nothing
    /// but still has an outline for a Stroke below it to follow.
    /// A Text effect's `animators` are the Text Animators and Behaviors below it,
    /// and `followed` the outline of the shape above it, which it follows
    /// while it is On Path.
    init?(_ effect: Effect, at time: CMTime, center: CGPoint, animators: [Effect] = [], followed: TextPath? = nil) {
        func values(_ kind: ControlKind) -> [Double] {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues }
            return control.values(at: time)
        }
        func single(_ kind: ControlKind) -> Double { values(kind).first ?? 0 }
        frame = CGRect(x: 0, y: 0, width: center.x * 2, height: center.y * 2)
        let offset = values(.shapePosition)
        guard offset.count == 2 else { return nil }
        let middle = CGPoint(x: center.x + offset[0], y: center.y + offset[1])
        switch effect.kind {
        case .rectangle, .ellipse:
            let size = values(.shapeSize)
            guard size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
            let rect = CGRect(x: middle.x - size[0] / 2, y: middle.y - size[1] / 2, width: size[0], height: size[1])
            let squircle = effect.control(.cornerRadius).map { $0.enabled && $0.squircle } ?? false
            outline = effect.kind == .ellipse
                ? .ellipse(rect)
                : .rectangle(rect, cornerRadius: max(0, single(.cornerRadius)), squircle: squircle)
        case .solid:
            let size = values(.shapeSize)
            guard size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
            let rect = CGRect(x: middle.x - size[0] / 2, y: middle.y - size[1] / 2, width: size[0], height: size[1])
            outline = .rectangle(rect, cornerRadius: 0, squircle: false)
        case .polygon, .star:
            let radius = single(.radius)
            guard radius > 0 else { return nil }
            outline = .polygon(
                center: middle, points: Int(ControlKind.points.clamped(single(.points))), radius: radius,
                innerRadius: effect.kind == .star ? max(0, single(.innerRadius)) : nil,
                cornerRadius: max(0, single(.cornerRadius)), rotation: single(.shapeRotation)
            )
        case .path:
            guard let control = effect.control(.path), control.enabled else { return nil }
            let path = control.freePath(at: time)
            guard path.vertices.count >= 2 else { return nil }
            outline = .path(path, origin: middle)
        case .svg:
            let size = values(.shapeSize)
            guard let art = effect.vector, !art.isEmpty, size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
            outline = .vector(art, rect: CGRect(x: middle.x - size[0] / 2, y: middle.y - size[1] / 2, width: size[0], height: size[1]))
        case .text:
            guard let setting = TextOutline.Setting(effect, at: time) else { return nil }
            var text = TextOutline(setting: setting, center: middle, animators: animators.compactMap { TextOutline.Animator($0, at: time) })
            if let followed, effect.control(.textOnPath).map({ $0.enabled && $0.choice == OnOff.on.rawValue }) ?? false {
                text.followed = followed
                text.pathOffset = single(.pathOffset)
                text.flipped = effect.control(.pathFlip).map { $0.enabled && $0.choice == OnOff.on.rawValue } ?? false
            }
            text.strokeGeometry = ShapeStroke(geometryOf: effect, at: time)
            if let color = effect.control(.stroke), color.enabled {
                let rgba = color.solidColor(at: time).map { $0.clamped(between: 0, and: 1) }
                text.strokeColor = rgba.count == 4 && rgba[3] > 0 ? rgba : nil
            }
            outline = .text(text)
        default:
            return nil
        }
        paint(as: effect, at: time)
    }

    /// The combinable shapes `members`, the first of which paints them,
    /// joined into one outline; nil when none has a size. One with no size
    /// now has nothing to add, cut out or overlap. Text among them has the
    /// `animators` at its place, and follows `followed` while it is On Path.
    static func combined(
        _ members: [Effect], animators: [[Effect]] = [], followed: TextPath? = nil, at time: CMTime, center: CGPoint
    ) -> ShapeStep? {
        guard let first = members.first else { return nil }
        let steps = members.enumerated().map { index, member in
            ShapeStep(member, at: time, center: center, animators: animators.indices.contains(index) ? animators[index] : [], followed: followed)
        }
        guard members.count > 1, var step = steps.lazy.compactMap({ $0 }).first else { return steps[0] }
        step.outline = .combined(zip(members, steps).map { effect, own in
            Outline.Part(combining: effect.combining, outline: own?.outline ?? .path(FreePath(), origin: center))
        })
        step.paint(as: first, at: time)
        return step
    }

    /// Fills and strokes it as `effect` says at `time`.
    private mutating func paint(as effect: Effect, at time: CMTime) {
        fill = nil
        fillGradient = nil
        if let control = effect.control(effect.kind == .solid ? .solidColor : .fill), control.enabled {
            if let gradient = control.gradient(at: time), let style = control.paint {
                fillGradient = GradientFill(gradient: gradient, style: style)
                // Text's letters are gathered by color: the block's own
                // ones are painted with the gradient.
                if effect.kind == .text, let first = gradient.stops.first?.color { fill = first }
            } else {
                let rgba = control.solidColor(at: time).map { $0.clamped(between: 0, and: 1) }
                fill = rgba.count == 4 && rgba[3] > 0 ? rgba : nil
            }
        }
        stroke = ShapeStroke(effect, at: time)
    }

    /// The outline as a path in the frame's pixels.
    var path: CGPath { Self.path(of: outline) }

    static func path(of outline: Outline) -> CGPath {
        switch outline {
        case .rectangle(let rect, let radius, let squircle):
            if squircle, radius > 0 { return Self.squirclePath(in: rect, cornerRadius: radius) }
            // Corners can be no rounder than half the shorter side.
            let corner = min(radius, rect.width / 2, rect.height / 2)
            return corner > 0
                ? CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                : CGPath(rect: rect, transform: nil)
        case .ellipse(let rect):
            return CGPath(ellipseIn: rect, transform: nil)
        case .polygon(let center, let points, let radius, let inner, let corner, let rotation):
            let vertices = polygonPoints(center: center, points: points, radius: radius, innerRadius: inner, rotation: rotation)
            return Self.closedPath(through: vertices, cornerRadius: corner)
        case .text(let text):
            return text.path
        case .path(let path, let origin):
            return path.cgPath(origin: origin)
        case .vector(let art, let rect):
            return art.outline(into: rect)
        case .combined(let parts):
            guard let first = parts.first else { return CGMutablePath() }
            return FlattenedOutlines.path(for: keyText(of: outline)) {
                parts.dropFirst().reduce(path(of: first.outline)) { $1.combining.applied(to: $0, path(of: $1.outline)) }
            }
        }
    }

    /// A polygon's corners, or with an inner radius a star's points and
    /// notches in turn, clockwise from its first point.
    static func polygonPoints(center: CGPoint, points: Int, radius: Double, innerRadius: Double?, rotation: Double) -> [CGPoint] {
        let count = innerRadius == nil ? points : points * 2
        let first = rotation * .pi / 180 - .pi / 2
        return (0..<count).map { k in
            let reach = k % 2 == 1 ? innerRadius ?? radius : radius
            let angle = first + 2 * .pi * Double(k) / Double(count)
            return CGPoint(x: center.x + reach * cos(angle), y: center.y + reach * sin(angle))
        }
    }

    /// Whether its outline can be filled: every shape's but an open path's,
    /// which has no inside. A path is filled from the moment it closes.
    var isFillable: Bool {
        if case .path(let path, _) = outline { return path.closed }
        return true
    }

    /// What it paints, bottom first: its fill, then its stroke, each an
    /// area filled with a color or a gradient, placed on the shape's
    /// bounds or the frame.
    /// Text paints each group of letters drawn alike in its own colors and
    /// opacity, all the fills first, then the strokes.
    var paints: [(area: CGPath, color: [Double], gradient: GradientPaint?)] {
        // A drawing paints in the file's own colors.
        if case .vector(let art, let rect) = outline {
            return art.paints(into: rect)
        }
        if case .text(let text) = outline {
            let pieces = text.pieces(fill: fill, stroke: text.strokeColor)
            func faded(_ color: [Double], _ opacity: Double) -> [Double] {
                color.count == 4 ? [color[0], color[1], color[2], color[3] * opacity] : color
            }
            // A block's gradient lies over the whole block, faded with each
            // group of its letters.
            let block = pieces.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
            func painted(_ gradient: GradientFill?, _ isBlocks: Bool, _ opacity: Double) -> GradientPaint? {
                guard isBlocks, var gradient else { return nil }
                for s in gradient.gradient.stops.indices { gradient.gradient.stops[s].color[3] *= opacity }
                return gradient.placed(item: block, frame: frame)
            }
            var result: [(area: CGPath, color: [Double], gradient: GradientPaint?)] = pieces.compactMap { piece in
                piece.fill.map { (piece.path as CGPath, faded($0, piece.opacity), painted(fillGradient, piece.fillIsBlocks, piece.opacity)) }
            }
            // Stroked as the block strokes, at the run's width where it has
            // one.
            if let geometry = text.strokeGeometry {
                result += pieces.compactMap { piece in
                    guard let color = piece.stroke else { return nil }
                    var style = geometry
                    style.width = piece.strokeWidth ?? geometry.width
                    guard style.width > 0 else { return nil }
                    return (
                        style.area(around: piece.path), faded(color, piece.opacity),
                        painted(stroke?.gradient, piece.strokeIsBlocks, piece.opacity)
                    )
                }
            }
            return result
        }
        let outline = path
        // Shapes combined can leave nothing: one cut away whole.
        guard !outline.isEmpty else { return [] }
        let bounds = outline.boundingBoxOfPath
        var result: [(area: CGPath, color: [Double], gradient: GradientPaint?)] = []
        if isFillable {
            if let fillGradient {
                result.append((outline, [0, 0, 0, 0], fillGradient.placed(item: bounds, frame: frame)))
            } else if let fill {
                result.append((outline, fill, nil))
            }
        }
        if let stroke {
            result.append((stroke.area(around: outline), stroke.color, stroke.gradient?.placed(item: bounds, frame: frame)))
        }
        return result
    }

    /// Its edge, which a Stroke below it follows: the outline, with its
    /// stroke's area when it has one.
    var edge: CGPath {
        let outline = path
        // Text's strokes are its pieces', and a drawing's edge is what it
        // paints.
        switch self.outline {
        case .text: return paints.reduce(outline) { $0.union($1.area) }
        case .vector: return paints.reduce(CGPath(rect: .null, transform: nil)) { $0.union($1.area) }
        default: break
        }
        guard let stroke else { return outline }
        return outline.union(stroke.area(around: outline))
    }

    /// What it draws, in words, for a render's key.
    var keyText: String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        var text = Self.keyText(of: outline)
        text += " f" + (fillGradient?.keyText ?? (fill ?? []).map(n).joined(separator: ","))
        text += " s" + (stroke?.keyText ?? "-")
        return text
    }

    private static func keyText(of outline: Outline) -> String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        func rect(_ r: CGRect) -> String { [r.minX, r.minY, r.width, r.height].map { n(Double($0)) }.joined(separator: ",") }
        switch outline {
        case .rectangle(let r, let radius, let squircle): return "h r\(n(radius))\(squircle ? "q" : "") \(rect(r))"
        case .ellipse(let r): return "h e \(rect(r))"
        case .polygon(let c, let points, let radius, let inner, let corner, let rotation):
            return "h p\(points) \(n(c.x)),\(n(c.y)) \(n(radius)) \(inner.map(n) ?? "-") \(n(corner)) \(n(rotation))"
        case .text(let outline):
            return outline.keyText
        case .path(let path, let origin):
            return "h v\(path.closed ? "c" : "o") \(n(origin.x)),\(n(origin.y)) " + path.values.map(n).joined(separator: ",")
        case .vector(let art, let box):
            return "h g\(art.fingerprint) \(rect(box))"
        case .combined(let parts):
            return "h c(" + parts.map { "\($0.combining.rawValue) \(keyText(of: $0.outline))" }.joined(separator: "; ") + ")"
        }
    }

    /// How much further along each edge a squircle's corner reaches than a
    /// circular corner of the same radius, close to Apple's app icons.
    static let squircleReach = 1.6
    /// The exponent of a squircle's corners: 2 would be a circle; higher
    /// is squarer, with the corner flat where it meets the edge.
    static let squircleExponent = 5.0

    /// `rect` with squircle corners: each a quarter of a superellipse
    /// (|x|ⁿ + |y|ⁿ = 1), whose curvature falls to nothing where it meets
    /// the edge, so the corner eases into it instead of a circular arc
    /// meeting it abruptly. A corner reaches `squircleReach * radius` along
    /// each edge, at most half the shorter side, where the rectangle's sides
    /// are all corner and it is a squircle through and through.
    static func squirclePath(in rect: CGRect, cornerRadius: Double) -> CGPath {
        let reach = min(cornerRadius * squircleReach, Double(min(rect.width, rect.height)) / 2)
        guard reach > 0 else { return CGPath(rect: rect, transform: nil) }
        let path = CGMutablePath()
        // Clockwise on screen from the top left (y down): each corner with
        // the direction along the edge into it and out of it.
        let corners: [(corner: CGPoint, into: CGVector, out: CGVector)] = [
            (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0)),
        ]
        // Enough steps that no chord strays a visible fraction of a pixel
        // from the curve at the sizes a frame holds.
        let steps = 48
        let power = 2 / squircleExponent
        for (index, (corner, u, v)) in corners.enumerated() {
            for step in 0...steps {
                // From the edge coming in (θ = π/2) round to the edge going out.
                let theta = Double.pi / 2 * (1 - Double(step) / Double(steps))
                let along = reach * pow(cos(theta), power)
                let back = reach * pow(sin(theta), power)
                // Measured from the corner region's inner point, `reach` back
                // along the edge in and `reach` along the edge out.
                let x = -reach + along, y = reach - back
                let point = CGPoint(x: corner.x + u.dx * x + v.dx * y, y: corner.y + u.dy * x + v.dy * y)
                if index == 0, step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        path.closeSubpath()
        return path
    }

    /// A closed path through `vertices`, each corner rounded to at most
    /// `cornerRadius`: as round as fits within half of each edge beside it.
    static func closedPath(through vertices: [CGPoint], cornerRadius: Double) -> CGPath {
        let path = CGMutablePath()
        let n = vertices.count
        guard n >= 3 else { return path }
        guard cornerRadius > 0 else {
            path.addLines(between: vertices)
            path.closeSubpath()
            return path
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(b.x - a.x), Double(b.y - a.y)) }
        // Halfway along the last edge, so every corner is rounded the same way.
        path.move(to: CGPoint(x: (vertices[n - 1].x + vertices[0].x) / 2, y: (vertices[n - 1].y + vertices[0].y) / 2))
        for k in 0..<n {
            let previous = vertices[(k + n - 1) % n], corner = vertices[k], next = vertices[(k + 1) % n]
            let a = distance(corner, previous), b = distance(corner, next)
            guard a > 0, b > 0 else { continue }
            let cosine = (Double(previous.x - corner.x) * Double(next.x - corner.x) + Double(previous.y - corner.y) * Double(next.y - corner.y)) / (a * b)
            let angle = acos(cosine.clamped(between: -1, and: 1))
            // The arc meets each edge radius / tan(angle / 2) from the corner.
            let radius = min(cornerRadius, min(a, b) / 2 * tan(angle / 2))
            path.addArc(tangent1End: corner, tangent2End: next, radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

/// How a stroke is drawn: its color and width, which side of the outline
/// it goes, how it turns corners and ends dashes, and its dashes.
struct ShapeStroke: Equatable, Sendable {
    /// Red, green, blue and alpha, 0...1: the color, or a gradient's first
    /// stop's.
    var color: [Double]
    /// The gradient it is painted with instead of `color`, if any.
    var gradient: GradientFill?
    var width: Double
    var edge: StrokeEdge
    var join: StrokeJoin
    var cap: StrokeCap
    /// The length of each dash and of the gap after it; solid while the
    /// dash is 0. A gap of 0 is as long as the dash.
    var dash: Double
    var gap: Double
    /// Pixels the outline is moved out by before it is stroked (in for a
    /// negative one), as a mask's Expand grows it. Closed outlines only:
    /// an open path has no inside to move from.
    var offset: Double = 0

    /// How an effect's controls stroke at source time `time` whether or not
    /// its Stroke is on: its width (0 while Stroke Width is off), Edge,
    /// Join, Cap and Dash, its color clear while Stroke is off. For text,
    /// whose runs can have strokes of their own.
    init(geometryOf effect: Effect, at time: CMTime) {
        func values(_ kind: ControlKind) -> [Double]? { effect.control(kind).flatMap { $0.enabled ? $0.values(at: time) : nil } }
        func choice(_ kind: ControlKind) -> String {
            effect.control(kind).flatMap { $0.enabled ? $0.choice : nil } ?? kind.defaultChoice ?? ""
        }
        let dashes = values(.dash) ?? [0, 0]
        color = effect.control(.stroke).flatMap { $0.enabled ? $0.solidColor(at: time) : nil } ?? [0, 0, 0, 0]
        width = max(0, values(.strokeWidth)?.first ?? 0)
        edge = StrokeEdge(rawValue: choice(.strokeEdge)) ?? .center
        join = StrokeJoin(rawValue: choice(.strokeJoin)) ?? .miter
        cap = StrokeCap(rawValue: choice(.strokeCap)) ?? .butt
        dash = max(0, dashes.first ?? 0)
        gap = max(0, dashes.count > 1 ? dashes[1] : 0)
        offset = values(.strokeOffset)?.first ?? 0
    }

    /// The stroke an effect's controls give at source time `time`: its
    /// Stroke color, Stroke Width, Edge, Join, Cap and Dash. Nil when the
    /// color is off or clear, or there is no width.
    init?(_ effect: Effect, at time: CMTime) {
        guard let colorControl = effect.control(.stroke), colorControl.enabled else { return nil }
        let rgba = colorControl.solidColor(at: time).map { $0.clamped(between: 0, and: 1) }
        if let gradient = colorControl.gradient(at: time), let style = colorControl.paint {
            // Painted while any of its stops shows.
            guard gradient.stops.contains(where: { $0.color[3] > 0 }) else { return nil }
            self.gradient = GradientFill(gradient: gradient, style: style)
        } else {
            guard rgba.count == 4, rgba[3] > 0 else { return nil }
        }
        let widthControl = effect.control(.strokeWidth).flatMap { $0.enabled ? $0 : nil }
        let width = widthControl?.values(at: time).first ?? 0
        guard width > 0 else { return nil }
        func choice(_ kind: ControlKind) -> String {
            effect.control(kind).flatMap { $0.enabled ? $0.choice : nil } ?? kind.defaultChoice ?? ""
        }
        let dashes = effect.control(.dash).flatMap { $0.enabled ? $0.values(at: time) : nil } ?? [0, 0]
        color = rgba
        self.width = width
        edge = StrokeEdge(rawValue: choice(.strokeEdge)) ?? .center
        join = StrokeJoin(rawValue: choice(.strokeJoin)) ?? .miter
        cap = StrokeCap(rawValue: choice(.strokeCap)) ?? .butt
        dash = max(0, dashes.first ?? 0)
        gap = max(0, dashes.count > 1 ? dashes[1] : 0)
        offset = effect.control(.strokeOffset).flatMap { $0.enabled ? $0.values(at: time).first : nil } ?? 0
    }

    /// The area the stroke covers along `outline`, to be filled, the
    /// outline first moved by `offset`. Inside and outside strokes are a
    /// centered stroke twice as wide, cut to that side of the (moved)
    /// outline, so their corners are the outline's own.
    func area(around original: CGPath) -> CGPath {
        let outline = shifted(original)
        var line = outline
        if dash > 0 {
            line = outline.copy(dashingWithPhase: 0, lengths: [dash, gap > 0 ? gap : dash])
        }
        switch edge {
        case .center:
            return line.copy(strokingWithWidth: width, lineCap: cap.cgCap, lineJoin: join.cgJoin, miterLimit: 10)
        case .inside:
            return line.copy(strokingWithWidth: width * 2, lineCap: cap.cgCap, lineJoin: join.cgJoin, miterLimit: 10)
                .intersection(outline)
        case .outside:
            return line.copy(strokingWithWidth: width * 2, lineCap: cap.cgCap, lineJoin: join.cgJoin, miterLimit: 10)
                .subtracting(outline)
        }
    }

    /// `outline` grown by `offset` (shrunk for a negative one), its
    /// corners as the stroke joins them; as it is when open.
    private func shifted(_ outline: CGPath) -> CGPath {
        guard offset != 0, outline.hasClosedSubpath else { return outline }
        let band = outline.copy(strokingWithWidth: abs(offset) * 2, lineCap: .round, lineJoin: join.cgJoin, miterLimit: 10)
        return offset > 0 ? outline.union(band) : outline.subtracting(band)
    }

    /// What it draws, in words, for a render's key.
    var keyText: String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        return (gradient?.keyText ?? color.map(n).joined(separator: ","))
            + "@\(n(width)) \(edge.rawValue) \(join.rawValue) \(cap.rawValue) \(n(dash))/\(n(gap)) +\(n(offset))"
    }
}

extension CGPath {
    /// Whether any of its subpaths is closed: an outline with an inside.
    var hasClosedSubpath: Bool {
        var closed = false
        applyWithBlock { element in
            if element.pointee.type == .closeSubpath { closed = true }
        }
        return closed
    }
}
