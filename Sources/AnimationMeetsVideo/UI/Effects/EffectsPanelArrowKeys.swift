import Foundation

// The arrow keys in the effects panel, as in the browser's lists: ↑ and ↓
// go through the rows on screen, ← and → close and open an effect.
extension EffectsPanelState {
    /// A row the arrows stop at: an effect's, or a control's in it.
    struct StopRow: Equatable {
        var effect: UUID
        var control: UUID?
        var id: UUID { control ?? effect }
    }

    /// The rows of `clip` on screen, top to bottom: every effect, the parts
    /// of a mask after it, and the controls of those that are open.
    func stopRows(of clip: TimelineClip) -> [StopRow] {
        func rows(_ effect: Effect) -> [StopRow] {
            guard isOpen(effect) else { return [StopRow(effect: effect.id)] }
            let channel = shownChannel(of: effect.id)
            let controls = effect.panelSections().flatMap(\.controls).filter { !effect.isOfAnotherChannel($0, than: channel) }
            return [StopRow(effect: effect.id)] + controls.map { StopRow(effect: effect.id, control: $0.id) }
        }
        return clip.panelEffects.flatMap { effect in
            rows(effect) + (isOpen(effect) ? clip.effects.everyMaskPart(of: effect.id).flatMap(rows) : [])
        }
    }

    /// Whether an effect, or a mask's part, shows its controls.
    private func isOpen(_ effect: Effect) -> Bool {
        effect.part == nil ? !isCollapsed(effect.id) : expandedParts.contains(effect.id)
    }

    /// Picks the row `by` rows on from the one last picked, or the first or
    /// last with none; with `extending`, the rows between too. Past an end
    /// it stays. Nil when `clip` has no rows.
    func step(by rows: Int, in clip: TimelineClip, extending: Bool = false) -> StopRow? {
        let stops = stopRows(of: clip)
        guard !stops.isEmpty else { return nil }
        // One hidden since in a closed effect is left from the effect.
        let from = stops.firstIndex { $0.id == selectedControlID } ?? stops.firstIndex { $0.id == selectedEffectID }
        let next = from.map { ($0 + rows).clamped(between: 0, and: stops.count - 1) } ?? (rows > 0 ? 0 : stops.count - 1)
        let stop = stops[next]
        click(effect: stop.effect, control: stop.control, in: stops.map(\.id), as: extending ? .extend : .only)
        return stop
    }

    /// Opens the picked effect, or goes on into it when it is open; or
    /// closes it, going out of a control to its effect first. Nil when
    /// nothing is picked.
    func stepAcross(opening: Bool, in clip: TimelineClip) -> StopRow? {
        guard let id = selectedEffectID, let effect = clip.effect(id: id) else { return nil }
        if !opening, selectedControlID != nil {
            select(effect: id)
        } else if selectedControlID == nil, opening != isOpen(effect) {
            if effect.part == nil {
                toggleCollapsed(id)
            } else if opening {
                expandedParts.insert(id)
            } else {
                expandedParts.remove(id)
            }
        } else if opening, selectedControlID == nil {
            let stops = stopRows(of: clip)
            if let at = stops.firstIndex(of: StopRow(effect: id)), stops.indices.contains(at + 1), stops[at + 1].effect == id {
                return step(by: 1, in: clip)
            }
        }
        return StopRow(effect: id, control: selectedControlID)
    }
}

extension TimelineClip {
    /// The effects the panel lists at the top level, top to bottom.
    var panelEffects: [Effect] { (effects + audioEffects).filter { !$0.kind.isKeyframing && $0.part == nil } }
}
