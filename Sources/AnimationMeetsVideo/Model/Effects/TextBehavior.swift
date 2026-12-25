import CoreGraphics
import CoreMedia
import Foundation

/// How a Text Behavior goes from its First value to its Last across the
/// letters (see docs/graphic-layers.md, "Behaviors").
enum TextBehaviorPattern: String, CaseIterable, Identifiable, Sendable {
    /// Evenly from First to Last, each pass starting over from First.
    case ramp
    /// Evenly there and back.
    case pingPong
    /// There and back, easing into each turn.
    case oscillate
    /// Anywhere between, for each letter on its own.
    case random

    var id: Self { self }

    var name: String {
        switch self {
        case .ramp: "Ramp"
        case .pingPong: "Ping-Pong"
        case .oscillate: "Oscillate"
        case .random: "Random"
        }
    }
}

/// How a Text Behavior's Random goes from one set of values to the next.
enum TextBehaviorChange: String, CaseIterable, Identifiable, Sendable {
    case jump, smooth

    var id: Self { self }

    var name: String {
        switch self {
        case .jump: "Jump"
        case .smooth: "Smooth"
        }
    }
}

/// A Text Behavior's pattern at one moment: where between First and Last
/// each letter is.
struct TextBehavior: Equatable, Sendable {
    /// What it does to a letter besides turning it, at one end.
    struct Look: Equatable, Sendable {
        /// Pixels, right and down.
        var dx = 0.0
        var dy = 0.0
        /// Fractions: 1 leaves a letter as it is.
        var scale = 1.0
        var opacity = 1.0

        static let plain = Look()

