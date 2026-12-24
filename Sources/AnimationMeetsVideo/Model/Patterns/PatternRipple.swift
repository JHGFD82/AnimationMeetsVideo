import CoreGraphics
import CoreMedia
import Foundation
import simd

/// Where the waves of a ripple come from (docs/pattern-ripples.md).
enum RippleSource: String, CaseIterable, Sendable {
    /// Rings going out from a point.
    case point
    /// Straight waves going one way.
    case direction
    /// Each instance at a moment of its own.
    case random

    var name: String {
        switch self {
        case .point: "Point"
        case .direction: "Direction"
        case .random: "Random"
        }
    }
}

/// What a pattern's ripples make of one instance: a change in the cell's own
/// directions about its middle, before the layout places it, and one of its
/// colors.
struct InstanceChange: Equatable, Sendable {
    /// Of 1.
    var scale = 1.0
    /// In degrees.
    var turn = 0.0
    var move = CGVector.zero
    /// Of 1.
    var opacity = 1.0
    var color = ColorChange.none

    static let none = InstanceChange()
    /// Past this, instances over one another cost more than they show.
    static let largestScale = 4.0

    /// Whether the instance stays where the layout puts it, at its size.
    var isInPlace: Bool { scale == 1 && turn == 0 && move == .zero }

    /// So much of the change, from none at 0 to all of it at 1.
    func part(_ share: Double) -> InstanceChange {
        guard share != 0 else { return .none }
        guard share != 1 else { return self }
        var part = InstanceChange()
        part.scale = 1 + (scale - 1) * share
        part.turn = turn * share
        part.move = CGVector(dx: move.dx * share, dy: move.dy * share)
        part.opacity = 1 + (opacity - 1) * share
        part.color = color.part(share)
        return part
    }

    /// This change and then `next`. The sizes and moves of several come out
    /// the same in any order; colors are worked on in turn.
    func followed(by next: InstanceChange) -> InstanceChange {
        var both = self
        both.scale = min(max(scale * next.scale, 0), Self.largestScale)
        both.turn += next.turn
        both.move.dx += next.move.dx
        both.move.dy += next.move.dy
        both.opacity *= next.opacity
        if next.color != .none { both.color.matrix = next.color.matrix * color.matrix }
        return both
    }

    /// Applied to the art before the instance's own move, about `middle` of
    /// the cell.
    func matrix(about middle: CGPoint) -> CGAffineTransform {
        guard !isInPlace else { return .identity }
        return CGAffineTransform(translationX: -middle.x, y: -middle.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(rotationAngle: turn * .pi / 180))
            .concatenating(CGAffineTransform(translationX: middle.x + move.dx, y: middle.y + move.dy))
    }
}

extension ColorChange {
    /// So much of the change, from none at 0 to all of it at 1.
    func part(_ share: Double) -> ColorChange {
        guard share != 0, self != .none else { return .none }
        var part = ColorChange()
        part.matrix = (1 - share) * matrix_identity_double3x3 + share * matrix
        return part
    }
}

/// One of a pattern's ripples at one moment: a wave that crosses it and
/// changes each instance as it passes (docs/pattern-ripples.md).
struct PatternRipple: Equatable, Sendable {
    var source = RippleSource.point
    /// Where rings start, from the middle of the pattern's frame.
    var point = CGPoint.zero
    /// Which way straight waves go, in degrees.
    var angle = 0.0
    /// From one wave to the next, in the pattern's pixels.
    var length = 1000.0
    /// The share of the length a wave takes up; the rest is at rest.
    var width = 1.0
    /// How far on the waves are, as a part of a length, from 0 up to 1. The
    /// same after a whole number of them, so that a loop closes exactly.
    var phase = 0.0
    /// How much of the change is made, of 1.
    var amount = 1.0
    /// What the top of a wave makes of an instance.
    var change = InstanceChange.none

    /// How many waves pass in a pattern's Duration: a whole number, or its
    /// end wouldn't meet its start.
    static func waves(of effect: Effect) -> Double {
        guard let control = effect.control(.rippleWaves), control.enabled else { return ControlKind.rippleWaves.defaultValues[0] }
        return ControlKind.rippleWaves.clamped(control.values(at: .zero).first ?? 0, index: 0).rounded()
    }

    /// `effect` (`EffectKind.patternRipple`) at `time` of a pattern lasting
    /// `duration`; nil for one that is off. A pattern of a single frame has
    /// no time for its waves to move in: `duration` is nil.
    init?(_ effect: Effect, at time: CMTime, duration: CMTime?) {
        guard effect.kind == .patternRipple, effect.enabled else { return nil }
        func values(_ kind: ControlKind) -> [Double] {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues }
            let values = control.values(at: time)
            return values.count == kind.defaultValues.count ? values.enumerated().map { kind.clamped($1, index: $0) } : kind.defaultValues
        }
        func number(_ kind: ControlKind) -> Double { values(kind)[0] }
        source = effect.choice(.rippleFrom) ?? .point
        let place = values(.ripplePoint)
        point = CGPoint(x: place[0], y: place[1])
        angle = number(.rippleAngle)
        length = number(.rippleLength)
        width = number(.rippleWidth) / 100
        amount = number(.rippleAmount) / 100
        if let duration, duration > .zero { phase = Self.waves(of: effect) * (time.seconds / duration.seconds) }
        phase = Self.fraction(phase + number(.rippleShift) / 100)

