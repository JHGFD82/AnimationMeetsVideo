import CoreMedia
import Foundation

/// An undo stack the loop region's changes go on: a designer's own while
/// one is open, else the editor's. See docs/loop-region.md, "Undo".
struct LoopUndo {
    let manager: UndoManager
    /// Told a step went on or came off, for what else keeps count of the
    /// stack: its next edit must not merge into the one before this step.
    var stepAdded: () -> Void = {}

    /// Has the next step not join one put on in the same event, as a
    /// designer's edits are when it closes: undone together, they went
    /// under the region's name.
    @MainActor func beginStep() {
        guard manager.groupsByEvent, manager.groupingLevel == 1, !manager.isUndoing, !manager.isRedoing else { return }
        manager.endUndoGrouping()
        manager.beginUndoGrouping()
    }
}

extension LoopRegions {
    /// Puts on `place` a step that gives `timelineID` back `region`, which
    /// it had before the person changed it.
    func registerUndo(restoring region: LoopRegion?, in timelineID: UUID, named name: String, on place: LoopUndo) {
        let manager = place.manager, stepAdded = place.stepAdded
        // On or off as it was, where the change was what turned it: a
        // region drawn over one that was off. Else as it is by then.
        let turns = region?.isOn != self.region(of: timelineID)?.isOn
        // The designers' stacks don't open a group with each event.
        let opens = !manager.groupsByEvent && manager.groupingLevel == 0
        if opens { manager.beginUndoGrouping() }
        // Holds these regions for as long as the step is there, which the
        // undo manager doesn't.
        manager.registerUndo(withTarget: self) { [self, weak manager] _ in
            MainActor.assumeIsolated {
                guard let manager else { return }
                let current = self.region(of: timelineID)
                var restored = region
                if let current, !turns { restored?.isOn = current.isOn }
                // Its color isn't a step, so the one it has stays.
                if let current { restored?.color = current.color }
                restore(restored, in: timelineID)
                // What it replaces is the way back.
                registerUndo(restoring: current, in: timelineID, named: name, on: LoopUndo(manager: manager, stepAdded: stepAdded))
            }
        }
        manager.setActionName(name)
        if opens { manager.endUndoGrouping() }
        stepAdded()
    }
}

extension PlaybackLoop {
    /// Makes a change of the person's, as a step to undo where the region's
    /// ends change by it: its color and whether it is on aren't steps.
    func changeWithUndo(_ name: String, _ change: Change) {
        let before = region
        apply(change)
        guard let shared, let timelineID, before?.start != region?.start || before?.end != region?.end else { return }
        let places = undoPlaces()
        guard let place = places.first else { return }
        if places.count > 1 {
            draftedRegions[ObjectIdentifier(place.manager), default: [:]][timelineID, default: Drafted(region: before)].name = name
        }
        shared.registerUndo(restoring: before, in: timelineID, named: name, on: place)
    }

    /// A designer opened or closed. The region stays as one that closed
    /// left it, but its steps went with its stack, so what it changed
    /// becomes one step of the stack under it, as its edits do.
    func undoPlacesChanged() {
        let places = undoPlaces()
        let open = Set(places.map { ObjectIdentifier($0.manager) })
        for (id, drafted) in draftedRegions where !open.contains(id) {
            draftedRegions[id] = nil
            guard let shared, let place = places.first else { continue }
            for (timelineID, was) in drafted {
                let now = shared.region(of: timelineID)
                guard now?.start != was.region?.start || now?.end != was.region?.end else { continue }
                if places.count > 1, draftedRegions[ObjectIdentifier(place.manager)]?[timelineID] == nil {
                    draftedRegions[ObjectIdentifier(place.manager), default: [:]][timelineID] = was
                }
                place.beginStep()
                shared.registerUndo(restoring: was.region, in: timelineID, named: was.name, on: place)
            }
        }
    }

    /// A timeline's region as it was before a designer changed it, and the
    /// name of the last change.
    struct Drafted {
        let region: LoopRegion?
        var name = ""
    }
}
