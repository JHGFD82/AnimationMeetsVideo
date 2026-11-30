import Foundation

/// Undo and redo for the project, built on the window's `UndoManager` so the
/// Edit menu and Cmd+Z work natively.
///
/// Edits are detected by comparing the project to a baseline rather than at
/// each call site, so every change is undoable, including ones added later.
/// Each step is named for the Edit menu by `ProjectChange` (what was done
/// to which clip). Changes in quick succession merge into one undo step
/// only when they are the same edit to the same things (stepping one
/// control with the arrow keys), told by the step's hidden identity.
@MainActor
final class ProjectHistory {
    static let coalescingInterval: TimeInterval = 0.5

    private(set) var baseline: EditingProject
    private var lastRecordedAt: Date?
    /// The identity of the last step recorded, which a quick change
    /// merges into only when it is the same edit to the same things.
    private var lastRecordedIdentity: Int?
    /// Where saves moved each asset's file, in order. Undo snapshots taken
    /// before a move still hold the old place; restoring one applies these.
    private var mediaMoves: [UUID: [MediaMove]] = [:]

    private struct MediaMove {
        var from: URL
        var to: URL
        var stamp: FileStamp?
    }

    var undoManager: UndoManager?
    /// Writes a restored snapshot back into the app's project state.
    var restore: ((EditingProject) -> Void)?
    /// Reads the app's project state as it is now.
    var current: (() -> EditingProject)?
    /// The scenes of a video in a project, once found, so a step's name
    /// can say which scene a clip plays (see `ProjectChange`).
    var scenes: ProjectChange.SceneLookup?
    /// Called when an edit has landed: recorded as a step or merged into
    /// the last one, at the end of a gesture (never during one), or undone
    /// or redone. Saving after every change listens here.
    var changeLanded: (() -> Void)?
    /// Whether undo or redo may put back a snapshot: not one that changes
    /// a clip the motion designer has open (`ProjectState.allows`).
    var canRestore: ((EditingProject) -> Bool)?
    /// Called when undo or redo is refused; the app beeps.
    var onRefused: (() -> Void)?

    init(project: EditingProject) {
        baseline = project
    }

    /// Starts a fresh history for a newly created or opened project.
    func reset(to project: EditingProject) {
        baseline = project
        nextStepName = nil
        lastRecordedAt = nil
        lastRecordedIdentity = nil
        mediaMoves = [:]
        undoManager?.removeAllActions()
    }

    /// Applies a change to the baseline so it is not recorded as an edit,
    /// such as media URLs being rewritten by a save. Apply the same change to
    /// the live project.
    func adopt(_ change: (inout EditingProject) -> Void) {
        change(&baseline)
    }

    /// The name the next step is recorded under, in place of the one
    /// `ProjectChange` would give it by comparing (see `nameNextStep`).
    private var nextStepName: String?

    /// Records the next change as a step of its own named `name`, never
    /// merged with the one before: a script's run, which `ProjectChange`
    /// would call "Edit …" for whichever change it compared first.
    func nameNextStep(_ name: String) {
        nextStepName = name
    }

    /// Whether a gesture holds the changes back (see `beginGesture`).
    private(set) var isInGesture = false
    /// Whether the gesture under way told the viewer it began.
    private var gestureNotified = false

    /// Starts a gesture, such as dragging a value, whose changes are one
    /// step however long it takes: they aren't recorded until `endGesture`,
    /// so the project can be put back as it was in the meantime (Escape)
    /// without leaving a step behind. Unless `quietly`, the viewer is told,
    /// and holds back swapping its player until the gesture ends; a
    /// session of edits the viewer should follow as they are made (the
    /// motion designer's) is quiet.
    func beginGesture(quietly: Bool = false) {
        isInGesture = true
        gestureNotified = !quietly
        if !quietly { NotificationCenter.default.post(name: .valueGestureDidBegin, object: self) }
    }

    /// Whether a session holds the steps back (see `beginSession`).
    private(set) var isInSession = false
    /// The project as the session last told `sessionStep` of it.
    private var sessionLast: EditingProject?
    /// Told, while a session is open, of each change that would have been
    /// a step, with the step it would have been.
    private var sessionStep: ((EditingProject, ProjectChange.Step?) -> Void)?

    /// Starts a session of edits that are one step when it ends, however
    /// many it holds, as a designer's are (the Keyframe Designer's): none
    /// is recorded until `endSession`. Unlike a gesture, a session holds
    /// gestures of its own (a drag in the designer), and each change that
    /// would have been a step, at the end of one or alone, goes to
    /// `onStep` instead, with its name and identity, for the session's
    /// own undo.
    func beginSession(onStep: @escaping (EditingProject, ProjectChange.Step?) -> Void) {
        isInSession = true
        sessionLast = current?() ?? baseline
        sessionStep = onStep
    }

