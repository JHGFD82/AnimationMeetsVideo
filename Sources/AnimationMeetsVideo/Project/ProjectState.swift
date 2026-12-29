import Foundation
import Observation

/// The project being edited, which the app's views read and write through
/// `value`, as a binding to it.
///
/// A value drag holds its steps to one side: what a step inside `hold`
/// writes goes to `held`, which only the viewer and the dragged field
/// follow, and the project takes the drag's last value once, when it ends.
/// Written to the project, every step ran the bodies of the whole editor
/// again, which read the project from its root down (about 17 ms a step
/// with the effects panel open); held, a step costs what the viewer does.
///
/// What follows a held drag, and what doesn't:
/// - The viewer, the sound and the graph windows follow (the editor's
///   surface reads `held` for them), since they are the point of dragging.
/// - The row being dragged follows: its field shows the number, the other
///   axis of a linked control, a sound row's slider and an animated
///   control's keyframes (a value dragged where it has none gets one, in its
///   diamond and its lane, at once) and its reset button, which appears
///   with the first step (`ResetWhenChanged`, a view of its own, so the
///   rows around it aren't redrawn), read `held`, so the control is
///   consistent with itself.
/// - A viewer handle's drag has no row of its own, so the rows of what it
///   changes follow instead (`heldParts`): an effect's control rows and
///   the clip's anchor point row, so the number moves with the handle.
/// - Everything else shows the project as it was until the drag ends: the
///   Inspector's numbers and other copies of the value, the timeline's
///   volume lines and lanes, the EQ's band rows beside its
///   graph, thumbnails. Each would run again on every step,
///   which is what holding the drag avoids, and each is a second place
///   for what the dragged control already shows. Autosave and undo see the
///   project before the drag.
///
/// Each step is worked out from the project as it was before the drag
/// (a dragged field sets the value the drag has reached, not a change to
/// it), so `held` is always the whole drag so far. The writes inside one
/// step follow each other, though: a step that sets two things (a box's
/// frequencies and its levels) keeps both.
@MainActor
@Observable
final class ProjectState {
    private var committed: EditingProject
    /// Each timeline's loop region, kept the same in the players of all
    /// the project's windows (`LoopRegions`). Not part of the project:
    /// looping is never an edit, though the region's changes are undone
    /// with the project's (`LoopUndo`).
    @ObservationIgnored let loopRegions = LoopRegions()
    /// The project with the drag so far, while one is held; nil otherwise.
    private(set) var held: EditingProject?
    /// The effects, and the clips for their anchor point, whose effects
    /// panel rows show `held` during the drag, though they aren't the row
    /// being dragged: what a viewer handle changes (`showHeld`). Set once
    /// as a drag begins changing them, rather than every step, so a row
    /// reading it is redrawn on each step only when it is one of them.
    private(set) var heldParts: Set<UUID> = []
    /// Between `beginHold` and `endHold`, until `letGo`.
    @ObservationIgnored private(set) var isHolding = false
    /// Inside `hold`: writes go to `held`.
    @ObservationIgnored private var isCapturing = false
    /// What the step has written so far, which its next write starts from.
    @ObservationIgnored private var stepResult: EditingProject?

    init(_ project: EditingProject) {
        committed = project
        committed.stampEdit(since: nil)
    }

    /// The project. Read during a drag, it is the project from before it.
    /// A write that would change a locked clip, by anyone but the clip's
    /// owner, is refused (`lock(_:in:)`), and so is one that changes by
    /// hand the keyframes a Keyframing effect made (`Refusal`).
    var value: EditingProject {
        get { isCapturing ? stepResult ?? committed : committed }
        set {
            if let refusal = write(newValue) { onRefused(refusal) }
        }
    }

    /// Writes the project as setting `value` does, but returns why when it
    /// is refused, for a writer that says so itself.
    ///
    /// Copies of a shape in patterns change with it in the same write
    /// (`followShapes`), so that a designer closing at once finds them as
    /// they should be. A held drag's do once it is let go.
    func write(_ project: EditingProject) -> Refusal? {
        if let refusal = reasonToRefuse(project) { return refusal }
        var project = project
        if !isCapturing, isEdit { project.followShapes(from: value) }
        // Every write is an edit, which views tell by its stamp
        // rather than by comparing projects (see `EditStamp`).
        var stamped = project
        stamped.stampEdit(since: value)
        if isCapturing {
            held = stamped
            stepResult = stamped
        } else {
            committed = stamped
        }
        return nil
    }

    /// Starts holding a drag's steps (see `hold`).
    func beginHold() {
        isHolding = true
        held = nil
        heldParts = []
    }

