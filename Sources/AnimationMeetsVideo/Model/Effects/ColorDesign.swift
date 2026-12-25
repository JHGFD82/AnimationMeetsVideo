import CoreMedia
import Foundation

/// What the Color Designer does to a clip (see docs/color-designer.md).
extension TimelineClip {
    /// The Color effect the designer's wheels work on: the one picked, or
    /// the last, which has the last word.
    func designedColor(picked: UUID?) -> Effect? {
        let colors = effects.filter { $0.kind == .color }
        return colors.first { $0.id == picked } ?? colors.last
    }

    /// The effects that correct its color, as they come.
    var corrections: [Effect] { effects.filter { $0.kind.correctsColor && $0.part == nil } }
}

extension EffectKind {
    /// Color, and the library's Color Correction.
    var correctsColor: Bool { self == .color || category == .correction }

    /// Those that can be added, in the library's order.
    static var corrections: [EffectKind] { all.filter(\.correctsColor) }
}

/// What a color picked from the picture sets on an effect.
enum PickedColorUse: Equatable {
    /// Color's Temperature and Tint, to make it gray.
    case whiteBalance
    /// Gray Point's Make Gray.
    case grayPoint
    /// Hue Range's Hue.
    case hue

    /// What it is for `effect`; the white balance is any other's too, on
    /// the clip's Color.
    init(_ effect: Effect?) {
        switch effect?.kind.rawValue {
        case "grayPoint": self = .grayPoint
        case "hueRange": self = .hue
        default: self = .whiteBalance
        }
    }

    var name: String {
        switch self {
        case .whiteBalance: "White Balance"
        case .grayPoint: "Pick Gray"
        case .hue: "Pick Hue"
        }
    }

    /// The controls of `effect` it sets.
    func controls(of effect: Effect) -> [ControlKind] {
        switch self {
        case .whiteBalance: [.temperature, .tint]
        case .grayPoint: effect.controls.map(\.kind).filter { $0.savedName == "neutralColor" }
        case .hue: effect.controls.map(\.kind).filter { $0.savedName == "rangeCenter" }
        }
    }

    /// What to click, over the picture.
    var prompt: String {
        switch self {
        case .whiteBalance, .grayPoint: "Click something that should be gray"
        case .hue: "Click the color to change"
        }
    }
}

extension EditingProject {
    /// The project with the transforms below the effect `effectID` of a
    /// clip moved above it, so that the picture that reaches the effect
    /// (`MaskPicture`) is where the viewer shows it.
    func placingFirst(before effectID: UUID, ofClip clipID: UUID, in timelineID: UUID) -> EditingProject {
        var project = self
        project.editClip(clipID, in: timelineID) { clip in
            guard let at = clip.effects.index(of: effectID) else { return }
            let below = clip.effects[(at + 1)...].filter { $0.kind == .transform }
            clip.effects.removeAll { effect in below.contains { $0.id == effect.id } }
            clip.effects.insert(contentsOf: below, at: at)
        }
        return project
    }

    /// Sets what `use` does of an effect from `color`, the color that reaches
    /// it at source time `time`. Returns what to say when it can't, or can
    /// only partly.
    mutating func setPicked(
        _ color: SIMD3<Double>, for use: PickedColorUse, ofEffect effectID: UUID, clip clipID: UUID, in timelineID: UUID, at time: CMTime
    ) -> String? {
        guard let effect = clipAndLayer(clipID, in: timelineID)?.clip.effect(id: effectID), let space = timeline(id: timelineID)?.colorSpace else { return nil }
        let controls = use.controls(of: effect)
        func set(_ values: [[Double]]) {
            for (kind, numbers) in zip(controls, values) { setNumbers(numbers, of: kind, ofEffect: effectID, clip: clipID, in: timelineID, at: time) }
        }
        switch use {
        case .whiteBalance:
            let light = ColorMath.light(of: color, after: effect.colorOps(before: Set(controls), at: time), in: space)
            guard let balance = WhiteBalance.neutral(light) else { return "It is too dark there to tell what color the light is." }
            set([[balance.temperature], [balance.tint]])
            return balance.reaches ? nil : "That color is too far from gray for Temperature and Tint, which went as far as they go."
        case .grayPoint:
            set(controls.map { Array([color.x, color.y, color.z, 1].prefix($0.defaultValues.count)) })
        case .hue:
            guard let hue = ColorMath.hue(of: color, in: space) else { return "That is gray, which has no hue." }
            set([[hue.rounded()]])
        }
        return nil
    }

    /// Lift, Gamma and Gain as a match found them, at source time `time`.
    mutating func setMatch(_ match: ShotMatch, ofEffect effectID: UUID, clip clipID: UUID, in timelineID: UUID, at time: CMTime) {
        for (kind, values) in [(ControlKind.lift, match.lift), (.gamma, match.gamma), (.gain, match.gain)] {
            setNumbers(values.map { kind.clamped($0) }, of: kind, ofEffect: effectID, clip: clipID, in: timelineID, at: time)
        }
    }
}

extension Timeline {
    /// The clip on `clipID`'s layer that ends at or before it starts, or
    /// starts at or after it ends: the shot before or after it in the cut.
    func shot(_ side: ShotSide, of clipID: UUID) -> TimelineClip? {
        guard let layer = layers.first(where: { $0.clips.contains { $0.id == clipID } }), let clip = layer.clips.first(where: { $0.id == clipID }) else { return nil }
        switch side {
        case .before: return layer.clips.filter { $0.id != clipID && $0.endOffset <= clip.startOffset }.max { $0.endOffset < $1.endOffset }
        case .after: return layer.clips.filter { $0.id != clipID && $0.startOffset >= clip.endOffset }.min { $0.startOffset < $1.startOffset }
        }
    }
}

enum ShotSide: CaseIterable, Identifiable {
    case before, after

    var id: Self { self }
    var name: String { self == .before ? "Shot Before" : "Shot After" }
}
