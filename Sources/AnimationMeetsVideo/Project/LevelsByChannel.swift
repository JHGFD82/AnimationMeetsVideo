import Foundation

/// Levels saved before it had a set of controls for each channel. It had
/// one, and a Channel that said which it worked on: that set becomes the
/// channel's own, which draws the same picture, and the rest are added at
/// their defaults, which change nothing. The controls keep their IDs, so
/// what a Keyframing effect writes to stays its target.
enum LevelsByChannel {
    static let effect = "levels"
    static let channel = "levelsChannel"

    /// Each control of the one set, and what the same is called in a
    /// channel's, after its name.
    private static let names = [
        "inputBlack": "InputBlack", "levelsGamma": "Gamma", "inputWhite": "InputWhite", "outputBlack": "OutputBlack", "outputWhite": "OutputWhite",
    ]

    /// `controls` as Levels has them now; themselves for another effect, or
    /// one saved since.
    static func migrating(_ controls: [ProjectFile.ControlEntry], of kind: EffectKind) -> [ProjectFile.ControlEntry] {
        guard kind.rawValue == effect, let picked = controls.first(where: { $0.kind == channel }) else { return controls }
        // Off, a control was at its default: all channels.
        var name = "rgb"
        if picked.enabled ?? true, case .text(let choice)? = picked.value { name = choice }
        var migrated = controls.filter { $0.kind != channel }
        if ["red", "green", "blue"].contains(name) {
            for index in migrated.indices {
                if let own = names[migrated[index].kind] { migrated[index].kind = name + own }
            }
        }
        let listed = kind.controlKinds, saved = Set(migrated.map(\.kind))
        migrated += listed.filter { !saved.contains($0.savedName) }.map { ProjectFile.ControlEntry(EffectControl(kind: $0)) }
        let order = Dictionary(uniqueKeysWithValues: listed.enumerated().map { ($1.savedName, $0) })
        return migrated.sorted { (order[$0.kind] ?? listed.count) < (order[$1.kind] ?? listed.count) }
    }
}
