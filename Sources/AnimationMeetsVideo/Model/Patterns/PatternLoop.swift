import CoreGraphics
import CoreMedia

/// A move of a pattern's Offset that ends where the pattern looks as it did
/// at its start, so that it loops without a jump (docs/pattern-designer.md,
/// "Loops in one click").
enum PatternLoop: CaseIterable, Hashable, Sendable {
    case left, right, up, down, clockwise, counterclockwise

    static let scrolls: [PatternLoop] = [.left, .right, .up, .down]
    static let turns: [PatternLoop] = [.clockwise, .counterclockwise]

    var name: String {
        switch self {
        case .left: "Scroll Left"
        case .right: "Scroll Right"
        case .up: "Scroll Up"
        case .down: "Scroll Down"
        case .clockwise: "Turn Clockwise"
        case .counterclockwise: "Turn Counterclockwise"
        }
    }

    /// The way a scroll goes, as seen, y down; nil for a turn.
    var direction: CGVector? {
        switch self {
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        case .up: CGVector(dx: 0, dy: -1)
        case .down: CGVector(dx: 0, dy: 1)
        case .clockwise, .counterclockwise: nil
        }
    }

    /// Degrees of a turn, y down.
    fileprivate var degrees: Double { self == .counterclockwise ? -360 : 360 }
}

extension PatternGeometry {
    /// The most strides of each kind looked through for one that goes
    /// straight.
    private static let farthest = 12

    /// The shortest slide toward `direction` that leaves the pattern as it
    /// was, colorings and all, once `linear` has scaled and turned it. A stride may go aslant,
    /// as Brick's second does, so several together are tried; where none
    /// goes straight, as with most Leans, it is the stride nearest to it.
    func loopingSlide(toward direction: CGVector, through linear: CGAffineTransform, keeping coloring: ColoringMap = .one) -> CGVector? {
        func seen(_ across: Int, _ down: Int) -> CGVector {
            let slide = slide(across: Double(across), down: Double(down))
            return CGVector(dx: slide.dx * linear.a + slide.dy * linear.c, dy: slide.dx * linear.b + slide.dy * linear.d)
        }
        func along(_ slide: CGVector) -> CGFloat { slide.dx * direction.dx + slide.dy * direction.dy }
        func aside(_ slide: CGVector) -> CGFloat { abs(slide.dx * direction.dy - slide.dy * direction.dx) }

        let range = -Self.farthest...Self.farthest
        let straight = range.flatMap { across in range.filter { coloring.isKept(across: across, down: $0) }.map { seen(across, $0) } }
            .filter { along($0) > 1e-3 && aside($0) < 1e-6 * along($0) }
            .min { along($0) < along($1) }
        if let straight { return straight }
        // Strides and the two between them, either way, or as many of each
        // as the colorings come round in.
        return [(1, 0), (0, 1), (1, 1), (1, -1)].flatMap { across, down in
            let times = (1...coloring.count).first { coloring.isKept(across: across * $0, down: down * $0) } ?? 1
            return [seen(across * times, down * times), seen(-across * times, -down * times)]
        }
            .filter { along($0) > 1e-3 }
            .max { along($0) / $0.length < along($1) / $1.length }
    }
}

extension EditingProject {
    /// Why `loop` can't be set on a pattern, to say; nil when it can.
    func refusal(of loop: PatternLoop, on pattern: Timeline) -> String? {
        guard let setup = pattern.pattern else { return "Only a pattern loops this way." }
        if pattern.isOnePicture, shortestLength(of: pattern) == nil {
            return "What is in the pattern lasts one frame. Make it longer first."
        }
        guard let direction = loop.direction else { return nil }
        // Its strides are then each frame's own, measured from the art.
        if setup.cell.choice(.cellFollowsArt) == OnOff.on { return "The cell follows the art, so a scroll has no one length to go. Turn Follow Art off first." }
        let start = setup.resolved(at: .zero)
        return start.geometry.loopingSlide(toward: direction, through: start.offset, keeping: start.coloring) == nil ? "The Offset\u{2019}s Scale leaves nothing to scroll." : nil
    }

