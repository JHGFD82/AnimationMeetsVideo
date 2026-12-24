import CoreGraphics
import CoreMedia
import Foundation

/// A ripple that shows something at once, to change from there
/// (docs/pattern-ripples.md, "What it does").
enum PatternRippleStart: String, CaseIterable, Identifiable, Sendable {
    case swell, shrink, turn, fade, color

    var id: Self { self }

    var name: String {
        switch self {
        case .swell: "Swell"
        case .shrink: "Shrink"
        case .turn: "Turn"
        case .fade: "Fade"
        case .color: "Color"
        }
    }

    /// The one setting that makes it what it is.
    fileprivate var change: (kind: ControlKind, value: Double) {
        switch self {
        case .swell: (.rippleScale, 120)
        case .shrink: (.rippleScale, 50)
        case .turn: (.rippleTurn, 45)
        case .fade: (.rippleOpacity, 20)
        case .color: (.rippleTintAmount, 80)
        }
    }
}

extension PatternSetup {
    /// A ripple as `start` has it, for this pattern: its waves four of the
    /// wider stride apart, as the Offset shows it, so that they are seen as
    /// waves whatever the cell's size.
    func newRipple(_ start: PatternRippleStart) -> Effect {
        let pattern = resolved(at: .zero), strides = pattern.geometry.strides
        func shown(_ stride: CGVector) -> Double {
            let end = CGPoint(x: stride.dx, y: stride.dy).applying(pattern.offset), start = CGPoint.zero.applying(pattern.offset)
            return Double((end - start).length)
        }
        let widest = max(shown(strides.0), shown(strides.1))
        var ripple = Effect(kind: .patternRipple)
        ripple.changeControl(.rippleLength) { control in
            control.number = AnimatedValue(ComponentValue(values: [ControlKind.rippleLength.clamped((4 * widest).rounded(), index: 0)]))
        }
        ripple.changeControl(start.change.kind) { $0.number = AnimatedValue(ComponentValue(values: [start.change.value])) }
        ripple.name = freeRippleName(start.name)
        return ripple
    }

    /// `name`, or with a number where a ripple has it already.
    func freeRippleName(_ name: String) -> String {
        let taken = Set(ripples.map(\.displayName))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name
    }

    /// The ripples that at some moment open gaps in art that covers the
    /// plane: by making instances smaller, turning or moving them.
    var ripplesThatOpenGaps: [Effect] {
        ripples.filter { ripple in
            ripple.isMade && (ripple.takes(.rippleScale) { $0 < 100 } || ripple.takes(.rippleTurn) { $0 != 0 } || ripple.takes(.rippleMove) { $0 != 0 })
        }
    }

    /// Whether a ripple changes its instances' colors.
    var ripplesColors: Bool {
        ripples.contains { ripple in
            ripple.isMade && (ripple.takes(.rippleTintAmount) { $0 != 0 } || ripple.takes(.rippleHue) { $0 != 0 }
                || ripple.takes(.rippleSaturation) { $0 != 100 } || ripple.takes(.rippleBrightness) { $0 != 100 })
        }
    }

    /// Whether its Offset scrolls while a ripple goes by which instance it
    /// is, and so isn't as it was where the scroll ends.
    var randomScrolls: Bool {
        cell.control(.offsetPosition).map { $0.enabled && $0.isAnimated } == true
            && ripples.contains { $0.isMade && $0.choice(.rippleFrom) == RippleSource.random }
    }
}

extension Effect {
    /// Keeps a ripple's waves in a loop whole, or its end wouldn't meet its
    /// start.
    mutating func roundWaves() {
        guard let control = control(.rippleWaves), let waves = control.number.value.values.first else { return }
        changeControl(.rippleWaves) { $0.number = AnimatedValue(ComponentValue(values: [ControlKind.rippleWaves.clamped(waves, index: 0).rounded()])) }
    }
}

private extension Effect {
    /// Whether it is on, with an Amount above nothing at some moment.
    var isMade: Bool { enabled && takes(.rippleAmount) { $0 > 0 } }

    /// Whether a number of its `kind` is ever as `test` says, set or at a
    /// keyframe.
    func takes(_ kind: ControlKind, _ test: (Double) -> Bool) -> Bool {
        guard let control = control(kind), control.enabled else { return kind.defaultValues.contains(where: test) }
        let values = control.isAnimated ? control.number.keyframes.map(\.value) : [control.number.value]
        return values.contains { $0.values.contains(where: test) }
    }
}

extension EditingProject {
    /// Why a ripple can't be added to a pattern, to say; nil when it can.
    func refusalOfRipple(on pattern: Timeline) -> String? {
        guard pattern.isPattern else { return "Only a pattern has ripples." }
        guard pattern.isOnePicture, shortestLength(of: pattern) == nil else { return nil }
        return "What is in the pattern lasts one frame. Make it longer first."
    }

    /// Adds a ripple after those a pattern has, and gives its ID. A pattern
    /// of one frame gets a second for the waves to go round in.
    @discardableResult
    mutating func addRipple(_ start: PatternRippleStart, toPattern timelineID: UUID) -> UUID? {
        guard let before = timeline(id: timelineID), refusalOfRipple(on: before) == nil else { return nil }
        if before.isOnePicture {
            setLength(ofPattern: timelineID, to: CMTimeMultiply(before.frameDuration, multiplier: Int32(framesInASecond(of: before))))
        }
        var added: UUID?
        editPattern(timelineID) { setup in
            let ripple = setup.newRipple(start)
            setup.ripples.append(ripple)
            added = ripple.id
        }
        return added
    }

    /// Puts a copy of a ripple after it, and gives the copy's ID.
    @discardableResult
    mutating func duplicateRipple(_ id: UUID, ofPattern timelineID: UUID) -> UUID? {
        var made: UUID?
        editPattern(timelineID) { setup in
            guard let index = setup.ripples.firstIndex(id: id) else { return }
            var copy = setup.ripples[index].duplicated()
            copy.name = setup.freeRippleName(copy.displayName)
            setup.ripples.insert(copy, at: index + 1)
            made = copy.id
        }
        return made
    }

    mutating func removeRipple(_ id: UUID, fromPattern timelineID: UUID) {
        editPattern(timelineID) { $0.ripples.removeAll { $0.id == id } }
    }

    /// Moves a ripple to `index` among the pattern's: colors are changed by
    /// one and then the next.
    mutating func moveRipple(_ id: UUID, ofPattern timelineID: UUID, toIndex index: Int) {
        editPattern(timelineID) { setup in
            guard let from = setup.ripples.firstIndex(id: id) else { return }
            let ripple = setup.ripples.remove(at: from)
            setup.ripples.insert(ripple, at: min(max(index, 0), setup.ripples.count))
        }
    }
}
