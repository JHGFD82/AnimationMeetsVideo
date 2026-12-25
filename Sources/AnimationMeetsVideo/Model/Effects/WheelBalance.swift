import CoreGraphics
import Foundation

/// How a wheel of the Color Designer shows a control of four numbers, all
/// channels and then red, green and blue: the lean between the three as a
/// place on the wheel, laid out as the vectorscope is, red up and to the
/// left. What the three share isn't on it, and stays as it was when the
/// lean changes.
struct WheelBalance: Equatable {
    /// Lift adds, Gamma and Gain multiply.
    enum Wheel: String, CaseIterable, Identifiable {
        case lift, gamma, gain

        var id: Self { self }

        var kind: ControlKind {
            switch self {
            case .lift: .lift
            case .gamma: .gamma
            case .gain: .gain
            }
        }

        /// What it changes, for its help.
        var help: String {
            switch self {
            case .lift: "Lift: the shadows"
            case .gamma: "Gamma: the middle tones"
            case .gain: "Gain: the highlights"
            }
        }

        /// How far the wheel's edge takes a channel from the others.
        var reach: Double { self == .lift ? 0.2 : 0.5 }

        /// Where the slider under the wheel goes for a value: evenly for
        /// Lift, by doublings for the others, so that half and twice are as
        /// far from none.
        func slider(_ value: Double) -> Double { self == .lift ? value : log2(max(value, 0.01)) }
        func value(slider: Double) -> Double { ((self == .lift ? slider : exp2(slider)) * 1000).rounded() / 1000 }
        var sliderRange: ClosedRange<Double> { self == .lift ? -0.4...0.4 : -2...2 }
    }

    var wheel: Wheel
    /// All channels, red, green, blue.
    var values: [Double]

    init(_ wheel: Wheel, _ values: [Double]) {
        self.wheel = wheel
        self.values = values.count == 4 ? values : wheel.kind.defaultValues
    }

    /// Which way each channel is, up and to the right.
    private static let ways: [SIMD2<Double>] = [104.0, 224, 344].map { SIMD2(cos($0 * .pi / 180), sin($0 * .pi / 180)) }

    /// What the three channels have in common.
    private var shared: Double { values.dropFirst().reduce(0, +) / 3 }

    /// Where the lean is, from the middle, 1 at the edge: x to the right, y
    /// up.
    var place: SIMD2<Double> {
        var sum = SIMD2<Double>.zero
        for (value, way) in zip(values.dropFirst(), Self.ways) { sum += way * (value - shared) }
        return sum * (2 / (3 * wheel.reach))
    }

    /// These with the lean at `place`, brought in to the edge. The channels
    /// go in thousandths that add up to what they did, so that leaning one
    /// way and another and back leaves nothing behind.
    func leaning(to place: SIMD2<Double>) -> WheelBalance {
        let far = (place * place).sum().squareRoot(), held = far > 1 ? place / far : place
        let wanted = Self.ways.map { (shared + ($0 * held).sum() * wheel.reach) * 1000 }
        var whole = wanted.map { $0.rounded() }
        let missing = (shared * 3000).rounded() - whole.reduce(0, +)
        if missing != 0, let at = whole.indices.max(by: { (wanted[$0] - whole[$0]) * missing < (wanted[$1] - whole[$1]) * missing }) {
            whole[at] += missing
        }
        var made = self
        for index in whole.indices { made.values[index + 1] = wheel.kind.clamped(whole[index] / 1000) }
        return made
    }

    var isNeutral: Bool { values == wheel.kind.defaultValues }

    /// The lean in words: "toward yellow, 40%".
    var text: String {
        let place = place, far = (place * place).sum().squareRoot()
        guard far >= 0.005 else { return "no lean" }
        let names = ["red", "yellow", "green", "cyan", "blue", "magenta"]
        let degrees = atan2(place.y, place.x) * 180 / .pi - 104
        let index = (Int((degrees / 60).rounded()) % 6 + 6) % 6
        return "toward \(names[index]), \(Int((min(far, 1) * 100).rounded()))%"
    }
}
