import SwiftUI

/// The designers that work on one effect of a clip on the viewer's
/// picture, in a card along the bottom of the editor with that effect's
/// settings in it: each is opened, closed and undone by the same means
/// (`KeyframeGraphHUDs.showEffectDesigner`), and offered wherever a
/// clip's designers are listed.
enum EffectDesignerKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case text, shape, waveform, color

    var id: Self { self }

    var tone: Design.ToolTone {
        switch self {
        case .text: .textDesigner
        case .shape: .shapeDesigner
        case .waveform: .waveformDesigner
        case .color: .colorDesigner
        }
    }

    /// The picture behind its keyframe lanes.
    var backdrop: DesignerBackdrop.Art {
        switch self {
        case .text: .textDesigner
        case .shape: .shapeDesigner
        case .waveform: .waveformDesigner
        case .color: .colorDesigner
        }
    }

    /// "Text Designer".
    var name: String { tone.name }

    /// VoiceOver's action on a clip.
    var openAction: String { "Open in \(name.lowercased())" }

    /// What it is for and what to select, for the Design menu.
    var help: String {
        switch self {
        case .text: "Write a text and set its font, color and paragraph, and animate its letters: which move, how, and in what pattern. Select a clip with text."
        case .shape: "Draw shapes, combine them and text, and edit their points. Select a clip with a shape, a path or text."
        case .waveform: "Set up a waveform by its sound: the frequencies and levels it draws, how it follows them, and its graph. Select a clip with a Waveform."
        case .color: "Correct a clip\u{2019}s color against scopes, balance its whites from the picture and match it to another shot. Select a clip with a picture."
        }
    }

    var defaultHeight: CGFloat {
        switch self {
        case .text: 450
        // Down to the colors of its fill, a gradient's stops among them.
        case .shape: 530
        case .waveform, .color: 490
        }
    }

    var minimumHeight: CGFloat {
        switch self {
        case .text, .shape: 330
        case .waveform, .color: 370
        }
    }

    /// Where the card's height is kept.
    var heightKey: String {
        switch self {
        case .text: Preferences.textDesignerCardHeight
        case .shape: Preferences.shapeDesignerCardHeight
        case .waveform: Preferences.waveformDesignerCardHeight
        case .color: Preferences.colorDesignerCardHeight
        }
    }

    /// The effect it opens on in `clip`, with `picked` selected in the
    /// effects panel; nil when the clip has none for it.
    func effect(in clip: TimelineClip, picked: UUID? = nil) -> UUID? {
        switch self {
        case .text: clip.designedText(picked: picked)?.id
        case .shape: clip.designedShape(picked: picked)?.id
        case .waveform: clip.designedWaveform(picked: picked)?.id
        case .color: clip.designedColor(picked: picked)?.id
        }
    }

    /// The effect it puts on a clip that has none for it, so that it opens
    /// on any with a picture; left as it was made, it goes as the designer
    /// closes.
    var adds: EffectKind? { self == .color ? .color : nil }

    /// The designer a new clip of the generator `kind` is worked on in; nil
    /// for one with none (a Solid).
    static func designing(_ kind: EffectKind) -> EffectDesignerKind? {
        switch kind {
        case .text: .text
        case .waveform: .waveform
        case _ where EffectKind.drawnShapes.contains(kind): .shape
        default: nil
        }
    }

    /// Whether `effect` of `clip` is what it works on, or part of it.
    func works(on effect: Effect, in clip: TimelineClip) -> Bool {
        switch self {
        case .text:
            effect.kind == .text
                || effect.kind.animatesText && clip.effects.index(of: effect.id).map(clip.effects.textAnimatorHasText(at:)) == true
        case .shape: EffectKind.combinableShapes.contains(effect.kind)
        case .waveform: effect.kind == .waveform
        case .color: effect.kind.correctsColor
        }
    }

    /// Those that have something to open on in `clip`.
    static func offered(for clip: TimelineClip) -> [EffectDesignerKind] {
        allCases.filter { $0.effect(in: clip) != nil || $0.adds != nil }
    }
}

/// The effect a designer of these is open on.
struct EffectDesign: Equatable {
    var kind: EffectDesignerKind
    var clipID: UUID
    var effectID: UUID
}

extension EffectDesignerKind {
    /// What is picked as it opens on `effectID`, for the settings and the
    /// handles it starts with: `picked` where it has to do with it.
    func firstPick(in clip: TimelineClip, designing effectID: UUID, picked: UUID?) -> UUID {
        switch self {
        case .text:
            // Opened from the text itself, on the text.
            if picked == effectID { return effectID }
            let motions = clip.textAnimators(of: effectID)
            return motions.first { $0.id == picked }?.id ?? motions.last?.id ?? effectID
        case .shape, .waveform: return effectID
        case .color: return clip.corrections.first { $0.id == picked }?.id ?? effectID
        }
    }
}
