import Foundation

/// Putting clips in the clip bin for the views that do, which all say the
/// same about what it had already.
@MainActor
enum ClipBinNotice {
    /// Puts `pieces` in the bin and returns the clips made, saying so when
    /// some were there already. `project` is written only when something
    /// changed, so nothing is left to undo otherwise.
    @discardableResult
    static func stow(_ pieces: [MediaPiece], in project: EditingProject, store: (EditingProject) -> Void) -> [UUID] {
        let wanted = pieces.filter(project.canStow)
        var edited = project
        let added = edited.stow(wanted)
        if !added.isEmpty { store(edited) }
        if let message = message(wanted: wanted.count, added: added.count) { RefusalNotice.shared.tell(message) }
        return added
    }

    /// What to say of `wanted` clips of which `added` were new; nil when
    /// all were.
    nonisolated static func message(wanted: Int, added: Int) -> String? {
        guard wanted > 0 else { return "Only video, sound and pictures go in the clip bin." }
        let skipped = wanted - added
        guard skipped > 0 else { return nil }
        if added == 0 { return wanted == 1 ? "That clip is already in the clip bin." : "Those clips are already in the clip bin." }
        return skipped == 1 ? "1 of those clips was already in the clip bin." : "\(skipped) of those clips were already in the clip bin."
    }
}
