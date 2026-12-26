import CoreMedia
import SwiftUI

// Copying keyframes picked in the lanes, and pasting them at the playhead
// (see docs/parameter-rows.md, "Copying keyframes").
extension EffectsPanel {
    /// Lets the lanes' own menus copy and paste, with the project as the
    /// panel has it now.
    func registerKeyframeClipboard() {
        state.keyframes.copy = { KeyframeClipboard.copy($0, in: project) }
        state.keyframes.paste = { key in
            KeyframeClipboard.paste(onto: [key], in: project, at: playheadTime) { $0(&project) }
        }
    }

    /// Copies the keyframes picked on `clip`'s lanes: its controls', its
    /// text's, and its volume, pan and speed. False with none.
    @discardableResult
    func copyPickedKeyframes(of clip: TimelineClip) -> Bool {
        let picked = state.keyframes.pickedByLane.filter { $0.key.parameter.clipID == clip.id }
        return !picked.isEmpty && KeyframeClipboard.copy(picked, in: project)
    }

    /// Pastes the keyframes copied last at the playhead: onto the selected
    /// control when one lane was copied and a control is selected, else
    /// onto the same controls of `clip`. False with none copied.
    @discardableResult
    func pasteCopiedKeyframes(on clip: TimelineClip) -> Bool {
        guard let copied = EditorClipboard.shared.keyframes else { return false }
        let onto = state.selectedEffectID.flatMap { effectID in state.selectedControlID.map { (effectID: effectID, controlID: $0) } }
        let time = playheadTime
        let pasted = project.pasteKeyframes(copied, onClip: clip.id, in: timelineID, at: time, onto: onto)
        if pasted == 0 {
            RefusalNotice.shared.tell("None of the copied keyframes' settings is on this clip, or has as many numbers. Select the control to paste them on.")
        }
        return true
    }
}
