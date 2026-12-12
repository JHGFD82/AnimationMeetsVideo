import CoreGraphics
import Foundation

/// A drawing brought in from an SVG file (see docs/graphic-layers.md,
/// "SVG"): its areas, each an outline with how it is filled and stroked,
/// bottom first, in the file's own units on a canvas `size` big, origin
/// top left and y down. An SVG effect holds one and draws it into its Size,
/// as outlines, so it stays sharp at any scale, as the other shapes do.
///
/// Everything the file placed is already applied: its transforms, its
/// `viewBox`, the styles it inherited, so an area is just a path and paint.
/// What the reader couldn't draw is named in `leftOut`.
struct VectorArt: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var path: VectorPath
        /// Red, green, blue and alpha (0...1, not premultiplied); nil when
        /// it isn't filled.
        var fill: [Double]?
        /// Filled by the even-odd rule rather than the nonzero one.
        var evenOdd = false
        var stroke: Stroke?
        /// Painted over its fill's or stroke's area instead of its color,
        /// which is then the gradient's first stop's.
        var fillGradient: VectorGradient?
        var strokeGradient: VectorGradient?
    }

    struct Stroke: Equatable, Sendable {
        var color: [Double]
        var width: Double
        var join: StrokeJoin = .miter
        var cap: StrokeCap = .butt
        var miterLimit = 4.0
        /// Dash and gap lengths in turn; solid while empty.
        var dashes: [Double] = []
        var dashOffset = 0.0

        /// The area it covers along `path`, to be filled.
        func area(along path: CGPath) -> CGPath {
            var line = path
            if dashes.contains(where: { $0 > 0 }) {
                line = path.copy(dashingWithPhase: dashOffset, lengths: dashes.map { CGFloat($0) })
            }
            return line.copy(strokingWithWidth: width, lineCap: cap.cgCap, lineJoin: join.cgJoin, miterLimit: miterLimit)
        }
    }

    /// The file's name, as the inspector and the clip show it.
    var name: String
    /// Its canvas, in its own units: the `viewBox`'s size.
    var size: CGSize
    var items: [Item]
    /// What it had that isn't drawn, in words ("text", "embedded images").
    var leftOut: [String]
    /// A digest of all of the above but the name, for a render's key, which
    /// is kept between launches, so not a `Hasher`'s.
    let fingerprint: String

    init(name: String, size: CGSize, items: [Item], leftOut: [String] = []) {
        self.name = name
        self.size = size
        self.items = items
        self.leftOut = leftOut
        fingerprint = Self.fingerprint(size: size, items: items)
    }

    /// Whether it draws anything at all.
    var isEmpty: Bool { items.isEmpty || size.width <= 0 || size.height <= 0 }

    /// The most areas a drawing may hold: past this the file is refused, as
    /// it would slow every frame it is drawn in.
    static let mostItems = 20_000

    // MARK: Drawing

    /// From its canvas to `rect`, in the frame's pixels: stretched to fill
    /// it, as Size says.
    func transform(into rect: CGRect) -> CGAffineTransform {
        guard size.width > 0, size.height > 0 else { return .identity }
        return CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / size.width, y: rect.height / size.height)
    }

    /// What it paints into `rect`, bottom first: each area's fill, then its
    /// stroke, each an area to fill with one color. Strokes are worked out
    /// on the canvas and then placed, so they stretch with the drawing.
    func paints(into rect: CGRect) -> [(area: CGPath, color: [Double], gradient: GradientPaint?)] {
        var placing = transform(into: rect)
        var result: [(area: CGPath, color: [Double], gradient: GradientPaint?)] = []
        func shows(_ color: [Double], _ gradient: VectorGradient?) -> Bool {
            gradient.map { $0.stops.contains { $0.color[3] > 0 } } ?? (color.count == 4 && color[3] > 0)
        }
        for item in items {
            let path = item.path.cgPath
            if let fill = item.fill, shows(fill, item.fillGradient) {
                // Core Graphics fills by the nonzero rule here; an even-odd
                // area is first remade so nonzero fills it the same.
                let area = item.evenOdd ? path.normalized(using: .evenOdd) : path
                if let placed = area.copy(using: &placing) {
                    result.append((placed, fill, item.fillGradient?.paint(placing, on: rect)))
                }
            }
            if let stroke = item.stroke, stroke.width > 0, shows(stroke.color, item.strokeGradient),
               let placed = stroke.area(along: path).copy(using: &placing) {
                result.append((placed, stroke.color, item.strokeGradient?.paint(placing, on: rect)))
            }
        }
        return result
    }

    /// Every area's outline in `rect`, as one path: what text on a path
    /// follows and what handles frame.
    func outline(into rect: CGRect) -> CGPath {
        let combined = CGMutablePath()
        let placing = transform(into: rect)
        for item in items { combined.addPath(item.path.cgPath, transform: placing) }
        return combined
    }

    // MARK: Fingerprint

    private static func fingerprint(size: CGSize, items: [Item]) -> String {
        // FNV-1a, 64 bits, over the numbers and choices as text.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
        }
        func n(_ value: Double) -> String { String(format: "%.4f", value) }
        mix("\(n(size.width))x\(n(size.height))")
        for item in items {
            mix("|" + item.path.text)
            mix("f" + (item.fill?.map(n).joined(separator: ",") ?? "-") + (item.evenOdd ? "e" : "n"))
            for gradient in [item.fillGradient, item.strokeGradient] {
                mix("g" + (gradient?.numbers.map(n).joined(separator: ",") ?? "-") + (gradient?.spread.rawValue ?? ""))
            }
            if let s = item.stroke {
                mix("s" + s.color.map(n).joined(separator: ",") + "@\(n(s.width)) \(s.join.rawValue) \(s.cap.rawValue) \(n(s.miterLimit)) "
                    + s.dashes.map(n).joined(separator: ",") + "+\(n(s.dashOffset))")
            }
        }
        return String(hash, radix: 16)
    }
}

