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

    /// Each asset's media as its last replacement left it. Replacing can't
    /// be undone (media-replacement.md): restoring a snapshot keeps it.
    private var replacedMedia: [UUID: MediaClip] = [:]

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
        replacedMedia = [:]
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

    /// Whether the gesture under way is a quiet one: the motion designer's
    /// run, which holds the steps back for as long as it is open.
    var isGestureQuiet: Bool { isInGesture && !gestureNotified }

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

    private struct Session {
        /// The project as the session last told `onStep` of it.
        var last: EditingProject
        /// Told of each change that would have been a step, with the step
        /// it would have been.
        let onStep: (EditingProject, ProjectChange.Step?) -> Void
        /// The timeline whose clips a designer may open on over it (see
        /// `beginSession`).
        let hostedTimelineID: UUID?
    }

    /// The sessions open, the last of them the one told of changes.
    private var sessions: [Session] = []
    /// Whether a session holds the steps back (see `beginSession`).
    var isInSession: Bool { !sessions.isEmpty }

    /// Whether what holds the steps back lets a designer open over it on a
    /// clip of `timelineID`: the Pattern Designer's session on it, with
    /// nothing over that.
    func hostsDesigners(on timelineID: UUID?) -> Bool {
        timelineID != nil && !isInGesture && sessions.last?.hostedTimelineID == timelineID
    }

    /// Starts a session of edits that are one step when it ends, however
    /// many it holds, as a designer's are (the Keyframe Designer's): none
    /// is recorded until `endSession`. Unlike a gesture, a session holds
    /// gestures of its own (a drag in the designer), and each change that
    /// would have been a step, at the end of one or alone, goes to
    /// `onStep` instead, with its name and identity, for the session's
    /// own undo.
    ///
    /// With `hosting` a timeline, as the Pattern Designer's is its pattern,
    /// another designer may open over it on a clip there: its session holds
    /// changes from this one, which is told of them when it ends as the
    /// history would be, as the designer's one step.
    func beginSession(hosting timelineID: UUID? = nil, onStep: @escaping (EditingProject, ProjectChange.Step?) -> Void) {
        sessions.append(Session(last: current?() ?? baseline, onStep: onStep, hostedTimelineID: timelineID))
    }

    /// Ends the session, recording its changes, if any, as one step.
    /// `project` is the project as it is now, by default read from
    /// `current`.
    func endSession(_ project: EditingProject? = nil) {
        guard isInSession else { return }
        releaseSession()
        if let project = project ?? current?() { projectDidChange(project) }
    }

    /// Records the gesture's changes, if there were any, as one step.
    /// `project` is the project as it is now, by default read from `current`.
    func endGesture(_ project: EditingProject? = nil) {
        guard isInGesture else { return }
        let notifies = releaseGesture()
        if let project = project ?? current?() { projectDidChange(project) }
        if notifies { NotificationCenter.default.post(name: .valueGestureDidEnd, object: self) }
    }

    private func releaseSession() {
        sessions.removeLast()
        // A name given to one of its edits, which was no step here.
        nextStepName = nil
        forgetLastStep()
    }

    /// Ends a gesture nothing will end any more, keeping what it changed:
    /// a drag or a color being picked in a designer that is closing, whose
    /// views go with it. Left held, it kept every later step from being
    /// recorded, and the next designer from opening.
    func settleGesture() {
        willSettle?()
        endGesture()
    }

    /// Writes a drag held to one side to the project (`ProjectState.letGo`)
    /// before its gesture is ended for it.
    var willSettle: (() -> Void)?

    /// Whether the viewer is to be told the gesture ended.
    private func releaseGesture() -> Bool {
        let notifies = gestureNotified
        isInGesture = false
        gestureNotified = false
        forgetLastStep()
        return notifies
    }

    /// What holds a designer's changes back while it is open: a gesture
    /// (the motion designer's) or a session (the Keyframe Designer's).
    enum DesignerHold {
        case gesture
        case session
    }

    /// Why a designer's changes couldn't be recorded as steps of their own.
    enum DesignerEndError: Error, Equatable {
        /// Done was pressed inside an undo group someone else opened in
        /// the event's: ending it would only make a group within theirs,
        /// which one undo still takes whole.
        case insideUndoGroup(level: Int)
    }

    /// Throws if `endDesigner` can't keep the two steps apart, before
    /// anything has changed, so the designer can stay open.
    func checkCanEndDesigner() throws {
        guard let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else { return }
        if undoManager.groupingLevel > 1 { throw DesignerEndError.insideUndoGroup(level: undoManager.groupingLevel) }
    }

    /// Ends a designer's hold and records what changed while it was open as
    /// two steps, each undone on its own: first `elsewhere`, the project
    /// with the designer's own changes taken out (edits made meanwhile in a
    /// Timeline window, by a script, an import finishing), then `designed`,
    /// the project as it is, under `name` if given (code-review-notes.md,
    /// F144). Neither merges with a step before or after it, however soon.
    /// Cancel, having put the designer's changes back, passes the same
    /// project as both, which records at most the one step.
    ///
    /// The window's undo manager groups what is registered in one event,
    /// and Done's press records both, so the event's group is ended between
    /// them and another begun, which the event's end closes in its place.
    /// Foundation opens a group on its own only once an event: with none
    /// begun, the second registration raises. Pressed inside a group of
    /// someone else's, nothing changes and this throws (see
    /// `checkCanEndDesigner`). During an undo or redo (a designer closing
    /// because its clip went), both are registered in that one's group.
    func endDesigner(_ hold: DesignerHold, elsewhere: EditingProject, designed: EditingProject, name: String? = nil, at date: Date = Date()) throws {
        try checkCanEndDesigner()
        var notifies = false
        switch hold {
        case .gesture where isInGesture: notifies = releaseGesture()
        case .session where isInSession:
            releaseSession()
            // One within the session is over with it (`settleGesture`).
            if isInGesture { notifies = releaseGesture() }
        default: break
        }
        defer {
            forgetLastStep()
            if notifies { NotificationCenter.default.post(name: .valueGestureDidEnd, object: self) }
        }
        // Still held by something else: as `projectDidChange` would.
        guard !isInGesture else { return }
        if isInSession {
            tellSession(elsewhere)
            return tellSession(designed, as: name)
        }
        let recordedElsewhere = record(elsewhere, now: date, merging: false)
        guard designed != elsewhere else { return }
        if recordedElsewhere { beginEventStep() }
        if let name { nextStepName = name }
        record(designed, now: date, merging: false)
    }

    /// Ends the undo group the step just registered went into, at the top
    /// level, and begins another for the next step, which whoever opened
    /// the first (the event's end, by default) closes in its place.
    private func beginEventStep() {
        guard let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else { return }
        guard undoManager.groupingLevel == 1 else {
            // Checked before anything was recorded; never so.
            return assertionFailure("Undo grouping level \(undoManager.groupingLevel) after recording a step")
        }
        undoManager.endUndoGrouping()
        undoManager.beginUndoGrouping()
    }

    /// So the next change is a step of its own, not merged into the last.
    func forgetLastStep() {
        lastRecordedAt = nil
        lastRecordedIdentity = nil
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

    /// Takes on the replacement of `assetID`'s file in `replaced`, without
    /// recording an edit; undo and redo keep it from then on, whichever
    /// step they restore, as they keep a save's moves. Apply the same
    /// replacement to the live project.
    func adoptReplacement(of assetID: UUID, in replaced: EditingProject) {
        guard let media = replaced.mediaClip(id: assetID) else { return }
        replacedMedia[assetID] = media
        if let index = baseline.clips.firstIndex(id: assetID) { baseline.clips[index].takeFile(of: media) }
    }

    /// `snapshot` with every replaced asset's file as replacing left it,
    /// at the place saves have moved it to.
    private func relocated(_ snapshot: EditingProject) -> EditingProject {
        guard !mediaMoves.isEmpty || !replacedMedia.isEmpty else { return snapshot }
        var project = snapshot
        for index in project.clips.indices {
            if let media = replacedMedia[project.clips[index].id] { project.clips[index].takeFile(of: media) }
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
        if isInSession { return tellSession(project) }
        record(project, now: now, merging: true)
    }

    /// Tells the session open of a change, called `name` if one is given:
    /// a designer's that was open over it, which merges with no other.
    private func tellSession(_ project: EditingProject, as name: String? = nil) {
        guard let session = sessions.last, project != session.last else { return }
        sessions[sessions.count - 1].last = project
        // A step named beforehand is one of its own here too: each press of
        // the pen, however soon after the last.
        let given = name ?? nextStepName
        nextStepName = nil
        let step = given.map { ProjectChange.Step(name: $0, identity: UUID().hashValue) }
            ?? ProjectChange.step(from: session.last, to: project, scenes: scenes)
        session.onStep(project, step)
    }

    /// Records `project` as a step, or, if `merging`, merges it into the
    /// last when it is the same edit soon after; true if a step was
    /// registered.
    @discardableResult
    private func record(_ project: EditingProject, now: Date, merging: Bool) -> Bool {
        guard project != baseline else { return false }
        let before = baseline
        baseline = project
        defer { changeLanded?() }
        if let name = nextStepName {
            nextStepName = nil
            forgetLastStep()
            registerUndo(restoring: before, name: name)
            return true
        }
        let step = ProjectChange.step(from: before, to: project, scenes: scenes)

        if merging,
           let last = lastRecordedAt,
           now.timeIntervalSince(last) < Self.coalescingInterval,
           step?.identity == lastRecordedIdentity,
           undoManager?.canUndo == true {
            lastRecordedAt = now
            return false
        }
        lastRecordedAt = now
        lastRecordedIdentity = step?.identity
        registerUndo(restoring: before, name: step?.name)
        return true
    }

    /// How many steps have been registered, undoing and redoing included:
    /// it changes each time the project moves to another step, and not
    /// when a change merges into the last. Pruning the render cache keeps
    /// what the step before used (`RenderUse`).
    private(set) var stepsRegistered = 0

    /// Whether changes are held back by a gesture or session, so the
    /// project as it is now isn't a step yet.
    var isHoldingChanges: Bool { isInGesture || isInSession }

    private func registerUndo(restoring snapshot: EditingProject, name: String?) {
        stepsRegistered += 1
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
        // Nor under a designer's session, whose changes aren't steps here
        // yet: what was undone was the step before it opened, adding the
        // effect being designed.
        if isInSession { return refuse(snapshot, name: name) }
        if let canRestore, !canRestore(snapshot) { return refuse(snapshot, name: name) }
        let current = baseline
        baseline = snapshot
        forgetLastStep()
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
