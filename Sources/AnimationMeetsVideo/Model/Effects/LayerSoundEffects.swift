import Foundation

/// Sound effects on Sound and Music layers (see docs/audio.md, "Sound
/// effects"): a stack everything on the layer plays through, after each
/// clip's own effects, volume and pan and before the layer's volume and
/// pan. Its keyframes count in the timeline's time, as the layer's volume
/// does.
extension EditingProject {
    /// Applies `change` to a layer's sound effects.
    mutating func editLayerEffects(of layerID: UUID, in timelineID: UUID, _ change: (inout [Effect]) -> Void) {
        guard let tIndex = timelines.firstIndex(id: timelineID),
              let lIndex = timelines[tIndex].layers.firstIndex(id: layerID)
        else { return }
        change(&timelines[tIndex].layers[lIndex].audioEffects)
    }

    /// Adds a new sound effect of `kind` at the end of a Sound or Music
    /// layer's stack, named for it. Returns its ID; nil for a picture
    /// effect or a video layer.
    @discardableResult
    mutating func addEffect(_ kind: EffectKind, toLayer layerID: UUID, in timelineID: UUID) -> UUID? {
        guard kind.isAudio, let layer = timeline(id: timelineID)?.layer(id: layerID), layer.kind.isAudio else { return nil }
        let effect = Effect.make(kind, among: layer.audioEffects)
        editLayerEffects(of: layerID, in: timelineID) { $0.append(effect) }
        return effect.id
    }

    /// Applies `change` to one of a layer's sound effects.
    mutating func editEffect(_ effectID: UUID, ofLayer layerID: UUID, in timelineID: UUID, _ change: (inout Effect) -> Void) {
        editLayerEffects(of: layerID, in: timelineID) { effects in
            if let index = effects.index(of: effectID) { change(&effects[index]) }
        }
    }

    mutating func removeEffect(_ effectID: UUID, fromLayer layerID: UUID, in timelineID: UUID) {
        editLayerEffects(of: layerID, in: timelineID) { $0.removeAll { $0.id == effectID } }
    }

    /// Moves one of a layer's sound effects to `index` (0 is the top, the
    /// first the sound plays through).
    mutating func moveEffect(_ effectID: UUID, ofLayer layerID: UUID, in timelineID: UUID, toIndex index: Int) {
        editLayerEffects(of: layerID, in: timelineID) { effects in
            guard let from = effects.index(of: effectID) else { return }
            let effect = effects.remove(at: from)
            effects.insert(effect, clampedAt: index)
        }
    }

    // MARK: Vocals

    /// Takes the vocals out of a Music layer, or puts them back: the
    /// switch in its header (docs/audio.md, "Vocal Removal"). Out, its
    /// Vocal Removal is switched on, or added first in the stack, so it
    /// hears the song before anything shapes it. Back in, it is switched
    /// off, keeping its settings for the next time.
    mutating func setVocalsRemoved(_ removed: Bool, ofLayer layerID: UUID, in timelineID: UUID) {
        guard let layer = timeline(id: timelineID)?.layer(id: layerID), layer.canRemoveVocals, layer.removesVocals != removed else { return }
        editLayerEffects(of: layerID, in: timelineID) { effects in
            if !removed {
                for index in effects.indices where effects[index].kind == .vocalRemoval { effects[index].enabled = false }
            } else if let index = effects.firstIndex(where: { $0.kind == .vocalRemoval }) {
                effects[index].enabled = true
            } else {
                effects.insert(Effect.make(.vocalRemoval, among: effects), at: 0)
            }
        }
    }
}

extension TimelineLayer {
    /// Whether its header has the vocals' switch: a Music layer's does.
    /// Sound layers take Vocal Removal as any other sound effect.
    var canRemoveVocals: Bool { kind == .music }

    /// Whether a Vocal Removal is on for everything on the layer.
    var removesVocals: Bool { audioEffects.contains { $0.kind == .vocalRemoval && $0.enabled } }

    /// The sound effects the viewer's mix runs: those switched on, and a
    /// Vocal Removal switched off too, which takes nothing out. With it
    /// there either way, the header's switch is heard at once instead of
    /// building the player's item again (docs/audio.md, "Vocal Removal").
    /// Exports leave it out, as any effect switched off.
    var viewerAudioEffects: [Effect] { audioEffects.filter { $0.enabled || $0.kind == .vocalRemoval } }
}
