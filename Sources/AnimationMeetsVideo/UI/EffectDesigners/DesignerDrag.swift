import Observation
import SwiftUI

/// A drag in a designer's own drawing (a chart, a curve) that edits the
/// clip: held to one side of the project while it goes, which the viewer
/// follows (`ProjectState.hold`), and written once as it is let go, as one
/// undo step; Escape puts everything back. Kept in the drawing's `@State`:
///
/// ```swift
/// DragGesture()
///     .onChanged { value in drag.step(hud, key) { project in ... } }
///     .onEnded { _ in drag.end(hud) }
/// ```
///
/// Each step's edit is worked out from the project as the drag found it,
/// and must come to the same made after the steps before it: once the drag
/// is let go to the project (`ProjectState.letGo`, as when it changes what
/// the viewer is built from, or while playing), that is what it is made to.
/// So it sets what it changes, rather than moving it by so much.
@MainActor @Observable
final class DesignerDrag {
    /// The project with the drag so far, for the drawing to follow while
    /// the editor's own copy waits; nil with no drag.
    private(set) var project: EditingProject?
    /// The project as the drag found it.
    @ObservationIgnored private var start: EditingProject?
    @ObservationIgnored private var edit: ((inout EditingProject) -> Void)?
    @ObservationIgnored private let escape = EscapableDrag()

    var isActive: Bool { start != nil }

    /// Follows the drag to where `edit` makes the project what it shows.
    /// The first step begins it. Nothing once Escape has cancelled it, which
    /// puts `key`'s clip back as the drag found it.
    func step(_ hud: KeyframeGraphHUDs, _ key: KeyframeDesignerKey, _ edit: @escaping (inout EditingProject) -> Void) {
        guard escape.follow(onEscape: { [weak self, weak hud] in hud.map { self?.cancel($0, key) } }) else { return }
        if start == nil {
            hud.history?.beginGesture()
            hud.projectState?.beginHold()
            start = hud.project
        }
        guard var shown = start else { return }
        edit(&shown)
        project = shown
        self.edit = edit
        if let state = hud.projectState { state.hold { hud.onEdit(edit) } } else { hud.onEdit(edit) }
    }

    /// Lets go: the last step goes to the project. Nothing after Escape.
    func end(_ hud: KeyframeGraphHUDs) {
        escape.end()
        stop(hud, writing: edit)
    }

    private func cancel(_ hud: KeyframeGraphHUDs, _ key: KeyframeDesignerKey) {
        // A drag the viewer couldn't draw from the held copy has written to
        // the project (`ProjectState.letGo`), so what it changed is put
        // back, not only dropped.
        // Transitions with the rest: a drag may be of one.
        let parts = start.flatMap { $0.clipAndLayer(key.clipID, in: key.timelineID) }.map { KeyframeDesignSession.Parts(of: $0.clip, withTransitions: true) }
        stop(hud, writing: parts.map { parts in { $0.editClip(key.clipID, in: key.timelineID) { parts.write(into: &$0) } } })
    }

    /// The drawing went away with the drag under way.
    func drop(_ hud: KeyframeGraphHUDs) {
        end(hud)
    }

    private func stop(_ hud: KeyframeGraphHUDs, writing last: ((inout EditingProject) -> Void)? = nil) {
        guard isActive else { return }
        hud.projectState?.endHold()
        start = nil
        project = nil
        edit = nil
        if let last { hud.onEdit(last) }
        // After the last edit has reached the project.
        Task { @MainActor in hud.history?.endGesture() }
    }
}