/// A gradient from an SVG file, on its drawing's canvas, as the file placed
/// it: every transform applied, so it paints the same whatever area it
/// fills. Placed into the frame (`paint`), it is the app's own gradient
/// (`GradientPaint`), so it is drawn as a shape's gradient fill is.
struct VectorGradient: Equatable, Sendable {
    /// Radial rather than linear.
    var radial: Bool
    /// Linear: where it is at its first stop's place and where at its
    /// last's, its colors running square to the way between. Radial: its
    /// center, with `end` unused.
    var start: CGPoint
    var end: CGPoint = .zero
    /// Radial: takes a circle of radius 1 about the center to the ellipse
    /// its last stop lies on (only its first four numbers).
    var axes = CGAffineTransform.identity
    /// Radial: where it spreads from.
    var focal: CGPoint = .zero
    var spread = GradientRepeat.hold
    var stops: [PaintGradient.Stop]

    /// A linear gradient from `start` to `end`, its colors square to the
    /// way between, once `t` has moved it: as a gradient of the same kind,
    /// since its value is still linear across the plane, but square to
    /// the transpose of `t`'s inverse applied to the way, as far along as
    /// one length of it reaches. Nil when it has no direction or `t` no
    /// area.
    static func squared(_ start: CGPoint, _ end: CGPoint, through t: CGAffineTransform) -> (start: CGPoint, end: CGPoint)? {
        let n = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let n2 = Double(n.dx * n.dx + n.dy * n.dy)
        guard n2 > 1e-18, t.a * t.d - t.b * t.c != 0 else { return nil }
        let inverse = CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: 0, ty: 0).inverted()
        let gx = Double(inverse.a * n.dx + inverse.b * n.dy) / n2, gy = Double(inverse.c * n.dx + inverse.d * n.dy) / n2
        let g2 = gx * gx + gy * gy
        guard g2 > 1e-18, g2.isFinite else { return nil }
        let from = start.applying(t)
        return (from, CGPoint(x: Double(from.x) + gx / g2, y: Double(from.y) + gy / g2))
    }

    /// Its numbers, for the drawing's fingerprint and the project file.
    var numbers: [Double] {
        var values = [radial ? 1 : 0, start.x, start.y, end.x, end.y, axes.a, axes.b, axes.c, axes.d, focal.x, focal.y].map { Double($0) }
        for stop in stops { values += stop.color + [stop.location] }
        return values
    }

    /// The gradient placed by `t` (from the canvas to the frame's pixels),
    /// laid out on `bounds` as the app lays out a shape's. Nil when it has
    /// no direction or size, or no `bounds`.
    func paint(_ t: CGAffineTransform, on bounds: CGRect) -> GradientPaint? {
        guard bounds.width > 0, bounds.height > 0, stops.count >= 2 else { return nil }
        func share(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - bounds.minX) / bounds.width, y: (p.y - bounds.minY) / bounds.height)
        }
        let linear = CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: 0, ty: 0)
        let gradient: PaintGradient
        if radial {
            // The ellipse's axes once placed, from its matrix's singular
            // values: the longer one is the way it reaches, the shorter
            // its aspect.
            let m = axes.concatenating(linear)
            let p = Double(m.a * m.a + m.c * m.c), q = Double(m.a * m.b + m.c * m.d), r = Double(m.b * m.b + m.d * m.d)
            let mean = (p + r) / 2, spread = ((p - r) * (p - r) / 4 + q * q).squareRoot()
            let major = (mean + spread).squareRoot(), minor = max(0, mean - spread).squareRoot()
            guard major > 1e-9 else { return nil }
            // The longer axis's direction, from the eigenvector of
            // M Mᵀ for its larger eigenvalue.
            var direction = abs(q) > 1e-12 ? CGVector(dx: mean + spread - r, dy: q) : (p >= r ? CGVector(dx: 1, dy: 0) : CGVector(dx: 0, dy: 1))
            let length = (Double(direction.dx * direction.dx + direction.dy * direction.dy)).squareRoot()
            direction = CGVector(dx: Double(direction.dx) / length * major, dy: Double(direction.dy) / length * major)
            let center = start.applying(t), aspect = minor / major
            let local = CGAffineTransform(translationX: center.x, y: center.y)
                .rotated(by: atan2(direction.dy, direction.dx))
                .scaledBy(x: 1, y: max(aspect, 1e-9))
            let f = focal.applying(t).applying(local.inverted())
            gradient = PaintGradient(
                start: share(center), end: share(CGPoint(x: center.x + direction.dx, y: center.y + direction.dy)),
                focal: CGPoint(x: Double(f.x) / major, y: Double(f.y) / major), aspect: aspect, stops: stops
            )
        } else {
            guard let placed = Self.squared(start, end, through: t) else { return nil }
            gradient = PaintGradient(start: share(placed.start), end: share(placed.end), stops: stops)
        }
        let style = PaintStyle(kind: radial ? .radial : .linear, repeats: spread, blend: .values, space: .item)
        return GradientPaint(fill: GradientFill(gradient: gradient, style: style), bounds: bounds)
    }
}

