import Foundation
import Observation

/// A Keyframe or Mask Designer's run, from opening to Done or Cancel, with an undo
/// of its own, as the motion designer's is (`MotionDesignSession`): its
/// changes reach the project as they are made, so the viewer and the
/// timeline follow, while the editor's history holds them back
/// (`ProjectHistory.beginSession`). **Done** records them as one step
/// there; **Cancel** puts the clip back as it was when the designer
/// opened, and leaves no step.
///
/// Each change the history would have made a step of while the session is
/// open is a step here instead, named as the editor would have named it
/// (`ProjectChange`) and merged with the one before in the same way (the
/// same edit to the same things, in quick succession). A step holds what
/// the designer changes of its clip (`Parts`): undoing it puts those back.
@MainActor @Observable
final class KeyframeDesignSession {
    /// The parts of a clip the Keyframe Designer changes: its effects, its
    /// sound's effects and its volume, which hold the controls it drives
    /// and the Keyframing effects driving them.
    struct Parts: Equatable {
        var effects: [Effect]
        var audioEffects: [Effect]
        var volume: AnimatedValue<Double>
        /// Its transitions, only in the Transition Designer's run: with any
        /// other open, a transition is the editor's to change and undo.
        var transitions: Transitions?

        struct Transitions: Equatable {
            var wayIn: ClipTransition?
            var wayOut: ClipTransition?
        }

        init(of clip: TimelineClip, withTransitions: Bool = false) {
            effects = clip.effects
            audioEffects = clip.audioEffects
            volume = clip.volume
            if withTransitions { transitions = Transitions(wayIn: clip.transitionIn, wayOut: clip.transitionOut) }
        }

        func write(into clip: inout TimelineClip) {
            clip.effects = effects
            clip.audioEffects = audioEffects
            clip.volume = volume
            if let transitions {
                clip.transitionIn = transitions.wayIn
                clip.transitionOut = transitions.wayOut
            }
        }
    }

    let key: KeyframeDesignerKey
    /// The clip's parts as they were when the designer opened.
    let opened: Parts
    /// The parts the person started from: `opened`, but for what the
    /// designer made to work on (a Combined Mask), which isn't a change of
    /// theirs to ask about or undo.
    let started: Parts
    @ObservationIgnored let undoManager = UndoManager()

    /// The parts as the last step left them.
    @ObservationIgnored private var last: Parts
    @ObservationIgnored private var lastStepAt: Date?
    @ObservationIgnored private var lastIdentity: Int?
    /// Writes parts to the clip, through the editor (`KeyframeGraphHUDs.onEdit`).
    @ObservationIgnored private let write: (Parts) -> Void
    /// Whether a gesture (a drag in the designer) is under way, which undo
    /// waits for.
    @ObservationIgnored private let isInGesture: () -> Bool
    /// Counts changes to the undo stack, which `UndoManager` doesn't
    /// publish, so Undo and Redo follow it.
    private var undoRevision = 0

    init(key: KeyframeDesignerKey, opened: Parts, started: Parts? = nil, write: @escaping (Parts) -> Void, isInGesture: @escaping () -> Bool = { false }) {
        self.key = key
        self.opened = opened
        self.started = started ?? opened
        last = self.started
        self.write = write
        self.isInGesture = isInGesture
        // Each step opens its own group (`register`).
        undoManager.groupsByEvent = false
    }

    /// The clip's parts in `project`, or nil when the clip is gone.
    func parts(in project: EditingProject) -> Parts? {
        project.clipAndLayer(key.clipID, in: key.timelineID).map { Parts(of: $0.clip, withTransitions: opened.transitions != nil) }
    }

    /// Whether the clip differs from how the person found it.
    func isChanged(in project: EditingProject) -> Bool {
        parts(in: project).map { $0 != started } ?? false
    }

    // MARK: Steps

    /// A change the editor's history held back (`ProjectHistory`
    /// session): a step here when it changed the clip's parts, merged into
    /// the last one when it is the same edit to the same things soon after.
    func record(_ project: EditingProject, step: ProjectChange.Step?, now: Date = Date()) {
        guard let parts = parts(in: project), parts != last else { return }
        defer {
            last = parts
            undoRevision += 1
        }
        if let lastStepAt, now.timeIntervalSince(lastStepAt) < ProjectHistory.coalescingInterval,
           let identity = step?.identity, identity == lastIdentity, undoManager.canUndo {
            self.lastStepAt = now
            return
        }
        lastStepAt = now
        lastIdentity = step?.identity
        register(restoring: last, name: step?.name)
    }

    /// A step of its own, in a group of its own unless one is open (an
    /// undo's, whose way back this is), whatever event it came in.
    private func register(restoring parts: Parts, name: String?) {
        let opens = undoManager.groupingLevel == 0
        if opens { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.apply(parts, name: name) }
        }
        if let name { undoManager.setActionName(name) }
        if opens { undoManager.endUndoGrouping() }
    }

    /// Puts `parts` on the clip, as undo or redo: what it replaces is the
    /// way back, under the same name.
    private func apply(_ parts: Parts, name: String?) {
        let current = last
        last = parts
        lastStepAt = nil
        lastIdentity = nil
        register(restoring: current, name: name)
        // `last` is already these, so the change coming back to `record`
        // is no step.
        write(parts)
        undoRevision += 1
    }

    /// A step that isn't one of its own went on its undo stack, or came off
    /// (`DraftUndo.stepAdded`): the next change is a step after it.
    func noteOtherStep() {
        lastStepAt = nil
        lastIdentity = nil
        undoRevision += 1
    }

    // MARK: Undo

    /// Whether there is a step to undo; not during a drag, whose start the
    /// undo would land under.
    var canUndo: Bool {
        _ = undoRevision
        return undoManager.canUndo && !isInGesture()
    }

    var canRedo: Bool {
        _ = undoRevision
        return undoManager.canRedo && !isInGesture()
    }

    /// The run's undo, for its card and footer.
    var draftUndo: DraftUndo {
        DraftUndo(
            manager: undoManager, canUndo: { [weak self] in self?.canUndo ?? false }, canRedo: { [weak self] in self?.canRedo ?? false },
            undo: { [weak self] in self?.undo() }, redo: { [weak self] in self?.redo() },
            stepAdded: { [weak self] in self?.noteOtherStep() }
        )
    }

    var undoTitle: String {
        _ = undoRevision
        return undoManager.undoMenuItemTitle
    }

    var redoTitle: String {
        _ = undoRevision
        return undoManager.redoMenuItemTitle
    }

    func undo() {
        guard canUndo else { return }
        undoManager.undo()
    }

    func redo() {
        guard canRedo else { return }
        undoManager.redo()
    }

    /// Puts the clip back as it was when the designer opened, for Cancel,
    /// with no step.
    func revert() {
        last = opened
        write(opened)
        undoManager.removeAllActions()
        undoRevision += 1
    }
}