    /// Animates a pattern's Offset by `loop` at a steady speed over the
    /// whole of it, in place of the keyframes its Position (for a scroll)
    /// or Rotation (for a turn) had. A pattern of one frame gets a second
    /// to show it in. The last keyframe is at the pattern's end, a frame
    /// after the last one shown, since it is the first one over again.
    @discardableResult
    mutating func setLoop(_ loop: PatternLoop, onPattern timelineID: UUID) -> Bool {
        guard let before = timeline(id: timelineID), refusal(of: loop, on: before) == nil else { return false }
        if before.isOnePicture {
            setLength(ofPattern: timelineID, to: CMTimeMultiply(before.frameDuration, multiplier: Int32(framesInASecond(of: before))))
        }
        guard let pattern = timeline(id: timelineID), let start = pattern.pattern?.resolved(at: .zero) else { return false }
        let end = pattern.duration
        let kind: ControlKind, change: [Double]
        if let direction = loop.direction {
            guard let slide = start.geometry.loopingSlide(toward: direction, through: start.offset, keeping: start.coloring) else { return false }
            (kind, change) = (.offsetPosition, [Double(slide.dx), Double(slide.dy)])
        } else {
            (kind, change) = (.offsetRotation, [loop.degrees])
        }
        editPattern(timelineID) { setup in
            setup.cell.changeControl(kind) { control in
                control.enabled = true
                let first = control.values(at: .zero)
                let last = zip(first, change).map { $0 + $1 }
                control.number = AnimatedValue(ComponentValue(values: first), keyframes: [
                    Keyframe(time: .zero, value: ComponentValue(values: first)), Keyframe(time: end, value: ComponentValue(values: last)),
                ])
            }
        }
        return true
    }

    /// Takes the keyframes off a pattern's Offset, leaving it as it is in
    /// the first frame.
    mutating func stopLoops(onPattern timelineID: UUID) {
        editPattern(timelineID) { setup in
            for kind in ControlKind.offsetControls {
                setup.cell.changeControl(kind) { $0.number.setAnimated(false, at: .zero) }
            }
        }
    }
}

extension ControlKind {
    static let offsetControls: [ControlKind] = [.offsetPosition, .offsetScale, .offsetRotation]
}

extension PatternSetup {
    var offsetMoves: Bool { ControlKind.offsetControls.contains { cell.control($0)?.isAnimated == true } }

    /// Moves the keyframes at `end`, the pattern's, to its new one. None is
    /// ever shown there, so what is there closes a loop, and would no
    /// longer if it stayed. One with another keyframe in its way stays.
    mutating func moveClosingKeyframes(from end: CMTime, to newEnd: CMTime) {
        changeEffects { effect in
            for control in effect.controls where control.isAnimated {
                let times = control.number.keyframes.map(\.time)
                guard times.count > 1, times.last == end, times[times.count - 2] < newEnd else { continue }
                effect.changeControl(control.kind) { $0.number.moveKeyframe(at: end, to: newEnd) }
            }
        }
    }
}

// MARK: - Staying a loop

extension PatternSetup {
    /// The scroll its Offset makes from its first keyframe to its last, and
    /// how many times over, where that ends with the pattern as it began.
    /// Follow Art is left out of it: the cell is then the one it was set to.
    private var scroll: (loop: PatternLoop, times: Double)? {
        guard let control = cell.control(.offsetPosition), control.enabled, control.number.keyframes.count > 1,
              let first = control.number.keyframes.first?.value.values, let last = control.number.keyframes.last?.value.values,
              first.count == 2, last.count == 2
        else { return nil }
        let moved = CGVector(dx: last[0] - first[0], dy: last[1] - first[1]), length = Double(moved.length)
        guard length > 0.01 else { return nil }
        // Where the nearest stride to two ways is the same, the way it goes
        // more.
        let ways = PatternLoop.scrolls.compactMap { loop in loop.direction.map { (loop, Double(moved.dx * $0.dx + moved.dy * $0.dy)) } }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        for (loop, _) in ways {
            guard let slide = slide(of: loop) else { continue }
            let times = (length / Double(slide.length)).rounded()
            if times >= 1, abs(Double(slide.dx) * times - Double(moved.dx)) < 0.01, abs(Double(slide.dy) * times - Double(moved.dy)) < 0.01 {
                return (loop, times)
            }
        }
        return nil
    }

    private func slide(of loop: PatternLoop) -> CGVector? {
        guard let direction = loop.direction else { return nil }
        let start = resolved(at: .zero)
        return start.geometry.loopingSlide(toward: direction, through: start.offset, keeping: start.coloring)
    }

    /// Makes a scroll that looped in `before` loop again after a change: of
    /// the cell, the layout, the colors, the Offset's Scale or Rotation, or
    /// the scroll's first keyframe. Any other change to the scroll itself is
    /// left as it was made.
    mutating func keepLooping(as before: PatternSetup) {
        guard self != before, let was = before.cell.control(.offsetPosition), let now = cell.control(.offsetPosition), was.number.keyframes.count > 1,
              was.enabled, now.enabled
        else { return }
        if now.number != was.number {
            let old = was.number.keyframes, new = now.number.keyframes
            guard old.count == new.count, old[0].time == new[0].time, old.dropFirst().elementsEqual(new.dropFirst()) else { return }
        }
        guard let scroll = before.scroll, let slide = slide(of: scroll.loop), let first = now.number.keyframes.first?.value.values,
              let last = now.number.keyframes.last
        else { return }
        let end = [first[0] + Double(slide.dx) * scroll.times, first[1] + Double(slide.dy) * scroll.times]
        guard last.value.values != end else { return }
        cell.changeControl(.offsetPosition) { $0.number.set(ComponentValue(values: end), at: last.time) }
    }
}
