import CoreGraphics
import Foundation

/// A place in the frame that meets another: a point, or a line through a
/// point (an edge, a middle line, a guide). In frame pixels.
struct SnapFeature: Equatable, Sendable {
    /// The point; for a line, its middle.
    var place: CGPoint
    /// For a line, square to it and one long; nil for a point.
    var normal: CGVector?
    /// A line's ends as it is drawn; a point's place twice.
    var ends: [CGPoint]
    /// Whether a point catches on a line only between its ends: an edge at
    /// an angle, which says little about places far along it. One that is
    /// level or upright catches all the way across.
    var isLimited = false
    /// What it is, for the label of a drag that caught on it: "Left Edge
    /// of Leaf".
    var name: String

    static func point(_ place: CGPoint, name: String) -> SnapFeature {
        SnapFeature(place: place, normal: nil, ends: [place, place], name: name)
    }

    static func line(from a: CGPoint, to b: CGPoint, name: String) -> SnapFeature {
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        guard length > 1e-9 else { return .point(middle, name: name) }
        let normal = CGVector(dx: -dy / length, dy: dx / length)
        return SnapFeature(
            place: middle, normal: normal, ends: [a, b],
            isLimited: abs(normal.dx) > 1e-9 && abs(normal.dy) > 1e-9, name: name
        )
    }

    /// The places of a box to snap by: its corners, the middles of its
    /// edges and its center, its edges, and with `middleLines` the two
    /// lines through its center. `corners` go round from the top left.
    static func box(_ corners: [CGPoint], name: String?, middleLines: Bool = false) -> [SnapFeature] {
        guard corners.count == 4 else { return [] }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        func named(_ part: String) -> String { name.map { "\(part) of \($0)" } ?? part }
        let edges = [("Top Edge", 0, 1), ("Right Edge", 1, 2), ("Bottom Edge", 2, 3), ("Left Edge", 3, 0)]
        let middles = edges.map { middle(corners[$0.1], corners[$0.2]) }
        let center = middle(corners[0], corners[2])
        var features = zip(corners, [BoxPoint.topLeft, .topRight, .bottomRight, .bottomLeft]).map { SnapFeature.point($0, name: named($1.name)) }
        features += zip(edges, middles).map { .point($1, name: named("Middle of \($0.0)")) }
        features.append(.point(center, name: named("Center")))
        features += edges.map { .line(from: corners[$0.1], to: corners[$0.2], name: named($0.0)) }
        if middleLines {
            features.append(.line(from: middles[0], to: middles[2], name: named("Center")))
            features.append(.line(from: middles[3], to: middles[1], name: named("Center")))
        }
        // A box with no width has edges with no length.
        return features
    }

    /// The feature where `move` takes it.
    func applying(_ move: CGAffineTransform) -> SnapFeature {
        guard normal != nil else { return .point(place.applying(move), name: name) }
        var moved = SnapFeature.line(from: ends[0].applying(move), to: ends[1].applying(move), name: name)
        moved.isLimited = isLimited
        return moved
    }
}

/// A feature a drag moves, and how: for one pixel more of the drag across
/// and down.
struct MovingFeature: Equatable, Sendable {
    var feature: SnapFeature
    var across = CGVector(dx: 1, dy: 0)
    var down = CGVector(dx: 0, dy: 1)

    /// Where the feature is once the drag has gone `d` further.
    func place(after d: CGVector) -> CGPoint {
        CGPoint(
            x: feature.place.x + across.dx * d.dx + down.dx * d.dy,
            y: feature.place.y + across.dy * d.dx + down.dy * d.dy
        )
    }
}

/// One of the art's other instances, as the move that makes it: the
/// dragged art's own image there moves as it does.
struct SnapImage: Equatable, Sendable {
    var move: CGAffineTransform
    /// "next instance".
    var name: String
}

/// A line drawn while a drag is caught, with what it caught on.
struct SnapMark: Equatable, Sendable {
    var from: CGPoint
    var to: CGPoint
    var name: String
}

/// Where a drag near something it can line up with goes.
struct SpatialSnap: Equatable, Sendable {
    /// How much further the drag goes.
    var correction: CGVector
    var marks: [SnapMark]
    /// The dragged features and the images of the art they met, for a
    /// Join: indices into the features and the images given.
    var joined: [(moving: Int, image: Int, of: Int)] = []

    static func == (a: SpatialSnap, b: SpatialSnap) -> Bool {
        a.correction == b.correction && a.marks == b.marks && a.joined.elementsEqual(b.joined, by: ==)
    }
}

