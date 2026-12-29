import AppKit
import CoreMedia
import Observation
import SwiftUI

/// Opens the motion designer on a selection of clips, in a card along the
/// bottom of the editor window (`DraftCard`). While it is open the rest of
/// the editor is darkened and takes no input (`isActive`); clicking it
/// gives the card the keyboard. The card has its own undo, and each change it makes
/// reaches the project at once, so the timeline follows and the editor's
/// player plays it; the editor's history holds them back meanwhile.
/// **Done** keeps them, as one undo step, and **Cancel** (or closing the
/// panel) puts the clips back as they were, asking first if anything
/// changed. One run at a time.
///
/// The run's clips are locked while it is open (`ProjectState.lock`):
/// every edit from outside the panel that would change one of them (in a
/// timeline window, the scene splitter, a paste, a menu command, undo) is
/// refused with a beep, and only the panel writes them. Other clips stay
/// editable: only the timing of the clips the panel changed is written,
/// onto the project as it is at the time, so an edit made elsewhere
/// meanwhile stays, whether the run is kept or cancelled. Such an edit is
/// held back with the panel's, and recorded as a step of its own before
/// the panel's when it closes.
@MainActor @Observable
final class MotionDesignController {
    private(set) var session: MotionDesignSession?
    var isActive: Bool { session != nil }