    /// Ends the session, recording its changes, if any, as one step.
    /// `project` is the project as it is now, by default read from
    /// `current`.
    func endSession(_ project: EditingProject? = nil) {
        guard isInSession else { return }
        isInSession = false
        sessionLast = nil
        sessionStep = nil
        lastRecordedAt = nil
        lastRecordedIdentity = nil
        if let project = project ?? current?() { projectDidChange(project) }
    }

    /// Records the gesture's changes, if there were any, as one step.
    /// `project` is the project as it is now, by default read from `current`.
    func endGesture(_ project: EditingProject? = nil) {
        guard isInGesture else { return }
        isInGesture = false
        lastRecordedAt = nil
        lastRecordedIdentity = nil
        if let project = project ?? current?() { projectDidChange(project) }
        if gestureNotified { NotificationCenter.default.post(name: .valueGestureDidEnd, object: self) }
        gestureNotified = false
    }

    /// Takes on the file locations a save gave the assets of `original` in
    /// `saved`, without recording an edit. Undo and redo apply them too, so
    /// stepping back past Save As doesn't point assets at the files' old
    /// places, which may be in the package the project was saved from.
    /// Apply the same locations to the live project.
    func adoptMediaLocations(of original: EditingProject, from saved: EditingProject) {
        baseline.applyMediaLocations(from: saved)
        for clip in original.clips {
            guard let from = clip.url, let moved = saved.mediaClip(id: clip.id), let to = moved.url, to != from else { continue }
            mediaMoves[clip.id, default: []].append(MediaMove(from: from, to: to, stamp: moved.acceptedStamp))
        }
    }

    /// `snapshot` with every asset at the place saves have moved its file to.
    private func relocated(_ snapshot: EditingProject) -> EditingProject {
        guard !mediaMoves.isEmpty else { return snapshot }
        var project = snapshot
        for index in project.clips.indices {
            for move in mediaMoves[project.clips[index].id] ?? [] where project.clips[index].url == move.from {
                project.clips[index].url = move.to
                project.clips[index].acceptedStamp = move.stamp
            }
        }
        return project
    }

    /// Call whenever the project value changes.
    func projectDidChange(_ project: EditingProject, now: Date = Date()) {
        guard !isInGesture else { return }
        if isInSession {
            guard let last = sessionLast, project != last else { return }
            sessionLast = project
            sessionStep?(project, ProjectChange.step(from: last, to: project, scenes: scenes))
            return
        }
        guard project != baseline else { return }
        let before = baseline
        baseline = project
        defer { changeLanded?() }
        if let name = nextStepName {
            nextStepName = nil
            lastRecordedAt = nil
            lastRecordedIdentity = nil
            return registerUndo(restoring: before, name: name)
        }
        let step = ProjectChange.step(from: before, to: project, scenes: scenes)

        if let last = lastRecordedAt,
           now.timeIntervalSince(last) < Self.coalescingInterval,
           step?.identity == lastRecordedIdentity,
           undoManager?.canUndo == true {
            lastRecordedAt = now
            return
        }
        lastRecordedAt = now
        lastRecordedIdentity = step?.identity
        registerUndo(restoring: before, name: step?.name)
    }

    private func registerUndo(restoring snapshot: EditingProject, name: String?) {
        undoManager?.registerUndo(withTarget: self) { history in
            MainActor.assumeIsolated { history.apply(snapshot, name: name) }
        }
        if let name { undoManager?.setActionName(name) }
    }

    private func apply(_ snapshot: EditingProject, name: String?) {
        // Taken before a package changed while the app ran, perhaps.
        var snapshot = relocated(snapshot)
        snapshot.fitPackageEffects()
        // Made from the analysis and expression results that have arrived
        // since the step was taken, as arriving made them in the baseline
        // (`adopt`): restored with keyframes made without them, the editor
        // made them again after the undo, and that write was recorded as a
        // new step, which cleared the redo stack and left undo restoring
        // the same step again (code-review-notes.md, F81).
        _ = snapshot.refreshKeyframing()
        if let canRestore, !canRestore(snapshot) { return refuse(snapshot, name: name) }
        let current = baseline
        baseline = snapshot
        lastRecordedAt = nil
        lastRecordedIdentity = nil
        restore?(snapshot)
        // Registered while undoing this becomes the redo step, and vice
        // versa, under the same name.
        registerUndo(restoring: current, name: name)
        changeLanded?()
    }

    /// An undo refused: nothing changes, and the step goes back on the
    /// undo stack once the undo manager has finished taking it off, so a
    /// later undo can still take it. That clears the redo stack, as any
    /// new step would. A redo refused is lost.
    private func refuse(_ snapshot: EditingProject, name: String?) {
        onRefused?()
        guard undoManager?.isUndoing == true else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.registerUndo(restoring: snapshot, name: name) }
        }
    }
}

extension Notification.Name {
    /// A gesture of many small edits (dragging a value) began or ended. The
    /// viewer holds its picture while one is going and shows the result
    /// when it ends.
    static let valueGestureDidBegin = Notification.Name("valueGestureDidBegin")
    static let valueGestureDidEnd = Notification.Name("valueGestureDidEnd")
}