/// Snapping in the plane (docs/viewer-handles.md, "Snapping"): from the
/// places a drag moves and the places they can meet to a correction of the
/// drag.
///
/// Every meeting is a linear equation in the correction `d`. A feature at
/// `f` moves at the rate `J`, so it meets a point `q` when `f + Jd = q` and
/// a line when that holds square to the line. For the dragged art's own
/// image under a move `g` with the turn `R`, both sides move, and it is
/// `(J − RK)d = g(h) − f` for features `f` and `h` moving at `J` and `K`:
/// one point for a turn, a line or never for a mirror or a glide, never
/// for a slide. A drag held to a line (a proportional scale, Shift) has
/// rates that say so, so it needs no case of its own.
enum SpatialSnapping {
    /// How near a drag catches, in view points: the anchor's own.
    static let reach = TransformHandles.anchorCatch
    /// How near two places must be to count as met where the drag can't
    /// bring them nearer, in pixels.
    private static let met = 0.01
    /// The most targets a drag looks at.
    static let limit = 1000

    private struct Meeting {
        var moving: Int
        /// Nil for a target that stays.
        var image: (index: Int, of: Int)?
        var target: SnapFeature
        /// Rows of the equations: a·d = b. Two for a point.
        var rows: [(a: CGVector, b: Double)]
        var correction: CGVector
        var distance: Double
    }

    /// The correction that brings one of `moving` onto a target within
    /// `reach` pixels of the drag, or nil. A point wins over a line, two
    /// lines that cross make a point, and among the equally near the art's
    /// own images win, then the targets given first.
    static func snap(_ moving: [MovingFeature], to targets: [SnapFeature], images: [SnapImage] = [], reach: Double) -> SpatialSnap? {
        var points: [Meeting] = [], lines: [Meeting] = []
        func add(_ meeting: Meeting?) {
            guard let meeting else { return }
            if meeting.rows.count == 2 { points.append(meeting) } else { lines.append(meeting) }
        }
        for (imageIndex, image) in images.enumerated() {
            for f in moving.indices {
                for h in moving.indices {
                    add(meeting(f, moving[f], image: (imageIndex, h), of: moving[h], under: image, reach: reach))
                }
            }
        }
        for target in targets {
            for index in moving.indices {
                add(meeting(index, moving[index], target: target, reach: reach))
            }
        }
        func nearest(_ meetings: [Meeting]) -> Meeting? { meetings.min { $0.distance < $1.distance - 1e-6 } }

        var point = nearest(points).map { ([$0], $0.correction, $0.distance) }
        if let first = nearest(lines) {
            // The nearest line, and the nearest that crosses it.
            var crossing: ([Meeting], CGVector, Double)?
            for second in lines.sorted(by: { $0.distance < $1.distance }) {
                guard let d = solve(first.rows[0], second.rows[0]) else { continue }
                let pair = [first, second]
                guard pair.allSatisfy({ isWithinLimits($0, moving[$0.moving], d) }) else { continue }
                crossing = (pair, d, Double(hypot(d.dx, d.dy)))
                break
            }
            if let crossing, point.map({ crossing.2 < $0.2 - 1e-6 }) ?? true { point = crossing }
            if point == nil { point = ([first], first.correction, first.distance) }
        }
        guard let (meetings, correction, _) = point else { return nil }
        return SpatialSnap(
            correction: correction, marks: meetings.map { mark($0, moving, images, correction) },
            joined: meetings.compactMap { meeting in meeting.image.map { (meeting.moving, $0.index, $0.of) } }
        )
    }

    // MARK: Meetings

    private static func meeting(_ index: Int, _ moving: MovingFeature, target: SnapFeature, reach: Double) -> Meeting? {
        meeting(index, moving, image: nil, target: target, targetAcross: .zero, targetDown: .zero, reach: reach)
    }

    private static func meeting(
        _ index: Int, _ moving: MovingFeature, image: (Int, Int), of other: MovingFeature, under g: SnapImage, reach: Double
    ) -> Meeting? {
        let m = g.move
        func turned(_ v: CGVector) -> CGVector { CGVector(dx: m.a * v.dx + m.c * v.dy, dy: m.b * v.dx + m.d * v.dy) }
        return meeting(
            index, moving, image: image, target: other.feature.applying(m),
            targetAcross: turned(other.across), targetDown: turned(other.down), reach: reach
        )
    }