/// An outline made only of moves, lines, cubic curves and closes, in
/// absolute coordinates: what an SVG's paths, shapes, arcs and quadratic
/// curves all come to. Saved as path data (`text`), which `init(text:)`
/// reads back.
struct VectorPath: Equatable, Sendable {
    enum Element: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    var elements: [Element] = []

    init(_ elements: [Element] = []) {
        self.elements = elements
    }

    /// `path`'s elements, its quadratic curves as cubics.
    init(_ path: CGPath) {
        var elements: [Element] = []
        var current = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { pointer in
            let element = pointer.pointee, p = element.points
            switch element.type {
            case .moveToPoint:
                elements.append(.move(p[0]))
                current = p[0]
                start = p[0]
            case .addLineToPoint:
                elements.append(.line(p[0]))
                current = p[0]
            case .addQuadCurveToPoint:
                let q = p[0], end = p[1]
                elements.append(.curve(
                    CGPoint(x: current.x + 2 / 3 * (q.x - current.x), y: current.y + 2 / 3 * (q.y - current.y)),
                    CGPoint(x: end.x + 2 / 3 * (q.x - end.x), y: end.y + 2 / 3 * (q.y - end.y)), end
                ))
                current = end
            case .addCurveToPoint:
                elements.append(.curve(p[0], p[1], p[2]))
                current = p[2]
            case .closeSubpath:
                elements.append(.close)
                current = start
            @unknown default:
                break
            }
        }
        self.elements = elements
    }

