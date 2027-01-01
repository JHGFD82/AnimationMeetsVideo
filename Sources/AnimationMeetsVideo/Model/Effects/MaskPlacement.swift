import CoreGraphics
import CoreMedia
import Foundation

/// A Path Mask's Position, Scale and Rotation at a moment: the whole mask
/// moved, sized and turned about the middle of its path, over whatever its
/// path's own keyframes do (docs/mask-path-keyframes.md, "Moving the whole
/// mask"). Plain numbers, for the Keyframe Designer to drive.
struct MaskPlacement: Equatable, Sendable {
    var offset = CGVector.zero
    /// 1 is its own size.
    var scale = CGSize(width: 1, height: 1)
    /// Degrees, clockwise.
    var rotation = 0.0

    /// The effect kinds that have one, and its controls.
    static let controls: [ControlKind] = [.maskPosition, .maskScale, .maskRotation]

    var isIdentity: Bool { self == MaskPlacement() }

    /// The scale and the turn, about nothing.
    private var linear: CGAffineTransform {
        CGAffineTransform(scaleX: scale.width, y: scale.height).concatenating(CGAffineTransform(rotationAngle: rotation * .pi / 180))
    }

    /// What it makes of a path whose middle is `middle`.
    func transform(about middle: CGPoint) -> CGAffineTransform {
        isIdentity ? .identity : CGAffineTransform(translationX: -middle.x, y: -middle.y).concatenating(linear)
            .concatenating(CGAffineTransform(translationX: middle.x + offset.dx, y: middle.y + offset.dy))
    }

    func placing(_ path: FreePath) -> FreePath { isIdentity ? path : path.applying(transform(about: path.middle)) }

    /// The path this places as `placed`; nil at a scale of nothing.
    func unplacing(_ placed: FreePath) -> FreePath? {
        if isIdentity { return placed }
        guard abs(scale.width * scale.height) > 1e-12 else { return nil }
        // Placed about any middle, it is off by how far that is from its own.
        let about = placed.middle
        return settled(placed.applying(transform(about: about).inverted()), from: about)
    }

    /// `path`, edited where it was placed about `middle`, moved so that about
    /// the middle it has now it shows where the edit put it: moving one point
    /// moves the middle, and would take the rest along.
    func settled(_ path: FreePath, from middle: CGPoint) -> FreePath {
        guard !isIdentity, abs(scale.width * scale.height) > 1e-12 else { return path }
        let back = linear.inverted(), now = path.middle
        /// What the scale and turn leave of a move once undone.
        func left(_ x: CGFloat, _ y: CGFloat) -> CGVector {
            let undone = CGPoint(x: x, y: y).applying(back)
            return CGVector(dx: x - undone.x, dy: y - undone.y)
        }
        let from = left(middle.x, middle.y)
        let to = CGPoint(x: now.x - from.dx, y: now.y - from.dy).applying(linear)
        let move = left(to.x - middle.x, to.y - middle.y)
        guard hypot(move.dx, move.dy) > 1e-6 else { return path }
        return path.applying(CGAffineTransform(translationX: move.dx, y: move.dy))
    }
}

extension FreePath {
    /// The middle of the box round its outline: the same however many points
    /// draw it.
    var middle: CGPoint {
        let box = cgPath().boundingBoxOfPath
        return box.isNull ? vertices.first?.point ?? .zero : CGPoint(x: box.midX, y: box.midY)
    }
}

extension Effect {
    /// Its Position, Scale and Rotation at source time `time`; none for
    /// anything but a Path Mask.
    func maskPlacement(at time: CMTime) -> MaskPlacement {
        guard kind == .pathMask else { return MaskPlacement() }
        func values(_ kind: ControlKind) -> [Double]? {
            guard let control = control(kind), control.enabled, case let values = control.values(at: time), values.count == kind.defaultValues.count,
                  values.allSatisfy(\.isFinite)
            else { return nil }
            return values
        }
        var placement = MaskPlacement()
        if let position = values(.maskPosition) { placement.offset = CGVector(dx: position[0], dy: position[1]) }
        if let scale = values(.maskScale) { placement.scale = CGSize(width: scale[0] / 100, height: scale[1] / 100) }
        if let rotation = values(.maskRotation) { placement.rotation = rotation[0] }
        return placement
    }

    /// The outline of a mask's path at `time`, where its Position, Scale and
    /// Rotation have it.
    func placedMaskPath(at time: CMTime) -> FreePath? {
        control(.path).map { maskPlacement(at: time).placing($0.freePath(at: time)) }
    }

    /// Settles an edit of its path at `time`, made where it was placed about
    /// `middle` (`MaskPlacement.settled`).
    mutating func settlePath(from middle: CGPoint, at time: CMTime) {
        let placement = maskPlacement(at: time)
        guard !placement.isIdentity, let control = control(.path) else { return }
        // An edit of every keyframe made none here.
        guard !control.isAnimated || control.number.keyframe(at: time) != nil else { return }
        let path = control.freePath(at: time), settled = placement.settled(path, from: middle)
        guard settled != path else { return }
        changeControl(.path) { $0.setPath(settled, at: time) }
    }
}
