import Foundation
import Observation

/// The Pattern Designer's run, from opening to Done or Cancel, with an undo
/// of its own, as the Keyframe Designer's is (`KeyframeDesignSession`): its
/// changes reach the project as they are made, while the editor's history
/// holds them back (`ProjectHistory.beginSession`). It changes one timeline,
/// the pattern, so a step is that timeline as it was.
@MainActor @Observable
final class PatternDesignSession {
    let timelineID: UUID
    /// The pattern as it was when the designer opened; nil for a new one,
    /// which Cancel leaves none of.
    let opened: Timeline?
    /// As the person began: `opened`, or the new pattern, empty.
    let started: Timeline
    @ObservationIgnored let undoManager = UndoManager()

    /// The pattern as the last step left it.
    @ObservationIgnored private var last: Timeline
    @ObservationIgnored private var lastStepAt: Date?
    @ObservationIgnored private var lastIdentity: Int?
    @ObservationIgnored private let write: (Timeline) -> Void
    @ObservationIgnored private let isInGesture: () -> Bool
    /// Told the media and timelines a step holds, which undo or Cancel may
    /// put back.
    @ObservationIgnored private let onHold: (Set<UUID>) -> Void
    /// Counts changes to the undo stack, which `UndoManager` doesn't publish.
    private var undoRevision = 0

    /// `isNew` for one made as the designer opened. `write` puts a pattern in
    /// the project.
    init(
        _ pattern: Timeline, isNew: Bool, write: @escaping (Timeline) -> Void, isInGesture: @escaping () -> Bool = { false },
        onHold: @escaping (Set<UUID>) -> Void = { _ in }
    ) {
        timelineID = pattern.id
        opened = isNew ? nil : pattern
        started = pattern
        last = pattern
        self.write = write
        self.isInGesture = isInGesture
        self.onHold = onHold
        // Each step opens its own group (`register`).
        undoManager.groupsByEvent = false
    }

    /// Whether the pattern differs from how the person found it.
    func isChanged(in project: EditingProject) -> Bool {
        project.timeline(id: timelineID).map { $0 != started } ?? false
    }

    /// The project without what the designer did to the pattern.
    func withoutChanges(_ project: EditingProject) -> EditingProject {
        var project = project
        if let opened {
            project.updateTimeline(timelineID) { $0 = opened }
        } else {
            // With any clip of it put on a timeline in another window.
            project.deleteTimelines([timelineID])
        }
        return project
    }

    // MARK: Steps

    /// A change the editor's history held back: a step here when it changed
    /// the pattern, merged into the last when it is the same edit to the same
    /// things soon after.
    func record(_ project: EditingProject, step: ProjectChange.Step?, now: Date = Date()) {
        guard let pattern = project.timeline(id: timelineID), pattern != last else { return }
        defer {
            last = pattern
            undoRevision += 1
            onHold(pattern.itemsUsed)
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
    private func register(restoring pattern: Timeline, name: String?) {
        let opens = undoManager.groupingLevel == 0
        if opens { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.apply(pattern, name: name) }
        }
        if let name { undoManager.setActionName(name) }
        if opens { undoManager.endUndoGrouping() }
    }

    private func apply(_ pattern: Timeline, name: String?) {
        let current = last
        last = pattern
        lastStepAt = nil
        lastIdentity = nil
        register(restoring: current, name: name)
        // `last` is already this, so the change coming back to `record` is
        // no step.
        write(pattern)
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

    func undo() {
        guard canUndo else { return }
        undoManager.undo()
    }

    func redo() {
        guard canRedo else { return }
        undoManager.redo()
    }

    var draftUndo: DraftUndo {
        DraftUndo(
            manager: undoManager, canUndo: { [weak self] in self?.canUndo ?? false }, canRedo: { [weak self] in self?.canRedo ?? false },
            undo: { [weak self] in self?.undo() }, redo: { [weak self] in self?.redo() },
            stepAdded: { [weak self] in self?.noteOtherStep() }
        )
    }
}

extension Timeline {
    /// The media and timelines its clips and their effects use.
    var itemsUsed: Set<UUID> {
        Set(layers.flatMap(\.clips).flatMap { clip -> [UUID] in
            var items: [UUID] = []
            switch clip.source {
            case .media(let id), .timeline(let id): items.append(id)
            case .adjustment, .graphic: break
            }
            for effect in clip.effects {
                switch effect.input?.source {
                case .asset(let id)?, .timeline(let id)?: items.append(id)
                case nil: break
                }
            }
            return items
        })
    }
}