    var cgPath: CGPath {
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .curve(let c1, let c2, let p): path.addCurve(to: p, control1: c1, control2: c2)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    /// As SVG path data, absolute, with as few digits as keep it to a
    /// thousandth of a unit.
    var text: String {
        func n(_ value: CGFloat) -> String {
            let rounded = (Double(value) * 1000).rounded() / 1000
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        }
        func p(_ point: CGPoint) -> String { n(point.x) + " " + n(point.y) }
        return elements.map { element in
            switch element {
            case .move(let a): "M" + p(a)
            case .line(let a): "L" + p(a)
            case .curve(let a, let b, let c): "C" + p(a) + " " + p(b) + " " + p(c)
            case .close: "Z"
            }
        }.joined()
    }

    /// Reads what `text` wrote: M, L, C and Z with absolute numbers. Nil
    /// for anything else, or a number that isn't finite.
    init?(text: String) {
        var elements: [Element] = []
        var scanner = PathNumbers(text)
        while let command = scanner.command() {
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return CGPoint(x: x, y: y)
            }
            switch command {
            case "M": guard let a = point() else { return nil }; elements.append(.move(a))
            case "L": guard let a = point() else { return nil }; elements.append(.line(a))
            case "C":
                guard let a = point(), let b = point(), let c = point() else { return nil }
                elements.append(.curve(a, b, c))
            case "Z": elements.append(.close)
            default: return nil
            }
        }
        guard scanner.atEnd else { return nil }
        self.elements = elements
    }
}

/// Reads the commands and numbers of SVG path data, as written in a file
/// (`1.5-2e3.4`, `.5.5`, flags with nothing between them) or by
/// `VectorPath.text`.
struct PathNumbers {
    private let bytes: [UInt8]
    private var index = 0

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    var atEnd: Bool {
        var i = index
        while i < bytes.count, Self.isSpace(bytes[i]) { i += 1 }
        return i >= bytes.count
    }

    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 || b == 12 || b == 44 }

    private mutating func skipSpace() {
        while index < bytes.count, Self.isSpace(bytes[index]) { index += 1 }
    }

    /// The next command letter, if what comes next is one.
    mutating func command() -> Character? {
        skipSpace()
        guard index < bytes.count else { return nil }
        let b = bytes[index]
        guard (b >= 65 && b <= 90) || (b >= 97 && b <= 122), b != 101, b != 69 else { return nil }
        index += 1
        return Character(UnicodeScalar(b))
    }

    /// Whether a number comes next, rather than a command or the end.
    mutating func hasNumber() -> Bool {
        skipSpace()
        guard index < bytes.count else { return false }
        let b = bytes[index]
        return (b >= 48 && b <= 57) || b == 45 || b == 43 || b == 46
    }

    /// An arc's flag: a single 0 or 1, which may run into what follows.
    mutating func flag() -> Bool? {
        skipSpace()
        guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else { return nil }
        defer { index += 1 }
        return bytes[index] == 49
    }

    mutating func number() -> Double? {
        skipSpace()
        let start = index
        if index < bytes.count, bytes[index] == 45 || bytes[index] == 43 { index += 1 }
        var digits = 0
        while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 { index += 1; digits += 1 }
        if index < bytes.count, bytes[index] == 46 {
            index += 1
            while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 { index += 1; digits += 1 }
        }
        guard digits > 0 else {
            index = start
            return nil
        }
        if index < bytes.count, bytes[index] == 101 || bytes[index] == 69 {
            var e = index + 1
            if e < bytes.count, bytes[e] == 45 || bytes[e] == 43 { e += 1 }
            if e < bytes.count, bytes[e] >= 48, bytes[e] <= 57 {
                while e < bytes.count, bytes[e] >= 48, bytes[e] <= 57 { e += 1 }
                index = e
            }
        }
        guard let text = String(bytes: bytes[start..<index], encoding: .ascii), let value = Double(text), value.isFinite else {
            index = start
            return nil
        }
        return value
    }
}