    /// Applies an edit to the project: one undo step, or while the panel
    /// is open, part of the session's.
    @ObservationIgnored var onEdit: ((inout EditingProject) -> Void) -> Void = { _ in }
    /// The project's state, shared by its windows, which locks the run's
    /// clips while the panel is open.
    @ObservationIgnored var projectState: ProjectState?
    /// The key to the run's clips, while they are locked.
    @ObservationIgnored private var lockKey: UUID?
    /// The editor's history, which records the whole session as one step.
    @ObservationIgnored var history: ProjectHistory?
    /// The editor's player, which the panel's monitor shows and plays.
    @ObservationIgnored var playback: PlaybackModel?
    /// Stops the editor's own playback, so only the panel plays.
    @ObservationIgnored var onOpen: () -> Void = {}
    /// The scene analysis of each video, which sets the footage a clip may
    /// reach: its scene.
    @ObservationIgnored var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }

    /// The card the designer works in, while it is open, which the editor
    /// draws.
    private(set) var card: DraftCard?

    /// Opens the panel on the clips with these IDs, or says why it can't.
    func open(clips ids: Set<UUID>, in timelineID: UUID, of project: EditingProject) {
        if session != nil { bringToFront(); return }
        guard history?.refusesDesigner(on: timelineID) != true else { return }
        let editorWindow = NSApp.mainWindow ?? NSApp.keyWindow
        let run: MotionRun
        let tracks = sceneTracks()
        let footage = { (clip: TimelineClip) -> CMTimeRange? in
            guard case .media(let id) = clip.source else { return nil }
            return project.sceneFootage(of: clip, track: tracks[id])
        }
        switch MotionRun.opening(ids, in: timelineID, of: project, footage: footage) {
        case .success(let opened): run = opened
        case .failure(let error): return explain(error, ids: ids, in: timelineID, over: editorWindow)
        }
        onOpen()
        let session = MotionDesignSession(run: run, project: project, playback: playback ?? PlaybackModel())
        session.onDraftChange = { [weak self] write in self?.writeRun(write) }
        lockKey = projectState?.lock(Set(run.pieces.map(\.id)), in: timelineID)
        history?.beginGesture(quietly: true)
        self.session = session

        let names = run.pieces.compactMap { project.resolvedInfo(for: $0.clip.source)?.name }
        let title = names.count == 1 ? "Motion Designer: \(names[0])" : "Motion Designer: \(names.count) Clips"
        let undo = DraftUndo(
            manager: session.undoManager,
            canUndo: { [weak session] in session?.canUndo ?? false },
            canRedo: { [weak session] in session?.canRedo ?? false },
            undo: { [weak session] in session?.undo() },
            redo: { [weak session] in session?.redo() },
            stepAdded: { [weak session] in session?.noteOtherStep() }
        )
        let card = DraftCard(
            title: title, name: "Motion Designer", defaultHeight: 480, minimumHeight: 420,
            heightKey: Preferences.motionDesignerCardHeight,
            undo: undo,
            content: MotionDesignView(session: session),
            exits: AnyView(DraftCardFooter(
                undo: undo, cancelHelp: "Put the clips back as they were and close", doneHelp: "Keep the retiming and close",
                onCancel: { [weak self] in self?.requestClose() }, onDone: { [weak self] in self?.done() }
            )),
            onClose: { [weak self] in self?.requestClose() }
        )
        card.onQuit = { [weak self] in self?.closeForQuitting() ?? true }
        self.card = card
    }

    /// Before the app quits, which would save the retiming already in the
    /// project: asks whether to keep it or put the clips back, and closes;
    /// false to stay open.
    private func closeForQuitting() -> Bool {
        guard let session, let card else { return true }
        guard session.isChanged else { return tearDown() }
        switch card.askBeforeQuitting(canKeep: true) {
        case .keep: return tearDown()
        case .discard: return revertAndClose()
        case .stay: return false
        }
    }

    /// Why a selection can't open, on the editor window; a selection across
    /// layers can be nested into one and opened.
    private func explain(_ error: MotionRun.OpenError, ids: Set<UUID>, in timelineID: UUID, over editorWindow: NSWindow?) {
        let alert = NSAlert()
        switch error {
        case .nothingSelected:
            return
        case .severalLayers:
            alert.messageText = "These clips are on different layers"
            alert.informativeText = "The motion designer retimes clips on one layer. Put them in a new timeline to design them together as one clip."
            alert.addButton(withTitle: "Put in New Timeline")
            alert.addButton(withTitle: "Cancel")
        case .musicLayer:
            alert.messageText = "Songs can't be retimed here"
            alert.informativeText = "The motion designer retimes footage to the music. Select clips on a video or sound layer."
            alert.addButton(withTitle: "OK")
        case .reversed:
            alert.messageText = "A clip plays backwards"
            alert.informativeText = "The motion designer works on clips that play forwards. Turn off Reverse in the clip's Time settings to design it."
            alert.addButton(withTitle: "OK")
        case .looped:
            alert.messageText = "A clip is looped"
            alert.informativeText = "The motion designer works on clips that play their footage once. Choose Break Apart Loop in the clip's menu to design its iterations."
            alert.addButton(withTitle: "OK")
        }
        let nest = { [weak self] in
            self?.onEdit { project in
                _ = project.nestClips(ids, in: timelineID, named: project.newNestedTimelineName())
            }
        }
        if let window = editorWindow {
            alert.beginSheetModal(for: window) { response in
                if error == .severalLayers, response == .alertFirstButtonReturn { MainActor.assumeIsolated { nest() } }
            }
        } else if alert.runModal() == .alertFirstButtonReturn, error == .severalLayers {
            nest()
        }
    }

    /// Closes the panel if a clip of the run is gone from the project.
    func update(project: EditingProject) {
        guard let session else { return }
        let present = Set(project.timeline(id: session.run.timelineID)?.layers.flatMap(\.clips).map(\.id) ?? [])
        if !session.run.pieces.allSatisfy({ present.contains($0.id) }) { discardAndClose() }
    }

    /// Gives the card the keyboard.
    func bringToFront() {
        card?.focus()
    }

    /// Keeps the changes, already in the project, and closes.
    func done() {
        tearDown()
    }

    /// Cancel and the close button: closes, asking first when the draft
    /// differs from the project.
    func requestClose() {
        guard let session, let card else { return }
        guard session.isChanged else {
            tearDown()
            return
        }
        card.askToDiscard { [weak self] in self?.revertAndClose() }
    }

    /// Puts the clips back as they were when the panel opened, and closes.
    @discardableResult
    private func revertAndClose() -> Bool {
        if let session { writeRun(session.writeOpened) }
        return tearDown()
    }

    /// Closes without asking: the project has moved on without the clips.
    func discardAndClose() {
        tearDown()
    }

    /// Closes, recording what was changed while it was open: first what
    /// was edited elsewhere, as a step of its own, then the panel's
    /// retiming on top, so undoing the retiming keeps the other edits
    /// (`ProjectHistory.endDesigner`). False, with a beep and the panel
    /// left as it was, if the history can't keep them apart.
    @discardableResult
    private func tearDown() -> Bool {
        if let history {
            do { try history.checkCanEndDesigner() } catch {
                history.onRefused?()
                return false
            }
        }
        if let lockKey { projectState?.unlock(lockKey) }
        lockKey = nil
        if let history, let session, let current = history.current?() {
            var elsewhere = current
            session.writeOpened(into: &elsewhere)
            elsewhere.followShapes(from: current)
            do {
                try history.endDesigner(.gesture, elsewhere: elsewhere, designed: current)
            } catch {
                // Checked above, and unlocking doesn't change it.
                assertionFailure("\(error)")
                history.endGesture(elsewhere)
                history.projectDidChange(current)
            }
        } else {
            history?.endGesture()
        }
        session?.end()
        session = nil
        card?.end()
        card = nil
        return true
    }

    /// Writes the run's clips, as the owner of their lock.
    private func writeRun(_ write: (inout EditingProject) -> Void) {
        if let projectState, let lockKey {
            projectState.write(as: lockKey) { onEdit(write) }
        } else {
            onEdit(write)
        }
    }
}

/// What an edit refused by a clip lock does (`ProjectState.onRefused`):
/// says why in a note, which VoiceOver reads (`RefusalNotice`). A drag
/// refused at every step keeps the one note up.
@MainActor
enum ClipLockRefusal {
    static func signal() {
        RefusalNotice.shared.tell(message)
    }

    static let message = "That clip is open in the Motion Designer. Close the designer to edit it."
}