    /// Has the rows of `parts` (effect IDs, and clip IDs for the anchor
    /// point) show the held drag (`heldParts`).
    func showHeld(_ parts: Set<UUID>) {
        guard isHolding, parts != heldParts else { return }
        heldParts = parts
    }

    /// Runs a step of the drag, whose writes to `value` go to `held` while
    /// the drag is held. Once let go, or without a drag, they go to the
    /// project.
    func hold(_ step: () -> Void) {
        guard isHolding else { return step() }
        isCapturing = true
        stepResult = nil
        defer { isCapturing = false }
        step()
    }

    /// Stops holding and drops what was held. The drag's owner then writes
    /// its last value to the project, or nothing, if it was cancelled.
    func endHold() {
        isHolding = false
        held = nil
        if !heldParts.isEmpty { heldParts = [] }
    }

    /// Writes the drag so far to the project and lets the rest of it go
    /// straight there too, for a step the viewer can't draw from `held`
    /// alone (it changed what the player is built from, or it is playing).
    func letGo() {
        guard isHolding else { return }
        isHolding = false
        if var held {
            if held.followShapes(from: committed) { held.stampEdit(since: committed) }
            committed = held
        }
        held = nil
        if !heldParts.isEmpty { heldParts = [] }
    }

    // MARK: Locked clips

    /// Clips a tool edits itself while it is open, which nothing else may
    /// change meanwhile: the motion designer's run. The tool writes them as
    /// their owner (`write(as:_:)`).
    struct ClipLock: Equatable {
        let timelineID: UUID
        let clipIDs: Set<UUID>

        /// Whether going from `old` to `new` changes one of the clips:
        /// anything about it, its layer, or its being there at all. A
        /// different project (one opened in its place) changes nothing.
        func isChanged(from old: EditingProject, to new: EditingProject) -> Bool {
            guard old.id == new.id else { return false }
            for id in clipIDs {
                let before = old.clipAndLayer(id, in: timelineID), after = new.clipAndLayer(id, in: timelineID)
                if before?.clip != after?.clip || before?.layer.id != after?.layer.id { return true }
            }
            return false
        }
    }

    /// A timeline a tool edits in one window while it is open, as the Pattern
    /// Designer does its pattern. That window goes on editing it by every
    /// means it has; the project's other windows, and scripts, may not.
    struct TimelineLock: Equatable {
        let timelineID: UUID
        /// The window it is edited in (`subscript(from:)`); nil for one that
        /// doesn't say which it is.
        let window: UUID?
        /// The media and timelines the tool may put back on it, by its undo
        /// or by being cancelled, which nobody may delete or replace meanwhile.
        var kept: Set<UUID> = []

        /// Why going from `old` to `new`, written in `writer`, is refused.
        func refusal(from old: EditingProject, to new: EditingProject, in writer: UUID?) -> Refusal? {
            guard old.id == new.id, let before = old.timeline(id: timelineID) else { return nil }
            guard let after = new.timeline(id: timelineID) else { return .lockedTimeline(timelineID) }
            if writer != window, before != after { return .lockedTimeline(timelineID) }
            for id in kept {
                if let media = old.mediaClip(id: id) {
                    // Replaced by another take, what the tool may put back
                    // would no longer fit it.
                    guard let now = new.mediaClip(id: id), now.kind == media.kind, now.duration == media.duration else { return .keptItem(id) }
                } else if old.timeline(id: id) != nil, new.timeline(id: id) == nil {
                    return .keptItem(id)
                }
            }
            return nil
        }
    }

    /// Who is writing: anyone, a lock's owner, the editor bringing what
    /// follows from an edit up to date (`writeDerived`), or undo, redo or
    /// a load putting a whole project in place (`writeRestored`).
    private enum Writer {
        case anyone
        case owner(UUID)
        case derived
        case restoring
    }

    /// Why a write was refused.
    enum Refusal: Equatable {
        /// It would change a clip a tool has locked.
        case lockedClip
        /// It would change by hand the keyframes of a control a Keyframing
        /// effect drives, which the effect would write over the next time
        /// it made them: they are baked first, or the method taken away
        /// (see docs/keyframing-effects.md, "Editing by hand").
        case drivenKeyframes(DrivenKeyframesEdit)
        /// It would change a timeline open in a tool in another window, or
        /// delete it in any (`TimelineLock`).
        case lockedTimeline(UUID)
        /// It would delete, or replace with another take, media or a timeline
        /// that one uses.
        case keptItem(UUID)
    }

