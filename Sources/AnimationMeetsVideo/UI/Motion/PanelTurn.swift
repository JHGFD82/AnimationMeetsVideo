import AppKit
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
        let cube: PanelCube
        /// It ends once the cube has come round and the panel under it
        /// shows the tab picked, whichever is later.
        var hasComeRound = false
        var isDrawn = false

        init(from: AnyHashable, to: AnyHashable, move: StageMove, start: Double, end: Double, cube: PanelCube) {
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
    ///
    /// The cube sets off before the change: drawing the tab picked takes
    /// most of the time a click does, and holds the main thread, while the
    /// render server goes on turning the cube.
    func go<Tab: Hashable>(from old: Tab, to new: Tab, among tabs: [Tab], on stage: MotionStage?, change: () -> Void) {
        guard old != new else { return change() }
        if let turn, !turn.move.isEnded {
            if turn.from == AnyHashable(new), turn.to == AnyHashable(old) {
                return turnBack(turn, on: stage, change)
            }
            turn.move.end()
        }
        turn = nil
        guard let stage, stage.isReady, let first = tabs.firstIndex(of: old), let last = tabs.firstIndex(of: new),
              let before = stage.picture(of: content), let move = stage.begin(in: before.frame)
        else { return change() }
        let shape = CubeTurn(width: before.frame.width, isForward: last > first)
        run(Turn(from: old, to: new, move: move, start: 0, end: shape.end, cube: PanelCube(shape, before: before, on: move)),
            from: 0, in: Design.Motion.stageDuration, on: stage, change)
    }

    private func run(_ turn: Turn, from angle: Double, in duration: TimeInterval, on stage: MotionStage?, _ change: () -> Void) {
        self.turn = turn
        turn.move.run(duration) {
            turn.cube.glide(from: angle, to: turn.end)
        } then: { [weak self] in
            turn.hasComeRound = true
            self?.endIfDone(turn)
        }
        // Now, and not once this turn of the run loop ends, after the change.
        CATransaction.flush()
        change()
        MotionStage.afterUpdate { [weak self, weak stage] in
            // Unless it is turning back by now, or to another tab.
            guard let self, self.turn === turn, !turn.move.isEnded else { return }
            turn.isDrawn = true
            if !turn.hasComeRound, !turn.cube.isWhole, turn.end != 0, let after = stage?.picture(of: turn.move.frame) {
                turn.cube.show(after)
            }
            self.endIfDone(turn)
        }
    }

    private func endIfDone(_ turn: Turn) {
        if self.turn === turn, turn.hasComeRound, turn.isDrawn { turn.move.end() }
    }

    /// Back to the tab the turn came from, in as much time as it is far.
    private func turnBack(_ turn: Turn, on stage: MotionStage?, _ change: () -> Void) {
        let angle = turn.cube.shownAngle ?? turn.start
        let back = Turn(from: turn.to, to: turn.from, move: turn.move, start: turn.end, end: turn.start, cube: turn.cube)
        let left = abs(angle - back.end) / abs(back.end - back.start)
        run(back, from: angle, in: Design.Motion.stageDuration * max(0.2, left), on: stage, change)
    }
}

/// The cube itself: a panel's picture on one side and the picture of what
/// it turns to on the next, in a move's layer. That side is as plain as an
/// empty panel until there is a picture of it.
@MainActor
final class PanelCube {
    private let shape: CubeTurn
    private let box = CATransformLayer()
    /// The dark over each side, and how dark it is before the turn and after.
    private var shades: [(layer: CALayer, start: Double, end: Double)] = []
    /// The side it turns to.
    private let next = CALayer()
    private let move: StageMove
    /// Whether both sides have their pictures.
    private(set) var isWhole = false

    init(_ shape: CubeTurn, before: StagePicture, on move: StageMove) {
        self.shape = shape
        self.move = move
        let size = before.frame.size
        MotionStage.still {
            move.layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            move.layer.sublayerTransform = shape.camera
            box.bounds = CGRect(origin: .zero, size: size)
            box.position = CGPoint(x: size.width / 2, y: size.height / 2)
            move.layer.addSublayer(box)
            next.backgroundColor = NSColor(Design.Surface.base.color).cgColor
            for (side, place, start, end) in [(move.face(before), shape.outgoing, 0, CubeTurn.shade), (next, shape.incoming, CubeTurn.shade, 0)] {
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

    /// Puts `after` on the side it turns to, coming up quickly on one that
    /// may be in sight already.
    func show(_ after: StagePicture) {
        isWhole = true
        MotionStage.still {
            let face = move.face(after)
            face.bounds = next.bounds
            face.position = CGPoint(x: next.bounds.midX, y: next.bounds.midY)
            // Under the side's shade.
            next.insertSublayer(face, at: 0)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = Self.fade
            face.add(fade, forKey: "opacity")
        }
    }

    /// How long a picture takes to come up, in seconds.
    private static let fade: TimeInterval = 0.08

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