        /// `amount` of the way from this to `other`.
        func mixed(toward other: Look, by amount: Double) -> Look {
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * amount }
            return Look(dx: mix(dx, other.dx), dy: mix(dy, other.dy), scale: mix(scale, other.scale), opacity: mix(opacity, other.opacity))
        }
    }

    var firstRotation = 0.0
    var lastRotation = 0.0
    var first = Look.plain
    var last = Look.plain
    /// The point the range's first and last letters turn about, in
    /// fractions of the letter as drawn from its top left.
    var firstPivot = CGPoint(x: 0.5, y: 0.5)
    var lastPivot = CGPoint(x: 0.5, y: 0.5)
    var pattern = TextBehaviorPattern.ramp
    /// How many trips between First and Last the letters make.
    var passes = 1.0
    /// How far the pattern has moved toward the last letter, in passes;
    /// for Random, how many sets of values have gone by.
    var moved = 0.0
    var seed = 1

    init() {}

    /// A Text Behavior effect at source time `time`.
    init(_ effect: Effect, at time: CMTime) {
        func number(_ kind: ControlKind) -> Double {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues.first ?? 0 }
            return kind.clamped(control.values(at: time).first ?? 0)
        }
        firstRotation = number(.behaviorFirstRotation)
        lastRotation = number(.behaviorLastRotation)
        func pivot(_ kind: ControlKind) -> CGPoint {
            let control = effect.control(kind).flatMap { $0.enabled ? $0.values(at: time) : nil }
            let values = (control ?? kind.defaultValues).map { kind.clamped($0) / 100 }
            return values.count == 2 ? CGPoint(x: values[0], y: values[1]) : CGPoint(x: 0.5, y: 0.5)
        }
        firstPivot = pivot(.behaviorFirstPivot)
        lastPivot = pivot(.behaviorLastPivot)
        func look(_ position: ControlKind, _ scale: ControlKind, _ opacity: ControlKind) -> Look {
            let moved = effect.control(position).flatMap { $0.enabled ? $0.values(at: time) : nil } ?? position.defaultValues
            return Look(
                dx: moved.first ?? 0, dy: moved.count > 1 ? moved[1] : 0, scale: max(0, number(scale) / 100),
                opacity: (number(opacity) / 100).clamped(between: 0, and: 1)
            )
        }
        first = look(.behaviorFirstPosition, .behaviorFirstScale, .behaviorFirstOpacity)
        last = look(.behaviorLastPosition, .behaviorLastScale, .behaviorLastOpacity)
        pattern = effect.choice(.behaviorPattern) ?? .ramp
        passes = number(.behaviorPasses)
        seed = Int(number(.seed))
        moved = number(.behaviorOffset) + number(.behaviorSpeed) * time.seconds
        if pattern == .random, (effect.choice(.behaviorChange) ?? TextBehaviorChange.jump) == .jump {
            // A frame that falls on a change shows the new set, whichever
            // way its time was rounded.
            moved = floor(moved + 1e-6)
        }
    }

    /// The rotation in degrees, clockwise, of unit `index` of `count`, the
    /// pattern running over the range from `start` to `end` (fractions of
    /// all the units).
    func rotation(unit index: Int, of count: Int, start: Double, end: Double) -> Double {
        firstRotation + (lastRotation - firstRotation) * mix(unit: index, of: count, start: start, end: end)
    }

    /// What unit `index` of `count` is moved, scaled and faded to, on the
    /// same terms.
    func look(unit index: Int, of count: Int, start: Double, end: Double) -> Look {
        first == last ? first : first.mixed(toward: last, by: mix(unit: index, of: count, start: start, end: end))
    }

    /// The point a letter of unit `index` turns about, in fractions of the
    /// letter. It goes evenly from the range's first unit to its last
    /// whatever the pattern, so a letter keeps its own as a pattern moves.
    func pivot(unit index: Int, of count: Int, start: Double, end: Double) -> CGPoint {
        let along = Self.along(unit: index, of: count, start: start, end: end)
        return CGPoint(
            x: firstPivot.x + (lastPivot.x - firstPivot.x) * along, y: firstPivot.y + (lastPivot.y - firstPivot.y) * along
        )
    }

    /// How far a unit is from the range's first (0) to its last (1).
    private static func along(unit index: Int, of count: Int, start: Double, end: Double) -> Double {
        guard count > 0 else { return 0 }
        // From the middle of the first to that of the last.
        let half = 0.5 / Double(count)
        let low = min(start, end) + half, high = max(start, end) - half
        let middle = (Double(index) + 0.5) / Double(count)
        return high - low > 1e-9 ? ((middle - low) / (high - low)).clamped(between: 0, and: 1) : 0
    }

    /// How far from First (0) to Last (1) a unit is.
    func mix(unit index: Int, of count: Int, start: Double, end: Double) -> Double {
        if pattern == .random { return randomMix(unit: index) }
        return mix(along: Self.along(unit: index, of: count, start: start, end: end))
    }

    /// The same `along` the way (0 to 1) from the middle of the range's
    /// first unit to that of its last, between units too: the pattern as a
    /// curve. Random has none, each unit having a number of its own.
    func mix(along: Double) -> Double {
        let trips = along * passes
        switch pattern {
        case .ramp:
            // Within its pass, a letter where one ends at Last; then moved,
            // coming round again.
            let within = trips > 1e-6 ? trips - (ceil(trips - 1e-6) - 1) : 0
            let back = moved - floor(moved)
            let shifted = within - back
            return (shifted < 0 ? shifted + 1 : shifted).clamped(between: 0, and: 1)
        case .pingPong:
            let turn = trips - moved
            let cycle = turn - 2 * floor(turn / 2)
            return cycle <= 1 ? cycle : 2 - cycle
        case .oscillate:
            return (1 - cos(.pi * (trips - moved))) / 2
        case .random:
            return 0
        }
    }

    /// A unit's own random numbers, one for each set, the same on every
    /// Mac. They don't depend on the range, so moving it reshuffles none.
    private func randomMix(unit index: Int) -> Double {
        let stream = KeyframeGenerators.hash(UInt64(bitPattern: Int64(seed)) &* 1_000_003 &+ UInt64(index))
        let set = floor(moved)
        func value(_ set: Double) -> Double { (KeyframeGenerators.lattice(Int(set), stream: stream) + 1) / 2 }
        let t = moved - set
        guard t > 0 else { return value(set) }
        return value(set) + (value(set + 1) - value(set)) * t * t * (3 - 2 * t)
    }
}

extension EffectKind {
    /// Whether it animates the letters of the Text effect above it: a Text
    /// Animator or a Text Behavior. They draw nothing themselves.
    var animatesText: Bool { self == .textAnimator || self == .textBehavior }
}

extension Effect {
    /// Whether a Text Behavior's setting does anything with its pattern,
    /// so the effects panel and the inspector list it: Passes for all but
    /// Random, Seed and Change for Random. Every setting of any other
    /// effect.
    func behaviorShows(_ control: ControlKind) -> Bool {
        guard kind == .textBehavior else { return true }
        let isRandom = choice(.behaviorPattern, as: TextBehaviorPattern.self) == .random
        switch control {
        case .behaviorPasses: return !isRandom
        case .seed, .behaviorChange: return isRandom
        default: return true
        }
    }
}