    private static func meeting(
        _ index: Int, _ moving: MovingFeature, image: (Int, Int)?, target: SnapFeature,
        targetAcross: CGVector, targetDown: CGVector, reach: Double
    ) -> Meeting? {
        let across = CGVector(dx: moving.across.dx - targetAcross.dx, dy: moving.across.dy - targetAcross.dy)
        let down = CGVector(dx: moving.down.dx - targetDown.dx, dy: moving.down.dy - targetDown.dy)
        let gap = CGVector(dx: target.place.x - moving.feature.place.x, dy: target.place.y - moving.feature.place.y)
        let rows: [(a: CGVector, b: Double)]
        let correction: CGVector
        if let normal = target.normal {
            // An edge meets only a line it is along.
            if let own = moving.feature.normal, abs(own.dx * normal.dy - own.dy * normal.dx) > 1e-6 { return nil }
            let a = CGVector(dx: dot(across, normal), dy: dot(down, normal)), b = Double(dot(gap, normal))
            let length = Double(dot(a, a))
            // The drag hardly moves it, or not at all, across the line.
            guard length > 1e-6 else { return nil }
            rows = [(a, b)]
            correction = a * CGFloat(b / length)
        } else {
            guard moving.feature.normal == nil else { return nil }
            let x = (a: CGVector(dx: across.dx, dy: down.dx), b: Double(gap.dx))
            let y = (a: CGVector(dx: across.dy, dy: down.dy), b: Double(gap.dy))
            if let d = solve(x, y) {
                rows = [x, y]
                correction = d
            } else {
                // Held to a line, or meeting its image across a mirror: it
                // meets the point if the line runs through it.
                let row = dot(x.a, x.a) >= dot(y.a, y.a) ? x : y
                let length = Double(dot(row.a, row.a))
                guard length > 1e-6 else { return nil }
                let d = row.a * CGFloat(row.b / length)
                guard abs(Double(dot(x.a, d)) - x.b) < met, abs(Double(dot(y.a, d)) - y.b) < met else { return nil }
                rows = [row]
                correction = d
            }
        }
        let distance = Double(hypot(correction.dx, correction.dy))
        guard distance <= reach else { return nil }
        let meeting = Meeting(moving: index, image: image, target: target, rows: rows, correction: correction, distance: distance)
        return isWithinLimits(meeting, moving, correction) ? meeting : nil
    }

    /// Whether a point caught on a limited line is between its ends once
    /// the drag has gone `d` further.
    private static func isWithinLimits(_ meeting: Meeting, _ moving: MovingFeature, _ d: CGVector) -> Bool {
        let target = meeting.target
        guard target.isLimited, target.normal != nil, moving.feature.normal == nil, meeting.image == nil else { return true }
        let a = target.ends[0], b = target.ends[1], p = moving.place(after: d)
        let along = CGVector(dx: b.x - a.x, dy: b.y - a.y)
        let t = Double(dot(CGVector(dx: p.x - a.x, dy: p.y - a.y), along) / dot(along, along))
        return t > -1e-6 && t < 1 + 1e-6
    }

    /// The `d` with both a·d = b; nil when the two say the same or can't
    /// both hold.
    private static func solve(_ x: (a: CGVector, b: Double), _ y: (a: CGVector, b: Double)) -> CGVector? {
        let determinant = Double(x.a.dx * y.a.dy - x.a.dy * y.a.dx)
        let size = Double(hypot(x.a.dx, x.a.dy) * hypot(y.a.dx, y.a.dy))
        guard size > 1e-9, abs(determinant) > 1e-3 * size else { return nil }
        return CGVector(
            dx: (x.b * Double(y.a.dy) - y.b * Double(x.a.dy)) / determinant,
            dy: (y.b * Double(x.a.dx) - x.b * Double(y.a.dx)) / determinant
        )
    }

    /// What is drawn for a meeting: the line caught on, as far as what met
    /// it, or a point's place.
    private static func mark(_ meeting: Meeting, _ moving: [MovingFeature], _ images: [SnapImage], _ d: CGVector) -> SnapMark {
        let caught = moving[meeting.moving], place = caught.place(after: d)
        var target = meeting.target, name = target.name
        if let image = meeting.image {
            // The image has moved with the drag.
            let other = moving[image.of], moved = other.place(after: d)
            let shift = CGAffineTransform(translationX: moved.x - other.feature.place.x, y: moved.y - other.feature.place.y)
            target = other.feature.applying(shift).applying(images[image.index].move)
            name = "\(target.name), \(images[image.index].name)"
        }
        guard let normal = target.normal else { return SnapMark(from: place, to: place, name: name) }
        let direction = CGVector(dx: normal.dy, dy: -normal.dx)
        let base = target.ends[0]
        func along(_ p: CGPoint) -> CGFloat { dot(CGVector(dx: p.x - base.x, dy: p.y - base.y), direction) }
        let shift = CGVector(dx: place.x - caught.feature.place.x, dy: place.y - caught.feature.place.y)
        let reached = target.ends.map(along) + caught.feature.ends.map { along(CGPoint(x: $0.x + shift.dx, y: $0.y + shift.dy)) }
        let low = reached.min() ?? 0, high = reached.max() ?? 0
        return SnapMark(
            from: CGPoint(x: base.x + direction.dx * low, y: base.y + direction.dy * low),
            to: CGPoint(x: base.x + direction.dx * high, y: base.y + direction.dy * high), name: name
        )
    }

    private static func dot(_ a: CGVector, _ b: CGVector) -> CGFloat { a.dx * b.dx + a.dy * b.dy }
}