    @ObservationIgnored private var locks: [UUID: ClipLock] = [:]
    @ObservationIgnored private var heldTimelines: [UUID: TimelineLock] = [:]
    @ObservationIgnored private var writer = Writer.anyone
    /// Whether what is written is an edit, which others follow, rather than
    /// what follows from one or a project put back.
    private var isEdit: Bool {
        switch writer {
        case .anyone, .owner: true
        case .derived, .restoring: false
        }
    }
    /// The window being written from (`subscript(from:)`).
    @ObservationIgnored private var writingWindow: UUID?
    /// The clips locked now, for views to show them as such.
    private(set) var lockedClipIDs: Set<UUID> = []
    /// Called when a write is refused, with why; the app beeps for a
    /// locked clip and explains a driven control's keyframes.
    @ObservationIgnored var onRefused: (Refusal) -> Void = { _ in }

    /// The locks held now, for a script's run to refuse changes to their
    /// clips line by line (`ProjectBridge`).
    var clipLocks: [ClipLock] { Array(locks.values) }

    /// The timelines locked now, for the same.
    var timelineLocks: [TimelineLock] { Array(heldTimelines.values) }

    /// The project as one of its windows reads and writes it, so that a
    /// timeline being edited there (`TimelineLock`) takes its writes. Made
    /// by key path, a binding to it is the same one at each redraw.
    subscript(from window: UUID?) -> EditingProject {
        get { value }
        set { write(from: window) { value = newValue } }
    }

    /// Runs `body`, whose writes are the window's.
    func write(from window: UUID?, _ body: () -> Void) {
        let outer = writingWindow
        writingWindow = window
        defer { writingWindow = outer }
        body()
    }

    /// Locks a timeline against writes from anywhere but `window`, and gives
    /// the key that owns it.
    func lock(timeline id: UUID, for window: UUID?, keeping kept: Set<UUID>) -> UUID {
        let key = UUID()
        heldTimelines[key] = TimelineLock(timelineID: id, window: window, kept: kept)
        return key
    }

    /// Keeps more media and timelines from being deleted.
    func keep(_ items: Set<UUID>, for key: UUID) {
        heldTimelines[key]?.kept.formUnion(items)
    }

    /// Locks clips of a timeline against every write but their owner's,
    /// and gives the key that owns them.
    func lock(_ clipIDs: Set<UUID>, in timelineID: UUID) -> UUID {
        let key = UUID()
        locks[key] = ClipLock(timelineID: timelineID, clipIDs: clipIDs)
        lockedClipIDs.formUnion(clipIDs)
        return key
    }

    func unlock(_ key: UUID) {
        locks[key] = nil
        heldTimelines[key] = nil
        lockedClipIDs = locks.values.reduce(into: []) { $0.formUnion($1.clipIDs) }
    }

    /// Runs `body`, whose writes may change the clips `key` locks.
    func write(as key: UUID, _ body: () -> Void) {
        let outer = writer
        writer = .owner(key)
        defer { writer = outer }
        body()
    }

    /// Runs `body`, whose writes bring what follows from an edit up to date
    /// (keyframing effects making their keyframes again), which locked
    /// clips take too: they aren't an edit of anyone's.
    func writeDerived(_ body: () -> Void) {
        let outer = writer
        writer = .derived
        defer { writer = outer }
        body()
    }

    /// Runs `body`, whose writes put a whole project in place: as it was
    /// at an earlier step (undo and redo), or as its file has it (opened,
    /// or changed outside the app). Locked clips refuse them as they do
    /// anyone's, but one that changes a driven control's keyframes is
    /// taken: nobody edited them by hand just now, and refusing it would
    /// leave the history, or what was saved, apart from the project.
    func writeRestored(_ body: () -> Void) {
        let outer = writer
        writer = .restoring
        defer { writer = outer }
        body()
    }

    /// Whether anyone in `window` may make the project `project`, as undo
    /// would.
    func allows(_ project: EditingProject, from window: UUID? = nil) -> Bool {
        !locks.values.contains { $0.isChanged(from: value, to: project) }
            && !heldTimelines.values.contains { $0.refusal(from: value, to: project, in: window) != nil }
    }

    /// Why the writer now may not make the project `project`, if it may
    /// not.
    private func reasonToRefuse(_ project: EditingProject) -> Refusal? {
        if case .derived = writer { return nil }
        let current = value
        if !locks.isEmpty {
            let locked: Bool
            if case .owner(let key) = writer {
                locked = locks.contains { $0.key != key && $0.value.isChanged(from: current, to: project) }
            } else {
                locked = locks.values.contains { $0.isChanged(from: current, to: project) }
            }
            if locked { return .lockedClip }
        }
        for lock in heldTimelines.values {
            if let refusal = lock.refusal(from: current, to: project, in: writingWindow) { return refusal }
        }
        // A tool writing its own clips, undo and a load aren't edits by hand.
        if case .anyone = writer, let edit = project.drivenKeyframesEdit(since: current) {
            return .drivenKeyframes(edit)
        }
        return nil
    }
}
