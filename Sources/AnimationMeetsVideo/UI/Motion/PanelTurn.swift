import QuartzCore
import SwiftUI

/// Turns a panel like a cube to the tab picked (docs/interface-motion.md,
/// "Panels turn"). One for each panel, which keeps it, tells it where the
/// panel and its tabs are, and changes tabs through it.
///
/// The tab bar stays still: it is what was clicked, and may be again. A
/// tab picked while the panel turns is shown at once like any other; going
/// back to the one it came from turns it back from where it is.
@MainActor
final class PanelTurn {
    /// The panel, and the tab bar along its top, in the window.
    var panel = CGRect.null
    var bar = CGRect.null

    /// What turns: the panel under its tab bar.
    private var content: CGRect {
        guard !panel.isNull, !bar.isNull else { return .null }
        return CGRect(x: panel.minX, y: bar.maxY, width: panel.width, height: max(0, panel.maxY - bar.maxY))
    }

    /// A turn from one of the panel's tabs to another.
    private final class Turn {
        let from: AnyHashable
        let to: AnyHashable
        let move: StageMove
        /// How far the cube is turned for each of the two.
        let start: Double
        let end: Double
        /// Nil until the tab picked is drawn.
        var cube: PanelCube?

        init(from: AnyHashable, to: AnyHashable, move: StageMove, start: Double, end: Double, cube: PanelCube? = nil) {
            self.from = from
            self.to = to
            self.move = move
            self.start = start
            self.end = end
            self.cube = cube
        }
    }

    private var turn: Turn?

    /// Whether the panel is turning.
    var isTurning: Bool { turn.map { !$0.move.isEnded } ?? false }

    /// Goes from `old` to `new`, of `tabs` in the order they are in the bar,
    /// by `change`, which is always done, and at once. Called where the tab
    /// is picked, not as the panel redraws.
    func go<Tab: Hashable>(from old: Tab, to new: Tab, among tabs: [Tab], on stage: MotionStage?, change: () -> Void) {
        guard old != new else { return change() }
        if let turn, !turn.move.isEnded {
            if turn.from == AnyHashable(new), turn.to == AnyHashable(old), let cube = turn.cube {
                change()
                return turnBack(turn, cube)
            }
            turn.move.end()
        }
        turn = nil
        guard let stage, stage.isReady, let first = tabs.firstIndex(of: old), let last = tabs.firstIndex(of: new),
              let before = stage.picture(of: content), let move = stage.begin(in: before.frame)
        else { return change() }
        let shape = CubeTurn(width: before.frame.width, isForward: last > first)
        let turn = Turn(from: old, to: new, move: move, start: 0, end: shape.end)
        self.turn = turn
        let cover = move.face(before)
        MotionStage.still {
            cover.position = CGPoint(x: before.frame.width / 2, y: before.frame.height / 2)
            move.layer.addSublayer(cover)
        }
        change()
        MotionStage.afterUpdate { [weak self, weak stage] in
            guard !move.isEnded else { return }
            guard let self, let after = stage?.picture(of: before.frame) else { return move.end() }
            let cube = PanelCube(shape, before: before, after: after, on: move)
            MotionStage.still { cover.removeFromSuperlayer() }
            turn.cube = cube
            self.run(turn, cube, from: turn.start, in: Design.Motion.stageDuration)
        }
    }

    private func run(_ turn: Turn, _ cube: PanelCube, from angle: Double, in duration: TimeInterval) {
        turn.move.run(duration) {
            cube.glide(from: angle, to: turn.end)
        } then: { [weak self] in
            // Unless it is turning back by now.
            if self?.turn === turn { turn.move.end() }
        }
    }

    /// Back to the tab the turn came from, in as much time as it is far.
    private func turnBack(_ turn: Turn, _ cube: PanelCube) {
        let angle = cube.shownAngle ?? turn.end
        let back = Turn(from: turn.to, to: turn.from, move: turn.move, start: turn.end, end: turn.start, cube: cube)
        self.turn = back
        let left = abs(angle - back.end) / abs(back.end - back.start)
        run(back, cube, from: angle, in: Design.Motion.stageDuration * max(0.2, left))
    }
}

/// The cube itself: a panel's picture on one side and the picture of what
/// it turns to on the next, in a move's layer.
@MainActor
final class PanelCube {
    private let shape: CubeTurn
    private let box = CATransformLayer()
    /// The dark over each side, and how dark it is before the turn and after.
    private var shades: [(layer: CALayer, start: Double, end: Double)] = []

    init(_ shape: CubeTurn, before: StagePicture, after: StagePicture, on move: StageMove) {
        self.shape = shape
        let size = before.frame.size
        MotionStage.still {
            move.layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            move.layer.sublayerTransform = shape.camera
            box.bounds = CGRect(origin: .zero, size: size)
            box.position = CGPoint(x: size.width / 2, y: size.height / 2)
            move.layer.addSublayer(box)
            for (picture, place, start, end) in [(before, shape.outgoing, 0, CubeTurn.shade), (after, shape.incoming, CubeTurn.shade, 0)] {
                let side = move.face(picture)
                side.bounds = box.bounds
                side.position = box.position
                side.transform = place
                side.isDoubleSided = false
                let shade = CALayer()
                shade.frame = side.bounds
                shade.backgroundColor = CGColor(gray: 0, alpha: 1)
                shade.opacity = Float(start)
                side.addSublayer(shade)
                box.addSublayer(side)
                shades.append((shade, start, end))
            }
        }
    }

    /// Turns from one angle to another in the time of the move it is called
    /// in (`StageMove.run`), each side darker the further it is turned away.
    func glide(from: Double, to: Double) {
        box.glide(Self.rotation, from: from, to: to)
        for shade in shades {
            shade.layer.glide("opacity", from: self.shade(shade, at: from), to: self.shade(shade, at: to))
        }
    }

    /// Stands turned by `angle`, still.
    func stand(at angle: Double) {
        MotionStage.still {
            box.setValue(angle, forKeyPath: Self.rotation)
            for shade in shades { shade.layer.opacity = Float(self.shade(shade, at: angle)) }
        }
    }

    /// How far it is turned on screen now; nil before it is there.
    var shownAngle: Double? { box.presentation()?.value(forKeyPath: Self.rotation) as? Double }

    private static let rotation = "transform.rotation.y"

    private func shade(_ shade: (layer: CALayer, start: Double, end: Double), at angle: Double) -> Double {
        shade.start + (shade.end - shade.start) * angle / shape.end
    }
}

extension View {
    /// Tells `turn` where the panel this is is.
    func turned(by turn: PanelTurn) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { turn.panel = $0 }
    }

    /// Tells `turn` where the panel's tab bar, which stays still, is.
    func tabBar(of turn: PanelTurn) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { turn.bar = $0 }
    }
}