        change.scale = number(.rippleScale) / 100
        change.turn = number(.rippleTurn)
        let move = values(.rippleMove)
        change.move = CGVector(dx: move[0], dy: move[1])
        change.opacity = number(.rippleOpacity) / 100
        let tint = values(.rippleTint), isTinted = effect.control(.rippleTint)?.enabled ?? true
        let share = isTinted ? number(.rippleTintAmount) * tint[3] : 0
        let (hue, saturation, brightness) = (number(.rippleHue), number(.rippleSaturation), number(.rippleBrightness))
        // Worked out, no change at all comes out a rounding away from none.
        if share != 0 || hue != 0 || saturation != 100 || brightness != 100 {
            change.color = ColorChange(hue: hue, saturation: saturation, tint: tint, amount: share, brightness: brightness)
        }
    }

    init() {}

    /// What is over of whole waves, and nothing where rounding left it a
    /// hair short of one.
    private static func fraction(_ value: Double) -> Double {
        let over = value - value.rounded(.down)
        return over > 1 - 1e-9 ? 0 : over
    }

    /// How strong the ripple is, from 0 at rest to 1 at the top of a wave,
    /// for the instance whose middle is at `place`, from the middle of the
    /// pattern's frame. It goes by where an instance is and not by which it
    /// is, so a scroll by whole strides still ends as it began; only Random
    /// takes `instance`. `order` is the ripple's place among the pattern's,
    /// for two Randoms to differ.
    func strength(at place: CGPoint, of instance: PatternInstance, order: Int = 0) -> Double {
        let along: Double
        switch source {
        case .point: along = Double(hypot(place.x - point.x, place.y - point.y)) / length
        case .direction: along = (Double(place.x) * cos(angle * .pi / 180) + Double(place.y) * sin(angle * .pi / 180)) / length
        case .random: along = Self.moment(of: instance, order: order)
        }
        // Set to come round at the same place in the wave whichever side of
        // a whole one rounding leaves it.
        let into = Self.fraction(along - phase)
        guard into < width else { return 0 }
        return amount * (0.5 - 0.5 * cos(2 * .pi * into / width))
    }

    /// An instance's own moment, from 0 up to 1, the same on every Mac.
    static func moment(of instance: PatternInstance, order: Int) -> Double {
        let mixed = [instance.move, instance.across, instance.down].reduce(KeyframeGenerators.hash(UInt64(bitPattern: Int64(order)))) {
            KeyframeGenerators.hash($0 ^ UInt64(bitPattern: Int64($1)))
        }
        return Double(mixed >> 11) / Double(UInt64(1) << 53)
    }

    /// For a render's key: all that its picture depends on.
    var keyText: String {
        let numbers = [
            Double(point.x), Double(point.y), angle, length, width, phase, amount,
            change.scale, change.turn, Double(change.move.dx), Double(change.move.dy), change.opacity,
        ] + (0..<3).flatMap { c in (0..<3).map { change.color.matrix[c][$0] } }
        return " ripple \(source.rawValue) " + numbers.map { String(format: "%.5f", $0) }.joined(separator: " ")
    }
}

extension [PatternRipple] {
    /// What they make together of `instance` of a pattern, whose Offset and
    /// Center (from the middle of its frame) say where it is.
    func change(of instance: PatternInstance, in geometry: PatternGeometry, offset: CGAffineTransform, center: CGPoint) -> InstanceChange {
        guard !isEmpty else { return .none }
        let middle = geometry.cellMiddle.applying(geometry.move(instance)).applying(offset)
        let place = CGPoint(x: middle.x + center.x, y: middle.y + center.y)
        return enumerated().reduce(.none) { made, ripple in
            made.followed(by: ripple.element.change.part(ripple.element.strength(at: place, of: instance, order: ripple.offset)))
        }
    }
}

extension Effect {
    /// Whether it is a ripple whose waves move by themselves, with no
    /// keyframe.
    var hasMovingWaves: Bool { kind == .patternRipple && enabled && PatternRipple.waves(of: self) != 0 }
}

extension PatternSetup {
    /// Its cell, then its ripples: all of it that has controls.
    var effects: [Effect] { [cell] + ripples }

    /// The ripples that are on, as they are at `time` of a pattern that
    /// lasts `duration`, nil for a single frame.
    func resolvedRipples(at time: CMTime, duration: CMTime?) -> [PatternRipple] {
        ripples.compactMap { PatternRipple($0, at: time, duration: duration) }
    }

    /// Changes its cell or the ripple with that ID.
    mutating func changeEffect(_ id: UUID, _ change: (inout Effect) -> Void) {
        if cell.id == id { change(&cell) } else if let index = ripples.firstIndex(id: id) { change(&ripples[index]) }
    }

    /// Changes each of its effects.
    mutating func changeEffects(_ change: (inout Effect) -> Void) {
        change(&cell)
        for index in ripples.indices { change(&ripples[index]) }
    }
}

extension Timeline {
    /// How long a pattern's waves have to go round in; nil for one that has
    /// a single frame.
    var waveDuration: CMTime? { isOnePicture ? nil : duration }
}
