import AppKit
import CoreMedia
import SwiftUI

/// Copying and pasting one parameter's keyframes, the same in a graph, the
/// Keyframe Designer and the lanes (docs/parameter-rows.md, "Copying
/// keyframes"), with what is said when there is nothing to copy or paste.
@MainActor
enum KeyframeClipboard {
    /// Copies the keyframes at `picked`, each parameter's in its own time.
    /// False, saying so, with none there.
    @discardableResult
    static func copy(_ picked: [ParameterKey: [CMTime]], in project: EditingProject) -> Bool {
        guard let copied = project.copiedKeyframes(picked) else {
            RefusalNotice.shared.tell("There are no keyframes here to copy.")
            return false
        }
        EditorClipboard.shared.copy(keyframes: copied)
        AccessibilityNotification.Announcement("Copied \(count(copied.count))").post()
        return true
    }

    /// Pastes the keyframes copied last onto each of `keys` at timeline
    /// `time`, as one edit, and returns where they went on each, in its own
    /// time. Says why when nothing was pasted, except on a parameter a
    /// method drives, where the refused edit brings the editor's own alert.
    @discardableResult
    static func paste(
        onto keys: [ParameterKey], in project: EditingProject, at time: CMTime,
        edit: ((inout EditingProject) -> Void) -> Void
    ) -> [ParameterKey: [CMTime]] {
        guard let copied = EditorClipboard.shared.keyframes else {
            RefusalNotice.shared.tell("No keyframes have been copied to paste here.")
            return [:]
        }
        var after = project
        var pasted: [ParameterKey: [CMTime]] = [:]
        for key in keys {
            let times = after.pasteKeyframes(copied, onto: key, at: time)
            if !times.isEmpty { pasted[key] = times }
        }
        guard !pasted.isEmpty else {
            RefusalNotice.shared.tell(
                copied.lanes.count == 1
                    ? "The copied keyframes have another count of numbers than this."
                    : "Several settings' keyframes were copied, and none of them is this one's."
            )
            return [:]
        }
        edit { project in
            for key in keys { project.pasteKeyframes(copied, onto: key, at: time) }
        }
        guard after.drivenKeyframesEdit(since: project) == nil else { return [:] }
        let total = pasted.values.reduce(0) { $0 + $1.count }
        AccessibilityNotification.Announcement("Pasted \(count(total))").post()
        return pasted
    }

    static func count(_ count: Int) -> String { "\(count) keyframe\(count == 1 ? "" : "s")" }
}

/// Cut, Copy and Paste for keyframes, in a graph's or a diamond's menu. A
/// view of its own, so only an open menu follows what was copied last.
struct KeyframeClipboardMenuItems: View {
    /// How many keyframes Cut and Copy take; with none, only Paste shows.
    let count: Int
    var onCut: (() -> Void)?
    let onCopy: () -> Void
    let onPaste: () -> Void

    var body: some View {
        if count > 0 {
            let what = count == 1 ? "Keyframe" : "\(count) Keyframes"
            if let onCut { Button("Cut \(what)", action: onCut) }
            Button("Copy \(what)", action: onCopy)
        }
        Button("Paste Keyframes at Playhead", action: onPaste)
            .disabled(EditorClipboard.shared.keyframes == nil)
    }
}

/// The keys of the Edit menu's commands a graph takes for its keyframes.
enum KeyframeEditKey: Equatable {
    case cut, copy, paste, selectAll

    /// The command `event` is the key of, with Command alone.
    init?(_ event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return nil }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "x": self = .cut
        case "c": self = .copy
        case "v": self = .paste
        case "a": self = .selectAll
        default: return nil
        }
    }
}
