import CoreMedia
import Foundation

/// One channel's levels, as Photoshop's Levels has them: the tones between
/// two points stretched to the whole range, bent by a gamma, and fitted
/// between two others. Each is as its control holds it, the tones in
/// percent of the way from black to reference white.
struct LevelsSetting: Equatable, Sendable {
    /// One of its numbers, each with a thumb on a slider.
    enum Part: Int, CaseIterable, Identifiable, Sendable {
        case inputBlack, gamma, inputWhite, outputBlack, outputWhite

        var id: Self { self }

        static let input: [Part] = [.inputBlack, .gamma, .inputWhite]
        static let output: [Part] = [.outputBlack, .outputWhite]

        var name: String {
            switch self {
            case .inputBlack: "Input Black"
            case .gamma: "Gamma"
            case .inputWhite: "Input White"
            case .outputBlack: "Output Black"
            case .outputWhite: "Output White"
            }
        }
    }

    var inputBlack = 0.0
    var gamma = 1.0
    var inputWhite = 100.0
    var outputBlack = 0.0
    var outputWhite = 100.0

    /// Every tone as it is.
    static let neutral = LevelsSetting()

    /// How near the points that go in may come by their sliders, in percent.
    static let closest = 1.0

    static let gammaRange = 0.1...10.0

    subscript(part: Part) -> Double {
        get {
            switch part {
            case .inputBlack: inputBlack
            case .gamma: gamma
            case .inputWhite: inputWhite
            case .outputBlack: outputBlack
            case .outputWhite: outputWhite
            }
        }
        set {
            switch part {
            case .inputBlack: inputBlack = newValue
            case .gamma: gamma = newValue
            case .inputWhite: inputWhite = newValue
            case .outputBlack: outputBlack = newValue
            case .outputWhite: outputWhite = newValue
            }
        }
    }

    /// What going between the points counts as, never nothing.
    private var span: Double { max(inputWhite - inputBlack, 0.1) }

    /// Where a part's thumb is on its slider, black at 0 and white at 1. A
    /// gamma's is at the tone it makes the middle one; a point past white,
    /// for HDR highlights, waits at the end.
    func place(of part: Part) -> Double {
        let place = part == .gamma ? (inputBlack + span * pow(0.5, max(gamma, 0.01))) / 100 : self[part] / 100
        return place.clamped(between: 0, and: 1)
    }

    /// The part's number with its thumb taken to `place`. The points stay
    /// in order, and the gamma's keeps between them.
    func value(of part: Part, at place: Double) -> Double {
        let tone = place.clamped(between: 0, and: 1) * 100
        switch part {
        case .inputBlack: return min(tone, max(inputWhite - Self.closest, 0))
        case .inputWhite: return max(tone, min(inputBlack + Self.closest, 100))
        case .gamma:
            let way = ((tone - inputBlack) / span).clamped(between: 0.0001, and: 0.9999)
            return (log(way) / log(0.5)).clamped(between: Self.gammaRange.lowerBound, and: Self.gammaRange.upperBound)
        case .outputBlack, .outputWhite: return tone
        }
    }

    /// What a tone, 1 for white, becomes, as the kernel has it.
    func apply(_ tone: Double) -> Double {
        let way = (tone * 100 - inputBlack) / span
        let bent = way > 0 ? pow(way, 1 / max(gamma, 0.01)) : way
        return (outputBlack + bent * (outputWhite - outputBlack)) / 100
    }
}

extension EffectPackage.Graph.Levels {
    func control(_ part: LevelsSetting.Part) -> ControlKind {
        switch part {
        case .inputBlack: inputBlack
        case .gamma: gamma
        case .inputWhite: inputWhite
        case .outputBlack: outputBlack
        case .outputWhite: outputWhite
        }
    }

    var controls: [ControlKind] { LevelsSetting.Part.allCases.map(control) }

    /// What the channel is set to at source time `time`.
    func setting(of effect: Effect, at time: CMTime) -> LevelsSetting {
        var setting = LevelsSetting.neutral
        guard let package = effect.kind.definition.package else { return setting }
        let readings = ControlReadings(effect: effect, package: package, time: time)
        for part in LevelsSetting.Part.allCases { setting[part] = readings.value(control(part).savedName).first ?? setting[part] }
        return setting
    }
}

extension Effect {
    /// Changes a control its kind lists, adding it back first if it was
    /// deleted, in its place among the others.
    mutating func changeListedControl(_ kind: ControlKind, _ change: (inout EffectControl) -> Void) {
        let listed = self.kind.controlKinds
        if control(kind) == nil, let place = listed.firstIndex(of: kind) {
            let after = controls.firstIndex { listed.firstIndex(of: $0.kind).map { $0 > place } ?? false } ?? controls.endIndex
            controls.insert(EffectControl(kind: kind), at: after)
        }
        changeControl(kind, change)
    }

    /// Whether `control` is one of its levels, of a channel its graph isn't
    /// showing, so that its row can be left out: five rows rather than
    /// twenty. One with keyframes always shows, or they would be out of
    /// sight.
    func isOfAnotherChannel(_ control: EffectControl, than channel: Int) -> Bool {
        guard let levels = kind.toneGraph?.levels, levels.indices.contains(channel), !control.isAnimated,
              !levels[channel].controls.contains(control.kind) else { return false }
        return levels.contains { $0.controls.contains(control.kind) }
    }
}
